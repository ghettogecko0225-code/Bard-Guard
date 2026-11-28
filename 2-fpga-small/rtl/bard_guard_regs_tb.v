// ============================================================================
// Bard Guard -- testbench for the AXI-Lite register block.
// Drives real AXI-Lite transactions (AW/W in both orders, reads) and checks
// the register map, the soft reset, and the counter pass-through.
//
// NOTE: all stimulus is driven on the FALLING clock edge. Driving on the
// rising edge races with the DUT's sampling in Icarus (the testbench's
// post-edge read of arready/awready sees the value AFTER the DUT's
// nonblocking update, so a wait-for-ready loop deadlocks). Negedge driving
// keeps every signal stable well before the rising edge that samples it.
// ============================================================================
`timescale 1ns / 1ps

module bard_guard_regs_tb;
    reg clk = 0, rst_n = 0;
    reg [31:0] awaddr, wdata, araddr;
    reg [3:0]  wstrb;
    reg awvalid, wvalid, bready, arvalid, rready;
    wire awready, wready, bvalid, arready, rvalid;
    wire [1:0] bresp, rresp;
    wire [31:0] rdata;
    wire core_run, core_rst;
    wire [1:0] core_mode;

    // Fake core counters the regs block passes through.
    reg [63:0] total_a_edges = 64'h00000002_00000001;
    reg [63:0] total_b_edges = 64'h00000003_00000004;
    reg [63:0] guard_corr    = 64'h00000005_00000006;
    reg period_tick = 0;

    // Did core_rst ever go high since the flag was last cleared?
    reg saw_rst_pulse = 0;
    always @(posedge clk) if (core_rst) saw_rst_pulse <= 1'b1;

    bard_guard_regs #(.NBOXES(1024)) dut (
        .clk(clk), .rst_n(rst_n),
        .s_awaddr(awaddr), .s_awvalid(awvalid), .s_awready(awready),
        .s_wdata(wdata), .s_wstrb(wstrb), .s_wvalid(wvalid), .s_wready(wready),
        .s_bresp(bresp), .s_bvalid(bvalid), .s_bready(bready),
        .s_araddr(araddr), .s_arvalid(arvalid), .s_arready(arready),
        .s_rdata(rdata), .s_rresp(rresp), .s_rvalid(rvalid), .s_rready(rready),
        .core_run(core_run), .core_mode(core_mode), .core_rst(core_rst),
        .total_a_edges(total_a_edges), .total_b_edges(total_b_edges),
        .guard_corrections(guard_corr), .period_tick(period_tick)
    );

    always #5 clk = ~clk;

    integer errors = 0;
    reg [31:0] v;

    task check;
        input [31:0] got, want;
        input [8*40-1:0] name;
        begin
            if (got !== want) begin
                $display("  FAIL %0s: got %h want %h", name, got, want);
                errors = errors + 1;
            end else
                $display("  ok   %0s = %h", name, got);
        end
    endtask

    // Wait for the B handshake after a write was accepted.
    task wait_b;
        begin
            while (!bvalid) @(posedge clk);
            @(negedge clk); bready = 1;
            @(posedge clk); #1; bready = 0;
        end
    endtask

    // AXI-Lite write: AW and W together.
    task axi_write;
        input [31:0] addr, data;
        begin
            @(negedge clk);
            awaddr = addr; wdata = data; wstrb = 4'hF;
            awvalid = 1; wvalid = 1;
            @(posedge clk); #1;      // DUT latches AW + W on this edge
            awvalid = 0; wvalid = 0;
            wait_b;
            if (bresp !== 2'b00) begin
                $display("  FAIL write bresp %b", bresp);
                errors = errors + 1;
            end
        end
    endtask

    // AXI-Lite write: W first, AW a cycle later (either-order handling).
    task axi_write_w_first;
        input [31:0] addr, data;
        begin
            @(negedge clk);
            wdata = data; wstrb = 4'hF; wvalid = 1; awvalid = 0;
            @(posedge clk); #1;      // DUT latches W
            @(negedge clk);
            awaddr = addr; awvalid = 1;
            @(posedge clk); #1;      // DUT latches AW
            awvalid = 0; wvalid = 0;
            wait_b;
            if (bresp !== 2'b00) begin
                $display("  FAIL write bresp %b", bresp);
                errors = errors + 1;
            end
        end
    endtask

    task axi_read;
        input [31:0] addr;
        output [31:0] data;
        begin
            @(negedge clk);
            araddr = addr; arvalid = 1;
            @(posedge clk); #1;      // DUT latches AR, asserts RVALID
            arvalid = 0;
            while (!rvalid) @(posedge clk);
            data = rdata;
            if (rresp !== 2'b00) begin
                $display("  FAIL read rresp %b", rresp);
                errors = errors + 1;
            end
            @(negedge clk); rready = 1;
            @(posedge clk); #1; rready = 0;
        end
    endtask

    initial begin
        awaddr = 0; wdata = 0; wstrb = 0; araddr = 0;
        awvalid = 0; wvalid = 0; bready = 0; arvalid = 0; rready = 0;
        #20 rst_n = 1;
        $display("=== BARD GUARD REGS TB ===");

        axi_read(32'h28, v); check(v, 32'h42475244, "ID");
        axi_read(32'h24, v); check(v, 32'd1024, "NBOXES");
        axi_read(32'h04, v); check(v, 32'd0, "STATUS run=0 at reset");
        check({31'd0, core_run}, 32'd0, "core_run=0 at reset");
        check({30'd0, core_mode}, 32'd0, "core_mode=0 at reset");

        // Counters pass through (lo/hi).
        axi_read(32'h08, v); check(v, 32'h00000001, "A_EDGES_LO");
        axi_read(32'h0C, v); check(v, 32'h00000002, "A_EDGES_HI");
        axi_read(32'h10, v); check(v, 32'h00000004, "B_EDGES_LO");
        axi_read(32'h14, v); check(v, 32'h00000003, "B_EDGES_HI");
        axi_read(32'h18, v); check(v, 32'h00000006, "GUARD_LO");
        axi_read(32'h1C, v); check(v, 32'h00000005, "GUARD_HI");

        // Write CONTROL: run=1, mode=10 (guard). W-first order.
        axi_write_w_first(32'h00, 32'h00000005);
        axi_read(32'h00, v); check(v, 32'h00000005, "CONTROL readback");
        axi_read(32'h04, v); check(v, 32'h00000001, "STATUS run=1");
        check({31'd0, core_run}, 32'd1, "core_run=1");
        check({30'd0, core_mode}, 32'd2, "core_mode=guard");

        // Write to a read-only address: ignored, still ACKed.
        axi_write(32'h08, 32'hDEADBEEF);
        axi_read(32'h08, v); check(v, 32'h00000001, "RO write ignored");

        // Period counting.
        @(negedge clk); period_tick = 1;
        @(negedge clk); period_tick = 0;
        @(negedge clk); period_tick = 1;
        @(negedge clk); period_tick = 0;
        axi_read(32'h20, v); check(v, 32'd2, "PERIODS=2");

        // Soft reset: write CONTROL bit 3. The reset pulse is one clock
        // wide and happens during the write, so watch for it with the
        // flag instead of sampling core_rst after the write returns.
        saw_rst_pulse = 0;
        axi_write(32'h00, 32'h00000008);
        if (!saw_rst_pulse) begin
            $display("  FAIL core_rst did not pulse after soft reset");
            errors = errors + 1;
        end else
            $display("  ok   core_rst pulsed");
        axi_read(32'h04, v); check(v, 32'd0, "STATUS run=0 after reset");
        axi_read(32'h20, v); check(v, 32'd0, "PERIODS=0 after reset");
        check({31'd0, core_rst}, 32'd0, "core_rst back low");

        // Write CONTROL again (AW+W together): mode=01, run=1.
        axi_write(32'h00, 32'h00000003);
        axi_read(32'h00, v); check(v, 32'h00000003, "CONTROL after reset");

        if (errors == 0)
            $display("REGS TB PASSED");
        else
            $display("REGS TB FAILED: %0d errors", errors);
        $finish;
    end

    initial begin
        #200000;
        $display("REGS TB TIMEOUT");
        $finish;
    end
endmodule
