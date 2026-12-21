`timescale 1ns/1ps
// -----------------------------------------------------------------------------
// async_fifo : parameterized asynchronous FIFO with Gray-coded pointers
//
//   wclk domain                                   rclk domain
//  +--------------+  wptr (Gray)  +-----------+  +--------------+
//  |  wptr_full   |-------------->| sync_w2r  |->|  rptr_empty  |
//  |              |<--------------| sync_r2w  |<-|              |
//  +------+-------+  rptr (Gray)  +-----------+  +------+-------+
//         | waddr, wdata                               | raddr
//         +--------------> fifo_mem <------------------+
//
// DEPTH = 2**ADDR_WIDTH. 'wfull' is valid in wclk, 'rempty' in rclk.
// Both flags are registered and conservative (see README / theory notes).
// Each domain has its own active-low asynchronous reset; assert both together.
// -----------------------------------------------------------------------------
module async_fifo #(
    parameter DATA_WIDTH = 8,
    parameter ADDR_WIDTH = 4          // must be >= 2
) (
    // write side
    input  wire                  wclk,
    input  wire                  wrst_n,
    input  wire                  winc,
    input  wire [DATA_WIDTH-1:0] wdata,
    output wire                  wfull,
    // read side
    input  wire                  rclk,
    input  wire                  rrst_n,
    input  wire                  rinc,
    output wire [DATA_WIDTH-1:0] rdata,
    output wire                  rempty
);

    wire [ADDR_WIDTH-1:0] waddr, raddr;
    wire [ADDR_WIDTH:0]   wptr, rptr;          // Gray pointers
    wire [ADDR_WIDTH:0]   wq2_rptr, rq2_wptr;  // synchronized copies

    // read pointer -> write clock domain
    sync_2ff #(.WIDTH(ADDR_WIDTH+1)) sync_r2w (
        .clk(wclk), .rst_n(wrst_n), .d(rptr), .q(wq2_rptr)
    );

    // write pointer -> read clock domain
    sync_2ff #(.WIDTH(ADDR_WIDTH+1)) sync_w2r (
        .clk(rclk), .rst_n(rrst_n), .d(wptr), .q(rq2_wptr)
    );

    fifo_mem #(.DATA_WIDTH(DATA_WIDTH), .ADDR_WIDTH(ADDR_WIDTH)) u_mem (
        .wclk (wclk),
        .wen  (winc & ~wfull),
        .waddr(waddr),
        .wdata(wdata),
        .raddr(raddr),
        .rdata(rdata)
    );

    wptr_full #(.ADDR_WIDTH(ADDR_WIDTH)) u_wptr_full (
        .wclk(wclk), .wrst_n(wrst_n), .winc(winc),
        .wq2_rptr(wq2_rptr),
        .waddr(waddr), .wptr(wptr), .wfull(wfull)
    );

    rptr_empty #(.ADDR_WIDTH(ADDR_WIDTH)) u_rptr_empty (
        .rclk(rclk), .rrst_n(rrst_n), .rinc(rinc),
        .rq2_wptr(rq2_wptr),
        .raddr(raddr), .rptr(rptr), .rempty(rempty)
    );

endmodule
