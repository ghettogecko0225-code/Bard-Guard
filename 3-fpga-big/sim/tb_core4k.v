// SIM -- quick scale check: bg_core at NBOXES=4096, CL=64 (4 groups x 16
// clusters), the real cluster size. Counters must scale with the box count.
`timescale 1ns / 1ps
module tb_core4k;
    reg clk = 0; always #2 clk = ~clk;
    reg rst = 1, run = 0; reg [1:0] mode = 2; reg [3:0] grp = 4'hF;
    wire [63:0] ta, tb, tg, cyc; wire [31:0] per;
    bg_core #(.NBOXES(4096), .CL(64)) dut (.clk(clk), .rst(rst), .run(run), .mode(mode), .speed(2'd0),
        .dsel(2'd2), .gmax(3'd2), .grp_en(grp), .legacy(1'b0), .total_a_edges(ta), .total_b_edges(tb),
        .guard_corrections(tg), .periods(per), .run_cycles(cyc));
    integer err = 0;
    initial begin
        repeat (10) @(posedge clk); rst = 0; repeat (10) @(posedge clk);
        run = 1; repeat (256 * 6 + 20) @(posedge clk); run = 0; repeat (400) @(posedge clk);
        $display("4096 boxes guard: periods=%0d A=%0d B=%0d guard=%0d (expect A=(periods-1)*4096=%0d, B=periods*4096=%0d)", per, ta, tb, tg, (per-1)*4096, per*4096);
        if (ta != (per - 1) * 4096 || tb != per * 4096) err = err + 1;   // B edge lands inside its own period, A rise opens the next
        if (tg == 0 || tg > ta) err = err + 1;
        rst = 1; grp = 4'b0110; mode = 1; repeat (10) @(posedge clk); rst = 0;
        run = 1; repeat (256 * 6 + 20) @(posedge clk); run = 0; repeat (400) @(posedge clk);
        $display("4096 boxes, groups 1+2, checkerboard: periods=%0d A=%0d guard=%0d (expect A=(periods-1)*2048=%0d)", per, ta, tg, (per-1)*2048);
        if (ta != (per - 1) * 2048 || tg != 0) err = err + 1;
        if (err == 0) $display("TB_CORE4K PASS"); else $display("TB_CORE4K FAIL");
        $finish;
    end
endmodule
