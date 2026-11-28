// ============================================================================
// Bard Guard -- AXI-Lite register block for the AWS F2 shell (OCL interface).
// Hive Pulse Interactive, Step 3 FPGA design, 2026-11-20.
//
// The host (fpga-pci peek/poke on AppPF BAR0) talks to the Bard Guard core
// through this block. Plain Verilog-2001, one outstanding transaction,
// single clock. It is the only part of the F2 wrapper that has behaviour
// worth unit-testing, so it lives on its own and has its own testbench
// (bard_guard_regs_tb.v). The SystemVerilog CL top (cl_bard_guard.sv)
// just wires it to the shell's ocl_* ports and to bard_guard_top.
//
// Register map (32-bit, byte addresses):
//   0x00 CONTROL  (RW) bit 0: run, bits 2:1: mode (00 baseline,
//                   01 checkerboard, 10 guard), bit 3: soft reset
//                   (write 1: resets the core + counters, self-clearing,
//                   run ends up 0)
//   0x04 STATUS   (RO) bit 0: run
//   0x08 A_EDGES_LO (RO)   0x0C A_EDGES_HI (RO)
//   0x10 B_EDGES_LO (RO)   0x14 B_EDGES_HI (RO)
//   0x18 GUARD_CORR_LO(RO) 0x1C GUARD_CORR_HI(RO)
//   0x20 PERIODS  (RO) number of periods completed since reset
//   0x24 NBOXES   (RO) boxes in the tiled array
//   0x28 ID       (RO) 0x42475244 ("BGRD")
// Writes to read-only addresses are ignored but still ACKed OKAY.
// ============================================================================
`timescale 1ns / 1ps

module bard_guard_regs #(
    parameter NBOXES = 1024
)(
    input  wire        clk,
    input  wire        rst_n,          // active low (from rst_main_n)

    // AXI-Lite slave (shell OCL interface, 32-bit data)
    input  wire [31:0] s_awaddr,
    input  wire        s_awvalid,
    output wire        s_awready,
    input  wire [31:0] s_wdata,
    input  wire [3:0]  s_wstrb,
    input  wire        s_wvalid,
    output wire        s_wready,
    output wire [1:0]  s_bresp,
    output wire        s_bvalid,
    input  wire        s_bready,
    input  wire [31:0] s_araddr,
    input  wire        s_arvalid,
    output wire        s_arready,
    output wire [31:0] s_rdata,
    output wire [1:0]  s_rresp,
    output wire        s_rvalid,
    input  wire        s_rready,

    // Core control
    output wire        core_run,
    output wire [1:0]  core_mode,
    output wire        core_rst,       // active high

    // Core counters (read-only to the host)
    input  wire [63:0] total_a_edges,
    input  wire [63:0] total_b_edges,
    input  wire [63:0] guard_corrections,
    input  wire        period_tick
);

    // ---- control registers ----
    reg       reg_run;
    reg [1:0] reg_mode;
    reg       soft_rst;   // high for exactly one clock after a reset write
    assign core_run  = reg_run;
    assign core_mode = reg_mode;
    assign core_rst  = ~rst_n | soft_rst;

    // ---- period counter ----
    reg [31:0] periods;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            periods <= 32'd0;
        else if (soft_rst)
            periods <= 32'd0;
        else if (period_tick)
            periods <= periods + 1'b1;
    end

    // ---- write channel: accept AW and W in either order ----
    reg        aw_got, w_got, bvalid_q;
    reg [31:0] awaddr_q, wdata_q;
    assign s_awready = ~aw_got;
    assign s_wready  = ~w_got;
    assign s_bvalid  = bvalid_q;
    assign s_bresp   = 2'b00;   // OKAY, always

    wire do_write = aw_got && w_got && !bvalid_q;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            aw_got <= 1'b0; w_got <= 1'b0; bvalid_q <= 1'b0;
            reg_run <= 1'b0; reg_mode <= 2'b00; soft_rst <= 1'b0;
        end else begin
            // soft reset lasts one clock, and it stops the run
            if (soft_rst) begin
                soft_rst <= 1'b0;
                reg_run  <= 1'b0;
            end
            if (s_awvalid && s_awready) begin
                aw_got   <= 1'b1;
                awaddr_q <= s_awaddr;
            end
            if (s_wvalid && s_wready) begin
                w_got   <= 1'b1;
                wdata_q <= s_wdata;
            end
            if (do_write) begin
                if (awaddr_q[7:0] == 8'h00 && s_wstrb[0]) begin
                    reg_run  <= wdata_q[0];
                    reg_mode <= wdata_q[2:1];
                    if (wdata_q[3])
                        soft_rst <= 1'b1;
                end
                // any other address: ignore the data, still ACK
                bvalid_q <= 1'b1;
                aw_got   <= 1'b0;
                w_got    <= 1'b0;
            end
            if (bvalid_q && s_bready)
                bvalid_q <= 1'b0;
        end
    end

    // ---- read channel ----
    reg        rvalid_q;
    reg [31:0] rdata_q;
    assign s_arready = ~rvalid_q;
    assign s_rvalid  = rvalid_q;
    assign s_rdata   = rdata_q;
    assign s_rresp   = 2'b00;   // OKAY, always

    // Read mux: what each address returns.
    function [31:0] read_data;
        input [31:0] addr;
        begin
            case (addr[7:0])
                8'h00:   read_data = {29'd0, reg_mode, reg_run};
                8'h04:   read_data = {31'd0, reg_run};
                8'h08:   read_data = total_a_edges[31:0];
                8'h0C:   read_data = total_a_edges[63:32];
                8'h10:   read_data = total_b_edges[31:0];
                8'h14:   read_data = total_b_edges[63:32];
                8'h18:   read_data = guard_corrections[31:0];
                8'h1C:   read_data = guard_corrections[63:32];
                8'h20:   read_data = periods;
                8'h24:   read_data = NBOXES;
                8'h28:   read_data = 32'h42475244; // "BGRD"
                default: read_data = 32'd0;
            endcase
        end
    endfunction

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rvalid_q <= 1'b0;
            rdata_q  <= 32'd0;
        end else begin
            if (s_arvalid && s_arready) begin
                rdata_q  <= read_data(s_araddr);
                rvalid_q <= 1'b1;
            end
            if (rvalid_q && s_rready)
                rvalid_q <= 1'b0;
        end
    end

endmodule
