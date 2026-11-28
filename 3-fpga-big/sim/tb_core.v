// ============================================================================
// SIM -- bg_core self-checking testbench (NBOXES=64: 4 groups x 1 cluster x
// 16 boxes). Exercises every knob: mode, speed, drift, guard strength,
// groups on/off, background (legacy) mode, run=0. For every enabled box and
// every period it checks that B is shifted from A by exactly err*divider
// clocks, that err respects the drift range and the guard clamp, and it
// cross-checks the hardware counters against its own counts.
// ============================================================================
`timescale 1ns / 1ps

module tb_core;
    localparam NB = 64, CL = 16, BPG = 16;
    reg clk = 0;
    always #2 clk = ~clk;              // 250 MHz

    reg rst = 1, run = 0, legacy = 1;
    reg [1:0] mode = 0, speed = 0, dsel = 2;
    reg [2:0] gmax = 2;
    reg [3:0] grp = 4'hF;
    wire [63:0] ta, tb, tg, cyc;
    wire [31:0] per;

    bg_core #(.NBOXES(NB), .CL(CL)) dut (
        .clk(clk), .rst(rst), .run(run), .mode(mode), .speed(speed),
        .dsel(dsel), .gmax(gmax), .grp_en(grp), .legacy(legacy),
        .total_a_edges(ta), .total_b_edges(tb), .guard_corrections(tg),
        .periods(per), .run_cycles(cyc));

    // ---- per-box monitors (hierarchical peeks) ----
    integer errors = 0;
    integer cnt_arise [0:NB-1];
    integer cnt_brise [0:NB-1];
    integer cnt_gflag [0:NB-1];
    integer cnt_tog   [0:NB-1];         // any switch toggle
    integer cnt_lfsr  [0:NB-1];
    integer cnt_shift [0:NB-1];         // periods checked
    integer maxerr    [0:NB-1];
    integer hist_err  [0:31];
    integer t = 0;
    always @(posedge clk) t <= t + 1;
    reg monitor_on = 0;
    integer divv = 1;
    integer k;

    task clear_counts;
        begin
            for (k = 0; k < NB; k = k + 1) begin
                cnt_arise[k] = 0; cnt_brise[k] = 0; cnt_gflag[k] = 0;
                cnt_tog[k] = 0; cnt_lfsr[k] = 0; cnt_shift[k] = 0; maxerr[k] = 0;
            end
            for (k = 0; k < 32; k = k + 1) hist_err[k] = 0;
        end
    endtask

    genvar gi, bi;
    generate
        for (gi = 0; gi < 4; gi = gi + 1) begin : gm
            for (bi = 0; bi < BPG; bi = bi + 1) begin : bm
                wire sa, sb, gf;
                wire [4:0] er;
                wire [15:0] lf;
                if (gi == 0) begin : g0
                    assign sa = dut.GRP0.cl[0].cl_i.bx[bi].box_i.sw_a;
                    assign sb = dut.GRP0.cl[0].cl_i.bx[bi].box_i.sw_b;
                    assign gf = dut.GRP0.cl[0].cl_i.bx[bi].box_i.gflag;
                    assign er = dut.GRP0.cl[0].cl_i.bx[bi].box_i.err;
                    assign lf = dut.GRP0.cl[0].cl_i.bx[bi].box_i.lfsr;
                end else if (gi == 1) begin : g1
                    assign sa = dut.GRP1.cl[0].cl_i.bx[bi].box_i.sw_a;
                    assign sb = dut.GRP1.cl[0].cl_i.bx[bi].box_i.sw_b;
                    assign gf = dut.GRP1.cl[0].cl_i.bx[bi].box_i.gflag;
                    assign er = dut.GRP1.cl[0].cl_i.bx[bi].box_i.err;
                    assign lf = dut.GRP1.cl[0].cl_i.bx[bi].box_i.lfsr;
                end else if (gi == 2) begin : g2
                    assign sa = dut.GRP2.cl[0].cl_i.bx[bi].box_i.sw_a;
                    assign sb = dut.GRP2.cl[0].cl_i.bx[bi].box_i.sw_b;
                    assign gf = dut.GRP2.cl[0].cl_i.bx[bi].box_i.gflag;
                    assign er = dut.GRP2.cl[0].cl_i.bx[bi].box_i.err;
                    assign lf = dut.GRP2.cl[0].cl_i.bx[bi].box_i.lfsr;
                end else begin : g3
                    assign sa = dut.GRP3.cl[0].cl_i.bx[bi].box_i.sw_a;
                    assign sb = dut.GRP3.cl[0].cl_i.bx[bi].box_i.sw_b;
                    assign gf = dut.GRP3.cl[0].cl_i.bx[bi].box_i.gflag;
                    assign er = dut.GRP3.cl[0].cl_i.bx[bi].box_i.err;
                    assign lf = dut.GRP3.cl[0].cl_i.bx[bi].box_i.lfsr;
                end
                localparam integer ID = gi*BPG + bi;
                reg pa, pb; reg [15:0] pl;
                integer ta_rise;
                initial begin pa = 1; pb = 0; pl = 0; ta_rise = -1; end
                always @(posedge clk) begin
                    if (monitor_on) begin
                        if (sa !== pa || sb !== pb) cnt_tog[ID] = cnt_tog[ID] + 1;
                        if (lf !== pl) cnt_lfsr[ID] = cnt_lfsr[ID] + 1;
                        if (sa && !pa) begin
                            cnt_arise[ID] = cnt_arise[ID] + 1;
                            ta_rise = t;
                            // the flag for the period that starts now is
                            // loaded at the same edge as the wrap; sample it
                            // a little later (see below)
                        end
                        if (sb && !pb) cnt_brise[ID] = cnt_brise[ID] + 1;
                        // B transition that marks "A delayed by err":
                        //  baseline: B rises;  anti-phase: B falls
                        if (ta_rise >= 0 &&
                            (((mode == 2'b00) && sb && !pb) || ((mode != 2'b00) && !sb && pb))) begin
                            if ((t - ta_rise) !== er * divv) begin
                                if (errors < 20)
                                    $display("FAIL box %0d: B shift %0d clocks, expected err %0d x div %0d (mode %0d)",
                                             ID, t - ta_rise, er, divv, mode);
                                errors = errors + 1;
                            end
                            cnt_shift[ID] = cnt_shift[ID] + 1;
                            hist_err[er] = hist_err[er] + 1;
                            if (er > maxerr[ID]) maxerr[ID] = er;
                            if (gf) cnt_gflag[ID] = cnt_gflag[ID] + 1;
                            ta_rise = -1;
                        end
                    end
                    pa = sa; pb = sb; pl = lf;
                end
            end
        end
    endgenerate

    task fail(input [8*120-1:0] msg);
        begin $display("FAIL: %0s", msg); errors = errors + 1; end
    endtask

    // ---- one test window ----
    integer sumA, sumB, sumG, sumT, sumL, sumS, nen, i, mx, periods_exp, dmax;
    task window(input [1:0] m, input [1:0] sp, input [1:0] ds, input [2:0] gm,
                input [3:0] g, input lg, input integer nper);
        begin
            mode = m; speed = sp; dsel = ds; gmax = gm; grp = g; legacy = lg;
            divv = 1 << sp;
            run = 0; rst = 1; repeat (20) @(posedge clk); rst = 0; repeat (20) @(posedge clk);
            clear_counts; monitor_on = 1;
            run = 1;
            repeat (nper * 256 * divv + 40) @(posedge clk);
            run = 0;
            repeat (400) @(posedge clk);      // let the last scan land
            monitor_on = 0;
            sumA = 0; sumB = 0; sumG = 0; sumT = 0; sumL = 0; sumS = 0; nen = 0; mx = 0;
            for (i = 0; i < NB; i = i + 1) begin
                if (g[i / BPG]) begin
                    nen = nen + 1;
                    sumA = sumA + cnt_arise[i]; sumB = sumB + cnt_brise[i];
                    sumG = sumG + cnt_gflag[i]; sumL = sumL + cnt_lfsr[i];
                    sumS = sumS + cnt_shift[i];
                    if (maxerr[i] > mx) mx = maxerr[i];
                end else begin
                    if (cnt_tog[i] != 0 || cnt_lfsr[i] != 0) begin
                        $display("FAIL: disabled box %0d moved (tog %0d lfsr %0d)", i, cnt_tog[i], cnt_lfsr[i]);
                        errors = errors + 1;
                    end
                end
            end
            $display("  mode=%0d speed=%0d(div %0d) drift=%0d gmax=%0d groups=%b legacy=%0d | periods hw=%0d | A hw=%0d tb=%0d | B hw=%0d tb=%0d | guard hw=%0d tb=%0d | shifts checked=%0d max err=%0d | lfsr steps/box/period=%0.1f",
                     m, sp, divv, ds, gm, g, lg, per, ta, sumA, tb, sumB, tg, sumG, sumS, mx,
                     (nen > 0) ? (1.0 * sumL / nen / ((per > 0) ? per : 1)) : 0.0);
            // periods: run lasted nper*256*div + 40 clocks
            if (per < nper || per > nper + 1) fail("period count wrong");
            if (cyc < nper * 256 * divv || cyc > nper * 256 * divv + 41) fail("run_cycles wrong");
            // hardware counts only finished periods: within one period of boxes
            if (ta > sumA || sumA - ta > nen) fail("A edge counter mismatch");
            if (tb > sumB || sumB - tb > nen) fail("B edge counter mismatch");
            if (sumA < nen * (nper - 1)) fail("too few A edges");
            if (nen > 0 && sumS < nen * (nper - 2)) fail("too few B-shift checks");
            // guard: hardware counts flags for finished periods (+-1 period)
            if (m == 2'b10) begin
                if ((tg > sumG + nen) || (sumG > tg + nen)) fail("guard counter mismatch");
                if (mx > gm) fail("guard did not clamp the drift");
                if (ds == 2 && gm == 2 && sumG < sumS / 2) fail("guard acted too rarely");
            end else if (tg != 0) fail("guard counted outside guard mode");
            dmax = (ds == 0) ? 0 : (ds == 1) ? 10 : 20;
            if (mx > dmax) fail("drift above range");
            if (m != 2'b10 && ds == 2 && nen > 0 && mx < 15) fail("full drift never got large");
            if (lg == 0 && nen > 0 && sumL > nen * (per + 2)) fail("quiet mode LFSR stepped more than once per period");
            if (lg == 1 && nen > 0 && sumL < nen * per * 200 * divv) fail("legacy LFSR not stepping every clock");
        end
    endtask

    integer fullhist_ok;
    initial begin
        clear_counts;
        $display("=== bg_core testbench, NBOXES=%0d ===", NB);
        // main modes, full settings
        window(0, 0, 2, 2, 4'hF, 1, 12);
        window(1, 0, 2, 2, 4'hF, 1, 12);
        window(2, 0, 2, 2, 4'hF, 1, 12);
        // quiet background
        window(0, 0, 2, 2, 4'hF, 0, 12);
        window(2, 0, 2, 2, 4'hF, 0, 12);
        // speed sweep
        window(1, 1, 2, 2, 4'hF, 0, 8);
        window(1, 2, 2, 2, 4'hF, 0, 6);
        window(2, 3, 2, 2, 4'hF, 0, 5);
        window(0, 3, 2, 2, 4'hF, 0, 5);
        // drift sweep
        window(0, 0, 0, 2, 4'hF, 0, 8);
        window(1, 0, 1, 2, 4'hF, 0, 8);
        window(2, 0, 0, 2, 4'hF, 0, 8);
        // guard strength
        window(2, 0, 2, 1, 4'hF, 0, 10);
        window(2, 0, 2, 4, 4'hF, 0, 10);
        // groups on
        window(0, 0, 2, 2, 4'b0001, 0, 8);
        window(1, 0, 2, 2, 4'b0011, 0, 8);
        window(2, 0, 2, 2, 4'b0100, 0, 8);
        window(2, 0, 2, 2, 4'b1000, 1, 8);
        // boxes off: run=0 for a while, nothing may move
        mode = 1; grp = 4'hF; rst = 1; repeat (20) @(posedge clk); rst = 0;
        clear_counts; monitor_on = 1; repeat (3000) @(posedge clk); monitor_on = 0;
        sumT = 0; for (i = 0; i < NB; i = i + 1) sumT = sumT + cnt_tog[i] + cnt_lfsr[i];
        $display("  boxes off (run=0): toggles+lfsr steps = %0d, periods = %0d", sumT, per);
        if (sumT != 0 || per != 0) fail("something moved with run=0");
        // drift distribution check from a long full-drift window
        window(0, 0, 2, 2, 4'hF, 0, 40);
        fullhist_ok = 1;
        for (i = 0; i <= 20; i = i + 1) if (hist_err[i] == 0) fullhist_ok = 0;
        $write("  drift histogram 0..20:"); for (i = 0; i <= 20; i = i + 1) $write(" %0d", hist_err[i]); $write("\n");
        if (!fullhist_ok) fail("some drift value 0..20 never appeared");
        if (errors == 0) $display("TB_CORE PASS");
        else $display("TB_CORE FAIL (%0d errors)", errors);
        $finish;
    end
endmodule
