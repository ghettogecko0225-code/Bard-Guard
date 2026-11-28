`timescale 1ns/1ps
module tb_t2; reg clk=0; always #2 clk=~clk; wire [31:0] rd;
bg_tdc #(.NCARRY(4)) u(.clk(clk),.coarse(4'd8),.thr(9'd100),.sen(1'b1),.sclr(1'b0),.raddr(7'd2),.rdata(rd));
initial begin #4000; $display("done %d", rd); $finish; end endmodule
