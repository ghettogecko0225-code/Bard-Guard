// ============================================================================
// Bard Guard -- SAIF fix6 testbench: simulate the ROUTED CORE netlist itself.
// The routed DCP's net names (after synthesis/place/route) are mostly NOT
// the RTL names: registers got renamed/merged (a_edges, AR, D, Q...), so
// no RTL-level SAIF can ever match by renaming. The only SAIF whose names
// are the DCP's names by construction is one recorded from the DCP's own
// post-route netlist. Vivado writes that netlist with
//   write_verilog -mode funcsim -cell WRAPPER/CL/CORE
// and this testbench drives it exactly like the RTL testbench did.
// Mode comes from a plusarg: xsim ... -testplusarg MODE=0|1|2.
// Clock 4 ns = 250 MHz, the real F2 clk_main_a0. Runs 300 us; the TCL
// stops the sim at 100 us and closes the SAIF.
// ============================================================================
`timescale 1ns / 1ps

module saif_tb_funcsim;
    reg clk = 0, rst = 1, run = 0;
    reg [1:0] mode = 0;
    wire [1023:0] sw_a_bus, sw_b_bus, guard_bus;
    wire [1024*8-1:0] err_flat;
    wire [63:0] a_edges, b_edges, g_corr;
    wire tick;

    // The funcsim netlist (core_funcsim.v) defines module bard_guard_top
    // with the same ports as the RTL core, but its internals are the
    // routed design's own primitives and net names.
    bard_guard_top dut (
        .clk(clk), .rst(rst), .run(run), .mode(mode),
        .sw_a_bus(sw_a_bus), .sw_b_bus(sw_b_bus), .guard_bus(guard_bus),
        .err_flat(err_flat),
        .total_a_edges(a_edges), .total_b_edges(b_edges),
        .guard_corrections(g_corr), .period_tick(tick)
    );

    always #2 clk = ~clk;   // 4 ns = 250 MHz

    integer m;
    initial begin
        if (!$value$plusargs("MODE=%d", m)) m = 0;
        mode = m[1:0];
        #100 rst = 0;
        run = 1;
        #300000;   // 300 us; the TCL stops the sim at 100 us
        run = 0;
        $finish;
    end
endmodule
