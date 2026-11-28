// ============================================================================
// Bard Guard Step 4 -- pipelined adder tree (one register per level).
// N inputs of W bits -> one sum of W+L bits, L = clog2(N) levels.
// 'vin' travels alongside so 'vout' marks when 'sum' is valid.
// ============================================================================
`timescale 1ns / 1ps

module bg_sumtree #(
    parameter N = 8,
    parameter W = 7
)(
    input  wire             clk,
    input  wire [N*W-1:0]   din,
    input  wire             vin,
    output wire [W+((N>1)?$clog2(N):0)-1:0] sum,
    output wire             vout
);
    localparam L  = (N > 1) ? $clog2(N) : 0;
    localparam WO = W + L;

    // level l registers live in lvl[l].o[k] (unpacked arrays per level,
    // so simulation does not drag one huge vector around)
    reg [L:0] v;
    genvar l;
    generate
        for (l = 0; l < L; l = l + 1) begin : lvl
            localparam integer NIN  = (N + (1 << l) - 1) >> l;       // nodes at level l
            localparam integer NOUT = (NIN + 1) >> 1;                 // nodes at level l+1
            reg [WO-1:0] o [0:NOUT-1];
            integer k;
            if (l == 0) begin : src0
                always @(posedge clk)
                    for (k = 0; k < NOUT; k = k + 1)
                        if (2*k + 1 < NIN) o[k] <= din[(2*k)*W +: W] + din[(2*k+1)*W +: W];
                        else               o[k] <= din[(2*k)*W +: W];
            end else begin : srcn
                always @(posedge clk)
                    for (k = 0; k < NOUT; k = k + 1)
                        if (2*k + 1 < NIN) o[k] <= lvl[l-1].o[2*k] + lvl[l-1].o[2*k+1];
                        else               o[k] <= lvl[l-1].o[2*k];
            end
        end
        if (L == 0) begin : pass
            assign sum = din[W-1:0];
        end else begin : res
            assign sum = lvl[L-1].o[0];
        end
    endgenerate

    always @(posedge clk) v <= {v[L-1+((L==0)?1:0):0], vin};
    assign vout = (L == 0) ? vin : v[L-1+((L==0)?1:0)];
endmodule
