// ============================================================================
// SIMULATION ONLY -- behavioural stand-ins for the two Xilinx primitives the
// surge reader uses (LUT1, CARRY8), with propagation delays so the delay
// line behaves like a real one in Icarus. NOT used in the Vivado build
// (Vivado has the real primitives in its UNISIM library).
//
// Delays: LUT1 + local route ~ 300 ps. CARRY8: per-output CI->COi delays
// from the EPFL paper's Vivado timing (rising: 52 42 57 60 92 77 92 22 ps
// for CO0..CO7; falling: 23 16 24 25 43 35 44 17 ps) -- deliberately NOT
// monotonic, like the silicon. All delays are multiplied by the global
// sim_vscale.scale (1.0 = nominal; >1.0 = supply dip, logic slower).
// ============================================================================
`timescale 1ps / 1ps

module sim_vscale;
    real scale;
    initial scale = 1.0;
endmodule

module LUT1 #(parameter [1:0] INIT = 2'b10) (output reg O, input wire I0);
    initial O = 1'b0;
    always @(I0) begin : prop
        reg v; integer dly;
        v   = INIT[I0];
        dly = $rtoi(300.0 * sim_vscale.scale);
        O <= #(dly) v;
    end
endmodule

module CARRY8 #(parameter CARRY_TYPE = "SINGLE_CY8") (
    output reg [7:0] CO,
    output wire [7:0] O,
    input  wire CI,
    input  wire CI_TOP,
    input  wire [7:0] DI,
    input  wire [7:0] S
);
    // S = 8'hFF, DI = 0 in the sensor: every CO follows CI after its delay.
    integer rise [0:7];
    integer fall [0:7];
    initial begin
        rise[0]=52; rise[1]=42; rise[2]=57; rise[3]=60; rise[4]=92; rise[5]=77; rise[6]=92; rise[7]=22;
        fall[0]=23; fall[1]=16; fall[2]=24; fall[3]=25; fall[4]=43; fall[5]=35; fall[6]=44; fall[7]=17;
        CO = 8'h00;
    end
    assign O = S ^ {CO[6:0], CI};
    genvar b;
    generate
        for (b = 0; b < 8; b = b + 1) begin : bit_g
            always @(CI) begin : p
                integer dly;
                dly = $rtoi((CI ? rise[b] : fall[b]) * sim_vscale.scale);
                CO[b] <= #(dly) (S[b] ? CI : DI[b]);
            end
        end
    endgenerate
endmodule
