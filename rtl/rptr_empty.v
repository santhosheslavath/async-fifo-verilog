`timescale 1ns/1ps
// -----------------------------------------------------------------------------
// rptr_empty : read pointer + registered 'empty' flag   (rclk domain)
//
// EMPTY when the next Gray read pointer equals the synchronized Gray write
// pointer (the reader has caught up). The flag resets to 1 (FIFO starts empty).
// -----------------------------------------------------------------------------
module rptr_empty #(
    parameter ADDR_WIDTH = 4
) (
    input  wire                  rclk,
    input  wire                  rrst_n,
    input  wire                  rinc,        // read request
    input  wire [ADDR_WIDTH:0]   rq2_wptr,    // write pointer (Gray), synced into rclk
    output wire [ADDR_WIDTH-1:0] raddr,       // memory read address
    output reg  [ADDR_WIDTH:0]   rptr,        // read pointer (Gray) -> write domain
    output reg                   rempty
);

    reg  [ADDR_WIDTH:0] rbin;
    wire [ADDR_WIDTH:0] rbin_next;
    wire [ADDR_WIDTH:0] rgray_next;
    wire                rempty_val;

    assign raddr      = rbin[ADDR_WIDTH-1:0];

    // advance only when a read is requested and the FIFO is not empty
    assign rbin_next  = rbin + {{ADDR_WIDTH{1'b0}}, (rinc & ~rempty)};
    assign rgray_next = (rbin_next >> 1) ^ rbin_next;

    assign rempty_val = (rgray_next == rq2_wptr);

    always @(posedge rclk or negedge rrst_n) begin
        if (!rrst_n) begin
            rbin   <= {(ADDR_WIDTH+1){1'b0}};
            rptr   <= {(ADDR_WIDTH+1){1'b0}};
            rempty <= 1'b1;
        end else begin
            rbin   <= rbin_next;
            rptr   <= rgray_next;
            rempty <= rempty_val;
        end
    end

endmodule
