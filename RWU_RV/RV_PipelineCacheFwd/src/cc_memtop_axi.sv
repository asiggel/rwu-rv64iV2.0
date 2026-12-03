// cc_memtop_axi.sv - memory subsystem of Variant B on the AXI4 bus
//
//   CPU I-bus -> asICache ------------------------> AXI4 master M0
//   CPU D-bus -> address decode:
//     bit 32 = 1 (peripheral region)  -> cc_axi4_uncached -> AXI4 master M2
//     Scratchpad region               -> asScratch (tightly coupled, no AXI4)
//     otherwise (Flash region)        -> asDCache --------> AXI4 master M1
//   The three AXI4 masters go to cc_axi4_ic in as_top_mem.
//
// Replaces asMemTop + asMemArb + the Wishbone peripheral bridge in Variant B
// (asMemTop stays for its block testbench).
//
// Store completion: a store to the peripheral region completes with the
// AXI4 B response (store access fault on SLVERR/DECERR), so the CPU waits
// for dc_rvalid/dc_err on every store. Scratchpad and D-Cache stores have
// no response of their own; they are completed in the request cycle, which
// keeps their timing unchanged.
//
// Spec: RV_PipelineCacheFwd/spec/03_arch/03_arch_bus_concept.tex
`timescale 1ns/1ps

import as_pack::*;

module cc_memtop_axi #(
    parameter int             CACHE_SIZE_B = 4096,
    parameter int             WAYS         = 4,
    parameter int             LINE_BYTES   = 32,
    parameter int             PA_WIDTH     = 32,
    parameter int             AXI_DW       = 64,
    parameter int             AXI_AW       = 33,
    parameter int             SP_DEPTH     = 1024,
    parameter logic [31:0]    SP_BASE      = 32'h0000_0000
) (
    input  logic       clk_i,
    input  logic       rst_i,
    as_icache_if.cache icpu_if,
    as_dcache_if.cache dcpu_if,
    as_axi4_if.master  icache_axi,
    as_axi4_if.master  dcache_axi,
    as_axi4_if.master  unc_axi
);

    // ── typedefs / localparams ───────────────────────────────────
    localparam int          SP_SIZE_B = SP_DEPTH * 8;
    localparam logic [31:0] SP_TOP_C  = SP_BASE + 32'(SP_SIZE_B);

    typedef enum logic [1:0] {
        TGT_DC  = 2'd0,
        TGT_SP  = 2'd1,
        TGT_UNC = 2'd2
    } tgt_t;

    // ── signal declarations ──────────────────────────────────────
    tgt_t        tgt_s;          // target of the request in this cycle
    tgt_t        tgt_r;          // target of the request in flight
    tgt_t        tgt_active_s;
    logic        st_done_s;      // scratchpad / D-Cache store completes now
    logic        unc_rvalid_s;
    logic        unc_err_s;
    logic [63:0] unc_rdata_s;

    as_dcache_if dcache_if (.clk_i(clk_i), .rst_i(rst_i));
    as_dcache_if scratch_if(.clk_i(clk_i), .rst_i(rst_i));

    // ── assign statements ────────────────────────────────────────
    assign tgt_active_s = dcpu_if.dc_req ? tgt_s : tgt_r;
    assign st_done_s    = dcpu_if.dc_req && dcpu_if.dc_wr && (tgt_s != TGT_UNC);

    assign dcache_if.dc_addr  = dcpu_if.dc_addr;
    assign dcache_if.dc_req   = dcpu_if.dc_req && (tgt_s == TGT_DC);
    assign dcache_if.dc_wr    = dcpu_if.dc_wr;
    assign dcache_if.dc_size  = dcpu_if.dc_size;
    assign dcache_if.dc_wdata = dcpu_if.dc_wdata;
    assign dcache_if.dc_wstrb = dcpu_if.dc_wstrb;
    assign dcache_if.dc_flush = dcpu_if.dc_flush;

    assign scratch_if.dc_addr  = dcpu_if.dc_addr;
    assign scratch_if.dc_req   = dcpu_if.dc_req && (tgt_s == TGT_SP);
    assign scratch_if.dc_wr    = dcpu_if.dc_wr;
    assign scratch_if.dc_size  = dcpu_if.dc_size;
    assign scratch_if.dc_wdata = dcpu_if.dc_wdata;
    assign scratch_if.dc_wstrb = dcpu_if.dc_wstrb;
    assign scratch_if.dc_flush = 1'b0;

    assign dcpu_if.dc_flush_done = dcache_if.dc_flush_done;

    // ── always_comb blocks ───────────────────────────────────────
    always_comb
    begin
        /* verilator lint_off UNSIGNED */ // SP_BASE = 0 is a valid instantiation
        if (dcpu_if.dc_addr[32])
            tgt_s = TGT_UNC;
        else if ((dcpu_if.dc_addr[PA_WIDTH-1:0] >= SP_BASE) &&
                 (dcpu_if.dc_addr[PA_WIDTH-1:0] <  SP_TOP_C))
            tgt_s = TGT_SP;
        else
            tgt_s = TGT_DC;
        /* verilator lint_on UNSIGNED */
    end

    always_comb
    begin
        case (tgt_active_s)
            TGT_SP: begin
                dcpu_if.dc_stall  = scratch_if.dc_stall;
                dcpu_if.dc_rvalid = scratch_if.dc_rvalid || st_done_s;
                dcpu_if.dc_rdata  = scratch_if.dc_rdata;
                dcpu_if.dc_err    = scratch_if.dc_err;
            end
            TGT_UNC: begin
                dcpu_if.dc_stall  = 1'b0;
                dcpu_if.dc_rvalid = unc_rvalid_s;
                dcpu_if.dc_rdata  = unc_rdata_s;
                dcpu_if.dc_err    = unc_err_s;
            end
            default: begin
                dcpu_if.dc_stall  = dcache_if.dc_stall;
                dcpu_if.dc_rvalid = dcache_if.dc_rvalid || st_done_s;
                dcpu_if.dc_rdata  = dcache_if.dc_rdata;
                dcpu_if.dc_err    = dcache_if.dc_err;
            end
        endcase
    end

    // ── always_ff blocks ─────────────────────────────────────────
    always_ff @(posedge clk_i, posedge rst_i)
    begin
        if (rst_i)
            tgt_r <= TGT_DC;
        else if (dcpu_if.dc_req)
            tgt_r <= tgt_s;
    end

    // ── module instantiations ────────────────────────────────────
    asICache #(
        .CACHE_SIZE_B(CACHE_SIZE_B),
        .WAYS        (WAYS),
        .LINE_BYTES  (LINE_BYTES),
        .PA_WIDTH    (PA_WIDTH),
        .AXI_DW      (AXI_DW)
    ) icache (
        .clk_i  (clk_i),
        .rst_i  (rst_i),
        .cpu_if (icpu_if),
        .axi_if (icache_axi)
    );

    asDCache #(
        .CACHE_SIZE_B(CACHE_SIZE_B),
        .WAYS        (WAYS),
        .LINE_BYTES  (LINE_BYTES),
        .PA_WIDTH    (PA_WIDTH),
        .AXI_DW      (AXI_DW)
    ) dcache (
        .clk_i  (clk_i),
        .rst_i  (rst_i),
        .cpu_if (dcache_if),
        .axi_if (dcache_axi)
    );

    asScratch #(
        .SP_DEPTH(SP_DEPTH)
    ) scratch (
        .clk_i  (clk_i),
        .rst_i  (rst_i),
        .cpu_if (scratch_if)
    );

    cc_axi4_uncached #(
        .ADDR_W(AXI_AW),
        .AXI_ID(4'h3)
    ) uncached (
        .clk_i   (clk_i),
        .rst_i   (rst_i),
        .req_i   (dcpu_if.dc_req && (tgt_s == TGT_UNC)),
        .wr_i    (dcpu_if.dc_wr),
        .size_i  (dcpu_if.dc_size),
        .addr_i  (dcpu_if.dc_addr),
        .wdata_i (dcpu_if.dc_wdata),
        .wstrb_i (dcpu_if.dc_wstrb),
        .rvalid_o(unc_rvalid_s),
        .err_o   (unc_err_s),
        .rdata_o (unc_rdata_s),
        .m_axi   (unc_axi)
    );

endmodule : cc_memtop_axi
