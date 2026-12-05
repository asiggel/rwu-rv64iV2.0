
// asTopMem.sv – Pipeline-cache-with-forwarding version (RV_PipelineCacheFwd)
//
// Variant B: 5-stage pipeline cc_cpupipefwd, I-/D-Cache + Scratchpad, QSPI XIP.
// On-chip bus (spec 03_arch_bus_concept.tex):
//   AXI4 interconnect cc_axi4_ic
//     masters: M0 I-Cache, M1 D-Cache, M2 uncached CPU port (cc_memtop_axi)
//     slaves:  S0 QSPI data port (Flash region, bit 32 = 0)
//              S1 cc_axi4_axil_bridge (peripheral region, bit 32 = 1)
//   AXI4-Lite behind the bridge: GPIO0, QSPI0 cfg, CGU, UART0, ICU0, each
//   with BPI_TYPE = "AXIL" (kernels unchanged).
`timescale 1ns/1ps

import as_pack::*;

module as_top_mem (
    input  logic                    clk_i,
    input  logic                    rst_i,
    // JTAG
    input  logic                    tck_i,
    input  logic                    trst_i,
    input  logic                    tms_i,
    input  logic                    tdi_i,
    output logic                    tdo_o,
    output logic                    tdo_oe_o,
    // GPIO: tri-state in the pad ring (cc_chip_top) or in the testbench
    output logic [nr_gpios-1:0]        gpio_o,
    output logic [nr_gpios-1:0]        gpio_oe_o,
    input  logic [nr_gpios-1:0]        gpio_i,
    output logic                    cs_o,
    // QSPI flash (physical pins)
    output logic                    sck_o,
    output logic                    flash_cs_o,
    inout  tri   [3:0]              flash_data_io,
    // UART0
    output logic                    uart0_tx_o,
    input  logic                    uart0_rx_i,
    // Test outputs: core clock (also the testbench clock) and core reset,
    // to see the synchronous reset release at the tester
    output logic                    clk_core_o,
    output logic                    rst_core_o
);

  // ── localparams ─────────────────────────────────────────────────
  localparam int AXI_AW   = 33;
  localparam int NR_PER   = 5;
  localparam int PER_AW   = 8;     // register offset bits of every peripheral
  localparam int QSPI_AW  = PER_AW;
  localparam int UART0_AW = PER_AW;
  localparam int ICU0_AW  = PER_AW;
  // AXI4 interconnect: S0 = QSPI data port, S1 = bridge (bit 32 selects)
  localparam logic [1:0][AXI_AW-1:0] IC_BASE = {33'h1_0000_0000, 33'h0_0000_0000};
  localparam logic [1:0][AXI_AW-1:0] IC_MASK = {33'h1_0000_0000, 33'h1_0000_0000};
  // D-Cache > uncached port > I-Cache (0 = highest priority)
  localparam logic [2:0][3:0]        IC_PRIO = {4'd1, 4'd0, 4'd2};
  // Peripherals behind the bridge, 512 B each (Table sysmap)
  localparam int P_GPIO = 0, P_QSPI = 1, P_CGU = 2, P_UART = 3, P_ICU = 4;
  localparam logic [NR_PER-1:0][AXI_AW-1:0] PER_BASE = {
    33'h1_0000_0800,   // ICU0
    33'h1_0000_0600,   // UART0
    33'h1_0000_0400,   // CGU
    33'h1_0000_0200,   // QSPI0 configuration
    33'h1_0000_0000};  // GPIO0
  localparam logic [NR_PER-1:0][AXI_AW-1:0] PER_MASK = {NR_PER{33'h1_FFFF_FE00}};

  // ── Signal declarations ─────────────────────────────────────────
  logic clk_core_s;
  logic dr_cap_s;
  logic clk_div_s;
  logic rst_clk_s;    // CGU dividers: rst_i released synchronously to clk_i
  logic rst_core_s;   // all flip-flops on clk_div_s

  // JTAG — signals driven by JTAG module but not yet consumed by iMem/boundary-scan chain
  /* verilator lint_off UNUSEDSIGNAL */
  logic tap_rst_s;
  logic sc01_tdo_s, sc01_tdi_s, sc01_shift_s, sc01_clock_s;
  logic im_tdo_s, im_tdi_s, im_shift_s, im_clock_s, im_upd_s, im_mode_s;
  logic bs_tdo_s, bs_tdi_s, bs_shift_s, bs_clock_s, bs_upd_s, bs_mode_s;
  /* verilator lint_on UNUSEDSIGNAL */

  // Interrupts
  logic irq_gpiox_s;
  logic irq_uart_s;
  logic qspi_irq_s;
  logic icu_irq_s;    // single line aggregated by the ICU
  logic asGpioCs_s;

  // Internal interfaces
  as_icache_if icpu_if_s (.clk_i(clk_div_s), .rst_i(rst_core_s));
  as_dcache_if dcpu_if_s (.clk_i(clk_div_s), .rst_i(rst_core_s));
  as_axi4_if #(.ADDR_W(AXI_AW)) mst_axi [3] (.clk_i(clk_div_s), .rst_i(rst_core_s));
  as_axi4_if #(.ADDR_W(AXI_AW)) slv_axi [2] (.clk_i(clk_div_s), .rst_i(rst_core_s));
  cc_axil_if #(.ADDR_W(AXI_AW)) per_axil [NR_PER] ();

  // ── assign statements ───────────────────────────────────────────
  // Scan clock mux: no scan chain in this variant (RV_NoPipeline only)
  assign clk_div_s = dr_cap_s ? clk_i : clk_core_s;
  // TEST OUTPUT: clock and reset tapped for observation only; no logic in
  // the clock or reset path.
  assign clk_core_o = clk_div_s;
  assign rst_core_o = rst_core_s;
  assign cs_o      = asGpioCs_s;

  assign bs_tdo_s = 1'b0;
  assign im_tdo_s = 1'b0;

  // ── module instantiations ───────────────────────────────────────
  // rst_i is released at any time; fed directly to the flip-flops, a release
  // close to a clock edge violates recovery on some of them while others
  // leave reset a cycle earlier (RV_NoPipeline post-route GLS, RST-01).
  // One synchronizer per clock domain: the CGU dividers start first, their
  // clock then releases the core two clk_div_s edges later.
  // No scan chain in this variant, so no test-mode masking of the reset.
  cc_rst_sync rst_sync_clk  (.clk_i(clk_i),     .rst_i(rst_i), .rst_o(rst_clk_s));
  cc_rst_sync rst_sync_core (.clk_i(clk_div_s), .rst_i(rst_i), .rst_o(rst_core_s));

  // ── CPU ──────────────────────────────────────────────────────────
  cc_cpupipefwd cpu (
    .clk_i(clk_div_s), .rst_i(rst_core_s), .tck_i(tck_i),
    .ir_o(),
    .dr_cap_i(dr_cap_s),
    .sc01_tdo_o(sc01_tdo_s), .sc01_tdi_i(sc01_tdi_s),
    .sc01_shift_i(sc01_shift_s), .sc01_clock_i(sc01_clock_s),
    .icpu_if(icpu_if_s),
    .dcpu_if(dcpu_if_s),
    .irq_ext_i(icu_irq_s),
    .irq_m_soft_i (1'b0),   // no CLINT in this variant yet
    .irq_m_timer_i(1'b0)
  );

  // ── Memory subsystem: caches, scratchpad, uncached port ──────────
  cc_memtop_axi #(
    .AXI_AW   (AXI_AW),
    .SP_BASE  (32'h0000_0000),
    .SP_DEPTH (1024)
  ) memtop (
    .clk_i     (clk_div_s),
    .rst_i     (rst_core_s),
    .icpu_if   (icpu_if_s),
    .dcpu_if   (dcpu_if_s),
    .icache_axi(mst_axi[0]),
    .dcache_axi(mst_axi[1]),
    .unc_axi   (mst_axi[2])
  );

  // ── AXI4 interconnect (replaces asMemArb) ────────────────────────
  cc_axi4_ic #(
    .NR_MASTERS(3),
    .NR_SLAVES (2),
    .ADDR_W    (AXI_AW),
    .SLV_BASE  (IC_BASE),
    .SLV_MASK  (IC_MASK),
    .M_PRIO    (IC_PRIO),
    .ARB_MODE  ("FIXED")
  ) axi_ic (
    .clk_i(clk_div_s),
    .rst_i(rst_core_s),
    .m_if (mst_axi),
    .s_if (slv_axi)
  );

  // ── AXI4 -> AXI4-Lite bridge with peripheral decoder ─────────────
  cc_axi4_axil_bridge #(
    .NR_PERIPH(NR_PER),
    .ADDR_W   (AXI_AW),
    .P_BASE   (PER_BASE),
    .P_MASK   (PER_MASK)
  ) axil_bridge (
    .clk_i(clk_div_s),
    .rst_i(rst_core_s),
    .s_axi(slv_axi[1]),
    .p_if (per_axil)
  );

  // ── CGU ─────────────────────────────────────────────────────────
  as_cgu_top #(.cguaddr_width(cgu_addr_width), .BPI_TYPE("AXIL")) cgu (
    .clk_i(clk_i), .clk_wb_i(clk_div_s), .rst_i(rst_clk_s), .rst_wb_i(rst_core_s),
    .wbdAddr_i('0), .wbdDat_i('0), .wbdDat_o(), .wbdWe_i(1'b0),
    .wbdSel_i('0), .wbdStb_i(1'b0), .wbdAck_o(), .wbdCyc_i(1'b0),
    .s_awaddr_i (per_axil[P_CGU].awaddr[cgu_addr_width-1:0]),
    .s_awvalid_i(per_axil[P_CGU].awvalid),
    .s_awready_o(per_axil[P_CGU].awready),
    .s_wdata_i  (per_axil[P_CGU].wdata),
    .s_wstrb_i  (per_axil[P_CGU].wstrb),
    .s_wvalid_i (per_axil[P_CGU].wvalid),
    .s_wready_o (per_axil[P_CGU].wready),
    .s_bresp_o  (per_axil[P_CGU].bresp),
    .s_bvalid_o (per_axil[P_CGU].bvalid),
    .s_bready_i (per_axil[P_CGU].bready),
    .s_araddr_i (per_axil[P_CGU].araddr[cgu_addr_width-1:0]),
    .s_arvalid_i(per_axil[P_CGU].arvalid),
    .s_arready_o(per_axil[P_CGU].arready),
    .s_rdata_o  (per_axil[P_CGU].rdata),
    .s_rresp_o  (per_axil[P_CGU].rresp),
    .s_rvalid_o (per_axil[P_CGU].rvalid),
    .s_rready_i (per_axil[P_CGU].rready),
    .clk_bus1_o( /* unused */ ),
    .clk_bus2_o( /* unused */ ),
    .clk_qspi_o( /* unused */ ),
    .clk_core_o(clk_core_s)
  );

  // ── GPIO0 ───────────────────────────────────────────────────────
  as_gpio_top #(.gpioaddr_width(gpio_addr_width), .gpiodata_width(reg_width),
                .BPI_TYPE("AXIL")) asGpio (
    .rst_i(rst_core_s), .clk_i(clk_div_s),
    .wbdAddr_i('0), .wbdDat_i('0), .wbdDat_o(), .wbdWe_i(1'b0),
    .wbdSel_i('0), .wbdStb_i(1'b0), .wbdAck_o(), .wbdCyc_i(1'b0),
    .s_awaddr_i (per_axil[P_GPIO].awaddr[gpio_addr_width-1:0]),
    .s_awvalid_i(per_axil[P_GPIO].awvalid),
    .s_awready_o(per_axil[P_GPIO].awready),
    .s_wdata_i  (per_axil[P_GPIO].wdata),
    .s_wstrb_i  (per_axil[P_GPIO].wstrb),
    .s_wvalid_i (per_axil[P_GPIO].wvalid),
    .s_wready_o (per_axil[P_GPIO].wready),
    .s_bresp_o  (per_axil[P_GPIO].bresp),
    .s_bvalid_o (per_axil[P_GPIO].bvalid),
    .s_bready_i (per_axil[P_GPIO].bready),
    .s_araddr_i (per_axil[P_GPIO].araddr[gpio_addr_width-1:0]),
    .s_arvalid_i(per_axil[P_GPIO].arvalid),
    .s_arready_o(per_axil[P_GPIO].arready),
    .s_rdata_o  (per_axil[P_GPIO].rdata),
    .s_rresp_o  (per_axil[P_GPIO].rresp),
    .s_rvalid_o (per_axil[P_GPIO].rvalid),
    .s_rready_i (per_axil[P_GPIO].rready),
    .gpio_irq_o(irq_gpiox_s),
    .gpio_o(gpio_o),
    .gpio_oe_o(gpio_oe_o),
    .gpio_i(gpio_i),
    .cs_o(asGpioCs_s)
  );

  // ── QSPI0: AXI4 data port (S0) + AXI4-Lite configuration port ────
  as_qspi_top #(
    .QSPI_ADDR_WIDTH(QSPI_AW),
    .QSPI_DATA_WIDTH(reg_width),
    .FIFO_DEPTH(16),
    .BPI_TYPE("AXIL")
  ) qspi_ctrl (
    .clk_i      (clk_div_s),
    .rst_i      (rst_core_s),
    .wbdAddr_i('0), .wbdDat_i('0), .wbdDat_o(), .wbdWe_i(1'b0),
    .wbdSel_i('0), .wbdStb_i(1'b0), .wbdAck_o(), .wbdCyc_i(1'b0),
    .s_awaddr_i (per_axil[P_QSPI].awaddr[QSPI_AW-1:0]),
    .s_awvalid_i(per_axil[P_QSPI].awvalid),
    .s_awready_o(per_axil[P_QSPI].awready),
    .s_wdata_i  (per_axil[P_QSPI].wdata),
    .s_wstrb_i  (per_axil[P_QSPI].wstrb),
    .s_wvalid_i (per_axil[P_QSPI].wvalid),
    .s_wready_o (per_axil[P_QSPI].wready),
    .s_bresp_o  (per_axil[P_QSPI].bresp),
    .s_bvalid_o (per_axil[P_QSPI].bvalid),
    .s_bready_i (per_axil[P_QSPI].bready),
    .s_araddr_i (per_axil[P_QSPI].araddr[QSPI_AW-1:0]),
    .s_arvalid_i(per_axil[P_QSPI].arvalid),
    .s_arready_o(per_axil[P_QSPI].arready),
    .s_rdata_o  (per_axil[P_QSPI].rdata),
    .s_rresp_o  (per_axil[P_QSPI].rresp),
    .s_rvalid_o (per_axil[P_QSPI].rvalid),
    .s_rready_i (per_axil[P_QSPI].rready),
    .axi4_if    (slv_axi[0]),
    .sck_o      (sck_o),
    .cs_o       (flash_cs_o),
    .data_io    (flash_data_io),
    .qspi_irq_o (qspi_irq_s)
  );

  // ── UART0 (base 0x0000_0001_0000_0600, 512 B) ────────────────────
  as_uart_top #(
    .UART_ADDR_WIDTH(UART0_AW),
    .UART_DATA_WIDTH(reg_width),
    .FIFO_DEPTH(16),
    .BPI_TYPE("AXIL")
  ) uart0 (
    .clk_i      (clk_div_s),
    .rst_i      (rst_core_s),
    .wbdAddr_i('0), .wbdDat_i('0), .wbdDat_o(), .wbdWe_i(1'b0),
    .wbdSel_i('0), .wbdStb_i(1'b0), .wbdAck_o(), .wbdCyc_i(1'b0),
    .s_awaddr_i (per_axil[P_UART].awaddr[UART0_AW-1:0]),
    .s_awvalid_i(per_axil[P_UART].awvalid),
    .s_awready_o(per_axil[P_UART].awready),
    .s_wdata_i  (per_axil[P_UART].wdata),
    .s_wstrb_i  (per_axil[P_UART].wstrb),
    .s_wvalid_i (per_axil[P_UART].wvalid),
    .s_wready_o (per_axil[P_UART].wready),
    .s_bresp_o  (per_axil[P_UART].bresp),
    .s_bvalid_o (per_axil[P_UART].bvalid),
    .s_bready_i (per_axil[P_UART].bready),
    .s_araddr_i (per_axil[P_UART].araddr[UART0_AW-1:0]),
    .s_arvalid_i(per_axil[P_UART].arvalid),
    .s_arready_o(per_axil[P_UART].arready),
    .s_rdata_o  (per_axil[P_UART].rdata),
    .s_rresp_o  (per_axil[P_UART].rresp),
    .s_rvalid_o (per_axil[P_UART].rvalid),
    .s_rready_i (per_axil[P_UART].rready),
    .tx_o       (uart0_tx_o),
    .rx_i       (uart0_rx_i),
    .uart_irq_o (irq_uart_s)
  );

  // ── ICU0 (base 0x0000_0001_0000_0800, 512 B) ─────────────────────
  // Priority resolution, per-source masking and a cause register (IRQID);
  // see ip_icu/README_IMPL.txt and ip_icu/README_REQ.txt.
  cc_icu_top #(.ICU_ADDR_WIDTH(ICU0_AW), .ICU_DATA_WIDTH(reg_width),
               .BPI_TYPE("AXIL")) icu0 (
    .rst_i      (rst_core_s),
    .clk_i      (clk_div_s),
    .wbdAddr_i('0), .wbdDat_i('0), .wbdDat_o(), .wbdWe_i(1'b0),
    .wbdSel_i('0), .wbdStb_i(1'b0), .wbdAck_o(), .wbdCyc_i(1'b0),
    .s_awaddr_i (per_axil[P_ICU].awaddr[ICU0_AW-1:0]),
    .s_awvalid_i(per_axil[P_ICU].awvalid),
    .s_awready_o(per_axil[P_ICU].awready),
    .s_wdata_i  (per_axil[P_ICU].wdata),
    .s_wstrb_i  (per_axil[P_ICU].wstrb),
    .s_wvalid_i (per_axil[P_ICU].wvalid),
    .s_wready_o (per_axil[P_ICU].wready),
    .s_bresp_o  (per_axil[P_ICU].bresp),
    .s_bvalid_o (per_axil[P_ICU].bvalid),
    .s_bready_i (per_axil[P_ICU].bready),
    .s_araddr_i (per_axil[P_ICU].araddr[ICU0_AW-1:0]),
    .s_arvalid_i(per_axil[P_ICU].arvalid),
    .s_arready_o(per_axil[P_ICU].arready),
    .s_rdata_o  (per_axil[P_ICU].rdata),
    .s_rresp_o  (per_axil[P_ICU].rresp),
    .s_rvalid_o (per_axil[P_ICU].rvalid),
    .s_rready_i (per_axil[P_ICU].rready),
    .irq_src_i  ({5'b0, qspi_irq_s, irq_uart_s, irq_gpiox_s}), // {reserved[7:3]=0, QSPI0, UART0, GPIO0}
    .icu_irq_o  (icu_irq_s)
  );

  // ── JTAG ─────────────────────────────────────────────────────────
  jtag as_jtag (
    .tck_i(tck_i), .trst_i(trst_i), .tms_i(tms_i), .tdi_i(tdi_i), .tdo_o(tdo_o), .tdo_oe_o(tdo_oe_o),
    .tap_rst_o(tap_rst_s),
    .dr_cap_o(dr_cap_s),
    .sc01_tdo_i(sc01_tdo_s), .sc01_tdi_o(sc01_tdi_s),
    .sc01_shift_o(sc01_shift_s), .sc01_clock_o(sc01_clock_s),
    .im_tdo_i(im_tdo_s),   .im_tdi_o(im_tdi_s),
    .im_shift_o(im_shift_s), .im_clock_o(im_clock_s),
    .im_upd_o(im_upd_s),   .im_mode_o(im_mode_s),
    .bs_tdo_i(bs_tdo_s),   .bs_tdi_o(bs_tdi_s),
    .bs_shift_o(bs_shift_s), .bs_clock_o(bs_clock_s),
    .bs_upd_o(bs_upd_s),   .bs_mode_o(bs_mode_s),
    // Scan clock mux and boundary-scan INTEST exist only in RV_NoPipeline.
    .sc01_mode_o(),        .bs_intest_o()
  );

endmodule : as_top_mem
