// ============================================================================
// SIM -- whole-CL testbench through the AXI-Lite control panel, the same
// way the host program drives the card. NBOXES=64 (CL=16), 4 sensors with
// delay models. Checks: ID/VERSION/NBOXES/NSENS, every knob register reads
// back, RO writes ignored, a run's counters, groups-on scaling, sensor
// calibration sweep (reading must fall as coarse delay rises), sensor
// statistics consistency (hist sums = count, min<=mean<=max, below-thr),
// and that a simulated supply dip (all delays +3%) lowers the reading.
// ============================================================================
`timescale 1ns / 1ps

module tb_cl;
    reg clk = 0;
    always #2 clk = ~clk;
    reg rst_n = 0;
    reg [31:0] awaddr = 0, wdata = 0, araddr = 0;
    reg awvalid = 0, wvalid = 0, bready = 0, arvalid = 0, rready = 0;
    wire awready, wready, bvalid, arready, rvalid;
    wire [1:0] bresp, rresp;
    wire [31:0] rdata;

    sim_cl #(.NBOXES(64)) dut (
        .clk_main_a0(clk), .rst_main_n(rst_n), .sh_cl_flr_assert(1'b0), .sh_cl_pwr_state(2'b01),
        .ocl_cl_awaddr(awaddr), .ocl_cl_awvalid(awvalid), .cl_ocl_awready(awready),
        .ocl_cl_wdata(wdata), .ocl_cl_wstrb(4'hF), .ocl_cl_wvalid(wvalid), .cl_ocl_wready(wready),
        .cl_ocl_bresp(bresp), .cl_ocl_bvalid(bvalid), .ocl_cl_bready(bready),
        .ocl_cl_araddr(araddr), .ocl_cl_arvalid(arvalid), .cl_ocl_arready(arready),
        .cl_ocl_rdata(rdata), .cl_ocl_rresp(rresp), .cl_ocl_rvalid(rvalid), .ocl_cl_rready(rready));

    integer errors = 0;
    task fail(input [8*100-1:0] m); begin $display("FAIL: %0s", m); errors = errors + 1; end endtask

    task wr(input [31:0] a, input [31:0] d);
        integer t;
        begin
            @(negedge clk); awaddr = a; wdata = d; awvalid = 1; wvalid = 1;
            t = 0; while (!(awready && wready) && t < 100) begin @(posedge clk); #0.5; t = t + 1; end
            @(negedge clk); awvalid = 0; wvalid = 0;
            t = 0; while (!bvalid && t < 100) begin @(posedge clk); #0.5; t = t + 1; end
            @(negedge clk); bready = 1; @(negedge clk); bready = 0;
        end
    endtask
    task rd(input [31:0] a, output [31:0] d);
        integer t;
        begin
            @(negedge clk); araddr = a; arvalid = 1;
            t = 0; while (!arready && t < 100) begin @(posedge clk); #0.5; t = t + 1; end
            @(negedge clk); arvalid = 0;
            t = 0; while (!rvalid && t < 100) begin @(posedge clk); #0.5; t = t + 1; end
            d = rdata;
            @(negedge clk); rready = 1; @(negedge clk); rready = 0;
        end
    endtask
    task rd64(input [31:0] a, output [63:0] d);
        reg [31:0] lo, hi;
        begin rd(a, lo); rd(a + 4, hi); d = {hi, lo}; end
    endtask
    task chk(input [31:0] a, input [31:0] e, input [8*40-1:0] name);
        reg [31:0] v;
        begin
            rd(a, v);
            if (v !== e) begin $display("FAIL: %0s read 0x%08x expected 0x%08x", name, v, e); errors = errors + 1; end
            else $display("  ok  %0s = 0x%08x", name, v);
        end
    endtask

    function [31:0] sbase(input integer s, input integer p);
        sbase = 32'h800 + s * 32'h200 + p * 32'h100;
    endfunction

    reg [31:0] v;
    reg [63:0] a64, b64, g64, sum, cnt, bel, h, hs, cyc;
    integer s, c, p, b, per, best, bestd;
    real mean, mean_nom [0:3], mean_dip [0:3], prev;
    integer smin, smax;

    task sens_window(input integer cycles);
        begin
            wr(32'h044, 32'h2);            // clear
            repeat (5) @(posedge clk);
            wr(32'h044, 32'h1);            // accumulate
            repeat (cycles) @(posedge clk);
            wr(32'h044, 32'h0);            // stop
            repeat (10) @(posedge clk);
        end
    endtask
    task sens_mean(input integer s, input integer p, output real m);
        begin
            rd64(sbase(s, p) + 8, sum); rd64(sbase(s, p) + 16, cnt);
            m = (cnt > 0) ? (1.0 * sum) / cnt : -1.0;
        end
    endtask

    initial begin
        $display("=== tb_cl: whole design through the AXI-Lite registers ===");
        repeat (10) @(posedge clk); rst_n = 1; repeat (10) @(posedge clk);
        chk(32'h028, 32'h42475244, "ID");
        chk(32'h02C, 32'h00040001, "VERSION");
        chk(32'h024, 64, "NBOXES");
        chk(32'h070, 4, "NSENS");
        chk(32'h004, 32'h10, "STATUS (pwr_state=1)");
        // defaults
        chk(32'h034, 2, "DRIFT default");
        chk(32'h038, 2, "GUARD default");
        chk(32'h03C, 32'hF, "GROUPS default");
        // RW readback
        wr(32'h06C, 32'hDEADBEEF); chk(32'h06C, 32'hDEADBEEF, "SCRATCH");
        wr(32'h030, 3); chk(32'h030, 3, "SPEED");
        wr(32'h034, 1); chk(32'h034, 1, "DRIFT");
        wr(32'h038, 4); chk(32'h038, 4, "GUARD");
        wr(32'h03C, 5); chk(32'h03C, 5, "GROUPS");
        wr(32'h040, 0); chk(32'h040, 0, "BGMODE");
        wr(32'h048, 32'hABCD); chk(32'h048, 32'hABCD, "SENS_COARSE");
        wr(32'h05C, 9'h155); chk(32'h05C, 9'h155, "SENS_THR3");
        wr(32'h028, 0); chk(32'h028, 32'h42475244, "ID after RO write");

        // ---- a run: guard mode, full drift, all groups, speed 1 ----
        wr(32'h030, 0); wr(32'h034, 2); wr(32'h038, 2); wr(32'h03C, 4'hF); wr(32'h040, 0);
        wr(32'h000, 32'h8 | (2 << 1));      // soft reset, mode guard
        wr(32'h000, 32'h1 | (2 << 1));      // run
        repeat (256 * 10 + 50) @(posedge clk);
        wr(32'h000, (2 << 1));              // stop
        repeat (300) @(posedge clk);
        rd64(32'h008, a64); rd64(32'h010, b64); rd64(32'h018, g64); rd(32'h020, v); per = v; rd64(32'h060, cyc);
        $display("  run guard: periods=%0d A=%0d B=%0d guard=%0d cycles=%0d", per, a64, b64, g64, cyc);
        if (per < 10 || per > 11) fail("periods");
        if (a64 < (per - 1) * 64 || a64 > per * 64) fail("A edges vs periods*64");
        if (b64 < (per - 1) * 64 || b64 > per * 64) fail("B edges vs periods*64");
        if (g64 == 0) fail("guard never acted");
        chk(32'h000, (2 << 1), "CONTROL after stop");
        // groups on = 0001 -> a quarter of the edges
        wr(32'h03C, 4'h1);
        wr(32'h000, 32'h8 | (1 << 1)); wr(32'h000, 32'h1 | (1 << 1));
        repeat (256 * 10 + 50) @(posedge clk);
        wr(32'h000, (1 << 1)); repeat (300) @(posedge clk);
        rd64(32'h010, b64); rd(32'h020, v); per = v; rd64(32'h018, g64);
        $display("  run checkerboard, 25%% boxes: periods=%0d B=%0d guard=%0d", per, b64, g64);
        if (b64 < (per - 1) * 16 || b64 > per * 16) fail("B edges with one group");
        if (g64 != 0) fail("guard counted in checkerboard");
        wr(32'h03C, 4'hF);
        // boxes on again (so sensors see activity), checkerboard running
        wr(32'h000, 32'h8 | (1 << 1)); wr(32'h000, 32'h1 | (1 << 1));

        // ---- sensors: calibration sweep (rising polarity p=1) ----
        $display("  sensor calibration sweep (mean reading, rising / falling):");
        for (c = 6; c <= 14; c = c + 1) begin
            wr(32'h048, {c[3:0], c[3:0], c[3:0], c[3:0]});
            sens_window(200);
            sens_mean(0, 1, mean); sens_mean(0, 0, prev);
            $display("    coarse %0d: %0.1f / %0.1f", c, mean, prev);
            mean_nom[0] = mean;
            if (c == 6) begin bestd = 0; end
        end
        // pick per sensor the coarse whose rising mean is nearest 192
        best = 10; bestd = 9999;
        for (c = 6; c <= 14; c = c + 1) begin
            wr(32'h048, {c[3:0], c[3:0], c[3:0], c[3:0]});
            sens_window(100);
            sens_mean(0, 1, mean);
            if (((mean > 192) ? mean - 192 : 192 - mean) < bestd) begin
                bestd = (mean > 192) ? mean - 192 : 192 - mean; best = c;
            end
            if (c > 6 && mean > prev + 1.0) fail("reading did not fall as coarse delay rose");
            prev = mean;
        end
        $display("  chosen coarse = %0d", best);
        wr(32'h048, {best[3:0], best[3:0], best[3:0], best[3:0]});
        for (s = 0; s < 4; s = s + 1) wr(32'h050 + 4 * s, 9'd180);

        // ---- nominal window, then a 3% supply dip ----
        sens_window(1000);
        for (s = 0; s < 4; s = s + 1) begin
            for (p = 0; p < 2; p = p + 1) begin
                rd(sbase(s, p) + 0, v); smin = v; rd(sbase(s, p) + 4, v); smax = v;
                rd64(sbase(s, p) + 8, sum); rd64(sbase(s, p) + 16, cnt); rd64(sbase(s, p) + 24, bel);
                hs = 0;
                for (b = 0; b < 16; b = b + 1) begin rd64(sbase(s, p) + 32 + 8 * b, h); hs = hs + h; end
                mean = (1.0 * sum) / cnt;
                if (p == 1) mean_nom[s] = mean;
                $display("  sensor %0d pol %0d nominal: min %0d mean %0.1f max %0d count %0d below180 %0d hist-sum %0d",
                         s, p, smin, mean, smax, cnt, bel, hs);
                if (hs != cnt) fail("histogram does not add up to count");
                if (cnt < 450 || cnt > 520) fail("sample count per polarity ~ half the clocks");
                if (smin > mean || mean > smax) fail("min/mean/max order");
            end
        end
        rd(sbase(0, 0) + 4 * 40, v); if (v != 0) fail("word 40 should read 0");
        sim_vscale.scale = 1.03;
        repeat (20) @(posedge clk);
        sens_window(1000);
        for (s = 0; s < 4; s = s + 1) begin
            sens_mean(s, 1, mean); mean_dip[s] = mean;
            rd64(sbase(s, 1) + 24, bel);
            $display("  sensor %0d rising: nominal %0.1f -> 3%% dip %0.1f (below180 now %0d)", s, mean_nom[s], mean, bel);
            if (!(mean < mean_nom[s] - 5.0)) fail("supply dip did not lower the reading");
        end
        sim_vscale.scale = 1.0;
        wr(32'h000, 32'h0);
        if (errors == 0) $display("TB_CL PASS"); else $display("TB_CL FAIL (%0d errors)", errors);
        $finish;
    end
endmodule
