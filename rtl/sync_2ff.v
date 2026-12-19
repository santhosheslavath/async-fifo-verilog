`timescale 1ns/1ps
// -----------------------------------------------------------------------------
// sync_2ff : two-flop synchronizer
//
// Brings a signal from another clock domain into 'clk'. The first flop may go
// metastable; the second flop gives it one full clock period to resolve.
// ONLY safe for signals that change one bit at a time (e.g. Gray-coded
// pointers) -- never use it on a multi-bit binary bus.
// -----------------------------------------------------------------------------
module sync_2ff #(
    parameter WIDTH = 1
) (
    input  wire             clk,
    input  wire             rst_n,
    input  wire [WIDTH-1:0] d,      // asynchronous input (other domain)
    output reg  [WIDTH-1:0] q       // synchronized output
);

    reg [WIDTH-1:0] q1;             // first stage (may be metastable)

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            q1 <= {WIDTH{1'b0}};
            q  <= {WIDTH{1'b0}};
        end else begin
            q1 <= d;
            q  <= q1;
        end
    end

endmodule
