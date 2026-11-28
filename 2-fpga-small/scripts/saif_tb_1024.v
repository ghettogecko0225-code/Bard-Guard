// ============================================================================
// Bard Guard -- SAIF testbench (for the virtual-meter power route).
// Runs ONE mode of the core for a fixed sim time so Vivado XSim can dump
// a SAIF file of the design's real switching activity. The mode comes from
// a plusarg: xsim ... -testplusarg MODE=0|1|2.
// The sim time here (300 us) is LONGER than the TCL's run (200 us) on
// purpose: the TCL closes the SAIF and quits the sim; the TB must not
// $finish first or the SAIF never gets closed.
// ============================================================================
`timescale 1ns / 1ps

module saif_tb;
    reg clk = 0, rst = 1, run = 0;
    reg [1:0] mode = 0;
    wire [63:0] a, b, g;
    wire tick;

    bard_guard_top #(.NBOXES(1024)) dut (
        .clk(clk), .rst(rst), .run(run), .mode(mode),
        .sw_a_bus(), .sw_b_bus(), .guard_bus(), .err_flat(),
        .total_a_edges(a), .total_b_edges(b),
        .guard_corrections(g), .period_tick(tick)
    );

    always #2 clk = ~clk;   // 4 ns = 250 MHz, the real F2 clk_main_a0

    integer m;
    initial begin
        if (!$value$plusargs("MODE=%d", m)) m = 0;
        mode = m[1:0];
        #100 rst = 0;
        run = 1;
        #300000;   // 300 us; the TCL stops the sim at 200 us
        run = 0;
        $finish;
    end
endmodule
