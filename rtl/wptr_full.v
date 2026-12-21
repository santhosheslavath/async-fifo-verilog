`timescale 1ns/1ps
// -----------------------------------------------------------------------------
// wptr_full : write pointer + registered 'full' flag   (wclk domain)
//
// Pointers are ADDR_WIDTH+1 bits wide. The extra MSB tells "full" apart from
// "empty" (both have equal low bits).
//
// FULL when the next Gray write pointer equals the synchronized Gray read
// pointer with its top two bits inverted. Comparing the NEXT pointer lets the
// registered flag assert in the same cycle the last slot is consumed.
// Requires ADDR_WIDTH >= 2.
// -----------------------------------------------------------------------------
module wptr_full #(
    parameter ADDR_WIDTH = 4
) (
    input  wire                  wclk,
    input  wire                  wrst_n,
    input  wire                  winc,        // write request
    input  wire [ADDR_WIDTH:0]   wq2_rptr,    // read pointer (Gray), synced into wclk
    output wire [ADDR_WIDTH-1:0] waddr,       // memory write address
    output reg  [ADDR_WIDTH:0]   wptr,        // write pointer (Gray) -> read domain
    output reg                   wfull
);

    reg  [ADDR_WIDTH:0] wbin;
    wire [ADDR_WIDTH:0] wbin_next;
    wire [ADDR_WIDTH:0] wgray_next;
    wire                wfull_val;

    assign waddr      = wbin[ADDR_WIDTH-1:0];

    // advance only when a write is requested and the FIFO is not full
    assign wbin_next  = wbin + {{ADDR_WIDTH{1'b0}}, (winc & ~wfull)};
    assign wgray_next = (wbin_next >> 1) ^ wbin_next;

    // full: MSB and 2nd MSB differ, all remaining bits equal
    assign wfull_val  = (wgray_next ==
                        {~wq2_rptr[ADDR_WIDTH:ADDR_WIDTH-1],
                          wq2_rptr[ADDR_WIDTH-2:0]});

    always @(posedge wclk or negedge wrst_n) begin
        if (!wrst_n) begin
            wbin  <= {(ADDR_WIDTH+1){1'b0}};
            wptr  <= {(ADDR_WIDTH+1){1'b0}};
            wfull <= 1'b0;
        end else begin
            wbin  <= wbin_next;
            wptr  <= wgray_next;
            wfull <= wfull_val;
        end
    end

endmodule
