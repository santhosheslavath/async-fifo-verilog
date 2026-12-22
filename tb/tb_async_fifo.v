`timescale 1ns/1ps
// -----------------------------------------------------------------------------
// Self-checking testbench for async_fifo
//
// Run-time options (plusargs):  +WT=<ns> write clock period   (default 10.0)
//                               +RT=<ns> read  clock period   (default 10.0)
//                               +WOFF=<ns> / +ROFF=<ns> clock start offsets
//                               +WPROB=<0-100> / +RPROB=<0-100> random traffic %
//                               +TOTAL=<n> words in random phase
//                               +WSEED=<n> / +RSEED=<n> random seeds
//                               +VCD=<file> waveform output
//                               +CSV=<file> occupancy log (time_ns,occupancy,wfull,rempty)
//
// Phases:  1) fill FIFO, keep writing while full  (overflow attempt)
//          2) drain FIFO, keep reading while empty (underflow attempt)
//          3) random concurrent traffic, then drain
//
// Checks:  scoreboard (every word read == word written, in order),
//          no overflow, no ghost reads, 'full'/'empty' never wrong in the
//          unsafe direction, no X on flags, Gray pointers change at most one
//          bit per clock edge (the property the CDC scheme relies on),
//          final PASS/FAIL line.
// -----------------------------------------------------------------------------
module tb_async_fifo;

    parameter DATA_WIDTH = 8;
    parameter ADDR_WIDTH = 4;
    localparam DEPTH = 1 << ADDR_WIDTH;

    // ---------------- DUT signals ----------------
    reg                   wclk = 1'b0, rclk = 1'b0;
    reg                   wrst_n = 1'b0, rrst_n = 1'b0;
    reg                   winc = 1'b0, rinc = 1'b0;
    reg  [DATA_WIDTH-1:0] wdata = {DATA_WIDTH{1'b0}};
    wire                  wfull, rempty;
    wire [DATA_WIDTH-1:0] rdata;

    async_fifo #(.DATA_WIDTH(DATA_WIDTH), .ADDR_WIDTH(ADDR_WIDTH)) dut (
        .wclk(wclk), .wrst_n(wrst_n), .winc(winc), .wdata(wdata), .wfull(wfull),
        .rclk(rclk), .rrst_n(rrst_n), .rinc(rinc), .rdata(rdata), .rempty(rempty)
    );

    // ---------------- configuration ----------------
    real    wt, rt, woff, roff;
    integer wprob, rprob, total, wseed, rseed, dummy;
    reg [8*80-1:0] vcdfile;
    reg     cfg_done = 1'b0;

    // ---------------- scoreboard / stats ----------------
    reg [DATA_WIDTH-1:0] ref_mem [0:65535];
    integer wr_cnt, rd_cnt, errors;
    integer rej_w, rej_r, max_occ;
    reg     saw_full, saw_empty;
    integer w_mode, r_mode;        // 0 = idle, 1 = every cycle, 2 = random

    // Gray-code checker / occupancy log state
    integer gray_checks;
    reg [ADDR_WIDTH:0] prev_wptr, prev_rptr;
    reg     w_prev_ok, r_prev_ok;
    integer fd;                    // CSV file handle (0 = logging disabled)
    reg [8*80-1:0] csvfile;
    reg     csv_en;

    // ---------------- clocks (independent, any ratio) ----------------
    initial begin
        wait (cfg_done);
        fork
            begin #(woff); forever #(wt/2.0) wclk = ~wclk; end
            begin #(roff); forever #(rt/2.0) rclk = ~rclk; end
        join
    end

    // ---------------- stimulus drivers (drive on falling edge: no races) ----
    // When the FIFO is full the write data is "poisoned", so a write that is
    // wrongly accepted would corrupt the scoreboard and be caught.
    always @(negedge wclk) begin
        if (!wrst_n) winc = 1'b0;
        else case (w_mode)
            0:       winc = 1'b0;
            1:       winc = 1'b1;
            default: winc = ((($random(wseed)) & 32'h7fffffff) % 100) < wprob;
        endcase
        wdata = wfull ? ~(wr_cnt * 37 + 11) : (wr_cnt * 37 + 11);
    end

    always @(negedge rclk) begin
        if (!rrst_n) rinc = 1'b0;
        else case (r_mode)
            0:       rinc = 1'b0;
            1:       rinc = 1'b1;
            default: rinc = ((($random(rseed)) & 32'h7fffffff) % 100) < rprob;
        endcase
    end

    // ---------------- write-side monitor ----------------
    always @(posedge wclk) if (wrst_n) begin
        if (wfull === 1'bx) begin
            errors = errors + 1;
            $display("[%0t] ERROR: wfull is X", $time);
        end
        if (!wfull && (wr_cnt - rd_cnt) >= DEPTH) begin
            errors = errors + 1;
            $display("[%0t] ERROR: FIFO holds %0d words but wfull is low", $time, wr_cnt - rd_cnt);
        end
        if (winc && !wfull) begin
            ref_mem[wr_cnt] = wdata;
            wr_cnt = wr_cnt + 1;
            if (wr_cnt - rd_cnt > max_occ) max_occ = wr_cnt - rd_cnt;
            if (wr_cnt - rd_cnt > DEPTH) begin
                errors = errors + 1;
                $display("[%0t] ERROR: OVERFLOW (occupancy %0d > depth %0d)", $time, wr_cnt - rd_cnt, DEPTH);
            end
        end
        if (winc && wfull) rej_w = rej_w + 1;
        if (wfull) saw_full = 1'b1;
    end

    // ---------------- read-side monitor / checker ----------------
    always @(posedge rclk) if (rrst_n) begin
        if (rempty === 1'bx) begin
            errors = errors + 1;
            $display("[%0t] ERROR: rempty is X", $time);
        end
        if (!rempty && rd_cnt >= wr_cnt) begin
            errors = errors + 1;
            $display("[%0t] ERROR: rempty low but no unread data exists", $time);
        end
        if (rinc && !rempty) begin
            if (rd_cnt < wr_cnt && rdata !== ref_mem[rd_cnt]) begin
                errors = errors + 1;
                $display("[%0t] ERROR: DATA MISMATCH word #%0d: got 0x%0h expected 0x%0h",
                         $time, rd_cnt, rdata, ref_mem[rd_cnt]);
            end
            rd_cnt = rd_cnt + 1;
        end
        if (rinc && rempty) rej_r = rej_r + 1;
        if (rempty) saw_empty = 1'b1;
    end

    // ---------------- Gray-code property checker ----------------
    // Each Gray pointer must change by AT MOST ONE BIT per clock edge of its
    // own domain. This is what makes it safe for the 2-flop synchronizer:
    // a bit caught mid-change resolves to the old or the new (both valid)
    // pointer value, never to a value that was never a real pointer.
    function integer ones;
        input [ADDR_WIDTH:0] v;
        integer i;
        begin
            ones = 0;
            for (i = 0; i <= ADDR_WIDTH; i = i + 1)
                ones = ones + v[i];
        end
    endfunction

    always @(posedge wclk) begin
        if (wrst_n) begin
            if (w_prev_ok) begin
                gray_checks = gray_checks + 1;
                if (ones(dut.wptr ^ prev_wptr) > 1) begin
                    errors = errors + 1;
                    $display("[%0t] ERROR: write pointer changed >1 bit (%b -> %b)",
                             $time, prev_wptr, dut.wptr);
                end
            end
            prev_wptr = dut.wptr;
            w_prev_ok = 1'b1;
        end else w_prev_ok = 1'b0;
    end

    always @(posedge rclk) begin
        if (rrst_n) begin
            if (r_prev_ok) begin
                gray_checks = gray_checks + 1;
                if (ones(dut.rptr ^ prev_rptr) > 1) begin
                    errors = errors + 1;
                    $display("[%0t] ERROR: read pointer changed >1 bit (%b -> %b)",
                             $time, prev_rptr, dut.rptr);
                end
            end
            prev_rptr = dut.rptr;
            r_prev_ok = 1'b1;
        end else r_prev_ok = 1'b0;
    end

    // ---------------- occupancy log (for the Python plots) ----------------
    always @(posedge wclk) begin
        if (csv_en && wrst_n)
            $fdisplay(fd, "%0.3f,%0d,%0d,%0d", $realtime, wr_cnt - rd_cnt, wfull, rempty);
    end

    // ---------------- helper ----------------
    task check;
        input cond;
        input [8*60-1:0] msg;
        begin
            if (!cond) begin
                errors = errors + 1;
                $display("[%0t] ERROR: %0s", $time, msg);
            end
        end
    endtask

    // ---------------- main test sequence ----------------
    initial begin
        // defaults
        wt = 10.0; rt = 10.0; woff = 0.0; roff = 3.0;
        wprob = 50; rprob = 50; total = 1000; wseed = 1; rseed = 2;
        vcdfile = "waves/async_fifo.vcd";
        // overrides from command line
        dummy = $value$plusargs("WT=%f",    wt);
        dummy = $value$plusargs("RT=%f",    rt);
        dummy = $value$plusargs("WOFF=%f",  woff);
        dummy = $value$plusargs("ROFF=%f",  roff);
        dummy = $value$plusargs("WPROB=%d", wprob);
        dummy = $value$plusargs("RPROB=%d", rprob);
        dummy = $value$plusargs("TOTAL=%d", total);
        dummy = $value$plusargs("WSEED=%d", wseed);
        dummy = $value$plusargs("RSEED=%d", rseed);
        dummy = $value$plusargs("VCD=%s",   vcdfile);
        csv_en = $value$plusargs("CSV=%s",  csvfile);
        if (csv_en) begin
            fd = $fopen(csvfile, "w");
            if (fd == 0) csv_en = 1'b0;
            else         $fdisplay(fd, "time_ns,occupancy,wfull,rempty");
        end

        $dumpfile(vcdfile);
        $dumpvars(0, tb_async_fifo);

        wr_cnt = 0; rd_cnt = 0; errors = 0; rej_w = 0; rej_r = 0; max_occ = 0;
        saw_full = 1'b0; saw_empty = 1'b0; w_mode = 0; r_mode = 0;
        gray_checks = 0; w_prev_ok = 1'b0; r_prev_ok = 1'b0;
        prev_wptr = 0; prev_rptr = 0;

        $display("=== async_fifo test: DEPTH=%0d WIDTH=%0d | wclk=%0.2fns rclk=%0.2fns | wprob=%0d%% rprob=%0d%% total=%0d ===",
                 DEPTH, DATA_WIDTH, wt, rt, wprob, rprob, total);
        cfg_done = 1'b1;

        // ---- reset (each domain released on its own falling edge) ----
        repeat (4) @(posedge wclk);
        repeat (4) @(posedge rclk);
        @(negedge wclk) wrst_n = 1'b1;
        @(negedge rclk) rrst_n = 1'b1;
        @(posedge wclk); @(posedge rclk);
        check(wfull  === 1'b0, "after reset: wfull should be 0");
        check(rempty === 1'b1, "after reset: rempty should be 1");

        // ---- Phase 1: fill, then keep writing while full ----
        $display("[%0t] Phase 1: fill FIFO and attempt overflow", $time);
        w_mode = 1;
        wait (wfull);
        repeat (20) @(posedge wclk);
        w_mode = 0;
        repeat (4) @(posedge wclk);
        check(wr_cnt == DEPTH, "phase 1: FIFO should accept exactly DEPTH words");
        check(rej_w > 0,       "phase 1: no write was attempted while full");

        // ---- Phase 2: drain, then keep reading while empty ----
        $display("[%0t] Phase 2: drain FIFO and attempt underflow", $time);
        r_mode = 1;
        wait (rempty);
        repeat (20) @(posedge rclk);
        r_mode = 0;
        repeat (4) @(posedge rclk);
        check(rd_cnt == wr_cnt, "phase 2: all words should have been read");
        check(rej_r > 0,        "phase 2: no read was attempted while empty");

        // ---- Phase 3: random concurrent traffic ----
        $display("[%0t] Phase 3: random traffic, %0d words", $time, total);
        w_mode = 2; r_mode = 2;
        wait (wr_cnt >= total);
        w_mode = 0;
        repeat (3) @(posedge wclk);
        r_mode = 1;                       // drain whatever is left
        wait (rd_cnt == wr_cnt);
        repeat (20) @(posedge rclk);
        r_mode = 0;
        repeat (4) @(posedge rclk);

        // ---- final checks ----
        check(rd_cnt == wr_cnt, "final: words read != words written");
        check(rempty === 1'b1,  "final: FIFO should be empty");

        $display("--- summary ---");
        $display("words written=%0d  words read=%0d  max occupancy=%0d/%0d",
                 wr_cnt, rd_cnt, max_occ, DEPTH);
        $display("writes rejected on full=%0d  reads rejected on empty=%0d  saw_full=%0d saw_empty=%0d",
                 rej_w, rej_r, saw_full, saw_empty);
        $display("gray-code pointer checks=%0d", gray_checks);
        if (csv_en) $fclose(fd);
        if (errors == 0) $display("RESULT: PASS");
        else             $display("RESULT: FAIL (%0d errors)", errors);
        $finish;
    end

    // ---------------- watchdog ----------------
    initial begin
        wait (cfg_done);
        #(total * 4000.0 + 2000000.0);
        $display("RESULT: FAIL (timeout - simulation hung)");
        $finish;
    end

endmodule