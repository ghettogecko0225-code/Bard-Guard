// ============================================================================
// Bard Guard -- testbench: runs all three modes and writes the numbers out.
//   mode 0 = baseline (in phase)
//   mode 1 = checkerboard (180 deg, no guard)
//   mode 2 = checkerboard + guard (drift clamped to ~0.05 rad)
//
// Writes:
//   results.csv -- every period, every box's phase error + guard state.
//     analyze.py turns that into mean power per mode with the sim's exact
//     formulas and compares with the 1M-box run.
//   wave.csv -- box 0's switch waveforms for the first 3 periods of each
//     mode. analyze.py checks every switch edge in it against the drift
//     register (the edge-separation proof) and draws the timing diagram.
// ============================================================================
`timescale 1ns / 1ps

module bard_guard_tb;
    parameter NBOXES = 32;
    parameter PERIODS = 200;

    reg clk = 0, rst = 1, run = 0;
    reg [1:0] mode = 2'b00;
    wire [NBOXES-1:0] sw_a_bus, sw_b_bus, guard_bus;
    wire [NBOXES*8-1:0] err_flat;
    wire [63:0] total_a_edges, total_b_edges, guard_corrections;
    wire period_tick;

    bard_guard_top #(.NBOXES(NBOXES)) dut (
        .clk(clk), .rst(rst), .run(run), .mode(mode),
        .sw_a_bus(sw_a_bus), .sw_b_bus(sw_b_bus), .guard_bus(guard_bus),
        .err_flat(err_flat),
        .total_a_edges(total_a_edges), .total_b_edges(total_b_edges),
        .guard_corrections(guard_corrections),
        .period_tick(period_tick)
    );

    always #5 clk = ~clk;

    // ---- box 0 signals for the waveform capture ----
    wire sw_a0 = sw_a_bus[0];
    wire sw_b0 = sw_b_bus[0];
    wire guard0 = guard_bus[0];

    integer fcsv, fwave;
    integer wave_clocks = 0;
    reg wave_recording = 0;
    integer wave_clk_count = 0;

    // Waveform capture: first 3 periods (768 clocks) of each mode, box 0.
    always @(posedge clk) begin
        if (wave_recording && wave_clocks < 768) begin
            $fwrite(fwave, "%0d,%0d,%0d,%0d,%0d\n",
                    mode, wave_clk_count, sw_a0, sw_b0, guard0);
            wave_clocks = wave_clocks + 1;
            wave_clk_count = wave_clk_count + 1;
        end
    end

    task run_mode;
        input [1:0] m;
        integer p, b;
        begin
            run = 0;
            #10;
            mode = m;
            rst = 1;
            #100;
            rst = 0; run = 1;
            wave_recording = 1; wave_clocks = 0;
            for (p = 0; p < PERIODS; p = p + 1) begin
                @(posedge period_tick);
                for (b = 0; b < NBOXES; b = b + 1)
                    $fwrite(fcsv, "%0d,%0d,%0d,%0d,%0d\n",
                            m, p, b, err_flat[b*8 +: 8], guard_bus[b]);
            end
            run = 0;
            wave_recording = 0;
            $display("MODE %0d DONE: a_edges=%0d b_edges=%0d guard_corrections=%0d",
                     m, total_a_edges, total_b_edges, guard_corrections);
        end
    endtask

    initial begin
        fcsv = $fopen("results.csv", "w");
        $fwrite(fcsv, "mode,period,box,err_steps,guard_active\n");
        fwave = $fopen("wave.csv", "w");
        $fwrite(fwave, "mode,clock,sw_a,sw_b,guard\n");

        $display("=== BARD GUARD RTL SIM: %0d boxes x %0d periods x 3 modes ===",
                 NBOXES, PERIODS);
        run_mode(2'b00);
        run_mode(2'b01);
        run_mode(2'b10);

        $fclose(fcsv);
        $fclose(fwave);
        $display("=== SIM DONE ===");
        $finish;
    end
endmodule
