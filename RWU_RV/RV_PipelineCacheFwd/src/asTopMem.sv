
// asTopMem.sv – Pipeline-cache-with-forwarding version (RV_PipelineCacheFwd)
//
// Identical to RV_PipelineCache/src/asTopMem.sv except:
//   - cc_cpupipe replaced by cc_cpupipefwd (5-stage pipeline, EX/MEM+MEM/WB forwarding).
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
    // Clock for testbench (= clk_div_s = clk_core_s)
    output logic                    clk_div_o
);

  // ── Signal declarations ─────────────────────────────────────────
  localparam int QSPI_AW = 8;
  logic clk_core_s, clk_qspi_s;
  logic dr_cap_s;
  logic clk_div_s;
  logic rst_clk_s;    // CGU dividers: rst_i released synchronously to clk_i
  logic rst_core_s;   // all flip-flops on clk_div_s / clk_qspi_s

  // JTAG — signals driven by JTAG module but not yet consumed by iMem/boundary-scan chain
  /* verilator lint_off UNUSEDSIGNAL */
  logic tap_rst_s;
  logic sc01_tdo_s, sc01_tdi_s, sc01_shift_s, sc01_clock_s;
  logic im_tdo_s, im_tdi_s, im_shift_s, im_clock_s, im_upd_s, im_mode_s;
  logic bs_tdo_s, bs_tdi_s, bs_shift_s, bs_clock_s, bs_upd_s, bs_mode_s;
  /* verilator lint_on UNUSEDSIGNAL */

  // Peripheral bridge
  logic [chipsel-1:0]     csx_s;
  logic                   wbdwe_s;
  logic [wbdSel-1:0]      sel_s;
  logic [daddr_width-1:0] dBusAddr_periph_s;
  logic [reg_width-1:0]   dBusDataWr_periph_s;
  logic [reg_width-1:0]   dBusDataRdGpio_s;
  logic [reg_width-1:0]   dBusDataRdQspi_s;
  logic [reg_width-1:0]   dBusDataRdCgu_s;
  logic [reg_width-1:0]   dBusDataRdUart_s;
  logic [reg_width-1:0]   dBusDataRdIcu_s;
  logic [reg_width-1:0]   periph_rdata_s;
  logic                   wbdstbGpio_s, wbdstbQspi_s, wbdstbCgu_s, wbdstbUart_s, wbdstbIcu_s;
  logic                   irq_uart_s;
  // WB ACK signals intentionally unconnected: bridge uses fixed 1-cycle dc_rvalid
  logic                   is_periph_req_s;
  logic                   is_periph_r;
  logic                   is_periph_s;
  logic                   periph_rvalid_r;

  // GPIO IRQ, cs
  logic irq_gpiox_s;
  logic asGpioCs_s;

  // QSPI IRQ
  logic qspi_irq_s;

  // IRQ — single line aggregated by the ICU
  logic icu_irq_s;

  // ── Reset ───────────────────────────────────────────────────────
  // rst_i is released at any time; fed directly to the flip-flops, a release
  // close to a clock edge violates recovery on some of them while others
  // leave reset a cycle earlier (RV_NoPipeline post-route GLS, RST-01).
  // One synchronizer per clock domain: the CGU dividers start first, their
  // clock then releases the core two clk_div_s edges later.
  // No scan chain in this variant, so no test-mode masking of the reset.
  cc_rst_sync rst_sync_clk  (.clk_i(clk_i),     .rst_i(rst_i), .rst_o(rst_clk_s));
  cc_rst_sync rst_sync_core (.clk_i(clk_div_s), .rst_i(rst_i), .rst_o(rst_core_s));

  // ── Internal interfaces ─────────────────────────────────────────
  as_icache_if icpu_if_s   (.clk_i(clk_div_s), .rst_i(rst_core_s));
  as_dcache_if dcpu_if_s   (.clk_i(clk_div_s), .rst_i(rst_core_s));
  as_dcache_if dcpu_mem_if_s(.clk_i(clk_div_s), .rst_i(rst_core_s));
  as_axi4_if #(.ADDR_W(32)) qspi_if_s (.clk_i(clk_qspi_s), .rst_i(rst_core_s));

  // ── Clock mux (scan test) ───────────────────────────────────────
  assign clk_div_s  = dr_cap_s ? clk_i : clk_core_s;
  assign clk_div_o  = clk_div_s;
  assign clk_qspi_s = clk_div_s;

  assign cs_o = asGpioCs_s;

  // ── Address decode (peripheral routing) ─────────────────────────
  assign dBusAddr_periph_s   = dcpu_if_s.dc_addr;
  assign dBusDataWr_periph_s = dcpu_if_s.dc_wdata;
  assign wbdwe_s             = dcpu_if_s.dc_wr;
  assign sel_s               = '1;

  as_decode addressDecode (dBusAddr_periph_s, csx_s);

  // Peripheral read-data mux
  always_comb
    case (csx_s)
      6'b000010: periph_rdata_s = dBusDataRdGpio_s;
      6'b000100: periph_rdata_s = dBusDataRdQspi_s;
      6'b001000: periph_rdata_s = dBusDataRdCgu_s;
      6'b010000: periph_rdata_s = dBusDataRdUart_s;
      6'b100000: periph_rdata_s = dBusDataRdIcu_s;
      default:   periph_rdata_s = '0;
    endcase

  // ── Peripheral bridge ───────────────────────────────────────────
  assign is_periph_req_s = dcpu_if_s.dc_req && dcpu_if_s.dc_addr[32];

  always_ff @(posedge clk_div_s, posedge rst_core_s) begin
    if(rst_core_s) is_periph_r <= 1'b0;
    else if(dcpu_if_s.dc_req) is_periph_r <= dcpu_if_s.dc_addr[32];
  end

  assign is_periph_s = dcpu_if_s.dc_req ? dcpu_if_s.dc_addr[32] : is_periph_r;

  // dc_rvalid for peripheral = 1 cycle after dc_req pulse
  always_ff @(posedge clk_div_s, posedge rst_core_s) begin
    if(rst_core_s) periph_rvalid_r <= 1'b0;
    else       periph_rvalid_r <= is_periph_req_s;
  end

  assign wbdstbGpio_s = is_periph_req_s & csx_s[1];
  assign wbdstbQspi_s = is_periph_req_s & csx_s[2];
  assign wbdstbCgu_s  = is_periph_req_s & csx_s[3];
  assign wbdstbUart_s = is_periph_req_s & csx_s[4];
  assign wbdstbIcu_s  = is_periph_req_s & csx_s[5];

  // ── Route CPU → asMemTop (non-peripheral only) ───────────────────
  assign dcpu_mem_if_s.dc_addr  = dcpu_if_s.dc_addr;
  assign dcpu_mem_if_s.dc_req   = dcpu_if_s.dc_req & ~dcpu_if_s.dc_addr[32];
  assign dcpu_mem_if_s.dc_wr    = dcpu_if_s.dc_wr;
  assign dcpu_mem_if_s.dc_size  = dcpu_if_s.dc_size;
  assign dcpu_mem_if_s.dc_wdata = dcpu_if_s.dc_wdata;
  assign dcpu_mem_if_s.dc_wstrb = dcpu_if_s.dc_wstrb;
  assign dcpu_mem_if_s.dc_flush = dcpu_if_s.dc_flush;

  // ── dcpu_if_s cache-side: mux from asMemTop + peripheral bridge ──
  assign dcpu_if_s.dc_rvalid     = is_periph_s ? periph_rvalid_r    : dcpu_mem_if_s.dc_rvalid;
  assign dcpu_if_s.dc_rdata      = is_periph_s ? periph_rdata_s     : dcpu_mem_if_s.dc_rdata;
  assign dcpu_if_s.dc_stall      = is_periph_s ? 1'b0               : dcpu_mem_if_s.dc_stall;
  // Peripheral bus has no error signalling of its own (fixed 1-cycle
  // dc_rvalid, see the bridge above); the real D-Cache/AXI4 error from
  // asMemTop is forwarded here so the CPU can raise a Load Access Fault
  // (mcause=5) -- previously hardwired to 0, silently dropping any real
  // AXI4 SLVERR/DECERR on a D-Cache read.
  assign dcpu_if_s.dc_err        = is_periph_s ? 1'b0               : dcpu_mem_if_s.dc_err;
  assign dcpu_if_s.dc_flush_done = 1'b0;

  // ── CGU ─────────────────────────────────────────────────────────
  as_cgu_top #(cgu_addr_width) cgu (
    .clk_i(clk_i), .clk_wb_i(clk_div_s), .rst_i(rst_clk_s), .rst_wb_i(rst_core_s),
    .wbdAddr_i(dBusAddr_periph_s[cgu_addr_width-1:0]),
    .wbdDat_i(dBusDataWr_periph_s),
    .wbdDat_o(dBusDataRdCgu_s),
    .wbdWe_i(wbdwe_s),
    .wbdSel_i(sel_s),
    .wbdStb_i(wbdstbCgu_s),
    .wbdAck_o(),
    .wbdCyc_i(is_periph_req_s),
    .clk_bus1_o( /* unused */ ),
    .clk_bus2_o( /* unused */ ),
    .clk_qspi_o( /* unused */ ),
    .clk_core_o(clk_core_s)
  );

  // ── GPIO ─────────────────────────────────────────────────────────
  as_gpio_top #(gpio_addr_width, reg_width) asGpio (
    .rst_i(rst_core_s), .clk_i(clk_div_s),
    .wbdAddr_i(dBusAddr_periph_s[gpio_addr_width-1:0]),
    .wbdDat_i(dBusDataWr_periph_s),
    .wbdDat_o(dBusDataRdGpio_s),
    .wbdWe_i(wbdwe_s),
    .wbdSel_i(sel_s),
    .wbdStb_i(wbdstbGpio_s),
    .wbdAck_o(),
    .wbdCyc_i(is_periph_req_s),
    .gpio_irq_o(irq_gpiox_s),
    .gpio_o(gpio_o),
    .gpio_oe_o(gpio_oe_o),
    .gpio_i(gpio_i),
    .cs_o(asGpioCs_s)
  );

  // ── QSPI controller ──────────────────────────────────────────────
  as_qspi_top #(
    .QSPI_ADDR_WIDTH(QSPI_AW),
    .QSPI_DATA_WIDTH(reg_width),
    .FIFO_DEPTH(16)
  ) qspi_ctrl (
    .clk_i      (clk_qspi_s),
    .rst_i      (rst_core_s),
    .wbdAddr_i  (dBusAddr_periph_s[QSPI_AW-1:0]),
    .wbdDat_i   (dBusDataWr_periph_s),
    .wbdDat_o   (dBusDataRdQspi_s),
    .wbdWe_i    (wbdwe_s),
    .wbdSel_i   (sel_s),
    .wbdStb_i   (wbdstbQspi_s),
    .wbdAck_o   (),
    .wbdCyc_i   (is_periph_req_s),
    .axi4_if    (qspi_if_s),
    .sck_o      (sck_o),
    .cs_o       (flash_cs_o),
    .data_io    (flash_data_io),
    .qspi_irq_o (qspi_irq_s)
  );

  // ── UART0  (base 0x0000_0001_0000_0600, 512 B, cs[4]) ────────────
  localparam int UART0_AW = 8;

  as_uart_top #(
    .UART_ADDR_WIDTH(UART0_AW),
    .UART_DATA_WIDTH(reg_width),
    .FIFO_DEPTH(16)
  ) uart0 (
    .clk_i      (clk_div_s),
    .rst_i      (rst_core_s),
    .wbdAddr_i  (dBusAddr_periph_s[UART0_AW-1:0]),
    .wbdDat_i   (dBusDataWr_periph_s),
    .wbdDat_o   (dBusDataRdUart_s),
    .wbdWe_i    (wbdwe_s),
    .wbdSel_i   (sel_s),
    .wbdStb_i   (wbdstbUart_s),
    .wbdAck_o   (),
    .wbdCyc_i   (is_periph_req_s),
    .tx_o       (uart0_tx_o),
    .rx_i       (uart0_rx_i),
    .uart_irq_o (irq_uart_s)
  );

  // ── ICU0: Interrupt Control Unit (base 0x0000_0001_0000_0800, 512 B, cs[5]) ─
  localparam int ICU0_AW = 8;
  // Replaces the former "dummy ICU" OR-combine placeholder: real priority
  // resolution, per-source masking, and a cause-identification register
  // (IRQID) so firmware does not have to poll every peripheral's own MIS.
  // See ip_icu/README_IMPL.txt for the full register map and design
  // rationale, and ip_icu/README_REQ.txt for the requirements this
  // implements.
  cc_icu_top #(.ICU_ADDR_WIDTH(ICU0_AW), .ICU_DATA_WIDTH(reg_width))
  icu0 (
    .rst_i      (rst_core_s),
    .clk_i      (clk_div_s),
    .wbdAddr_i  (dBusAddr_periph_s[ICU0_AW-1:0]),
    .wbdDat_i   (dBusDataWr_periph_s),
    .wbdDat_o   (dBusDataRdIcu_s),
    .wbdWe_i    (wbdwe_s),
    .wbdSel_i   (sel_s),
    .wbdStb_i   (wbdstbIcu_s),
    .wbdAck_o   (),
    .wbdCyc_i   (is_periph_req_s),
    .irq_src_i  ({5'b0, qspi_irq_s, irq_uart_s, irq_gpiox_s}), // {reserved[7:3]=0, QSPI0, UART0, GPIO0} = icu_num_sources(8) bits
    .icu_irq_o  (icu_irq_s)
  );

  // ── JTAG ─────────────────────────────────────────────────────────
  assign bs_tdo_s = 1'b0;
  assign im_tdo_s = 1'b0;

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

  // ── CPU ──────────────────────────────────────────────────────────
  cc_cpupipefwd cpu (
    .clk_i(clk_div_s), .rst_i(rst_core_s), .tck_i(tck_i),
    .ir_o(),
    .dr_cap_i(dr_cap_s),
    .sc01_tdo_o(sc01_tdo_s), .sc01_tdi_i(sc01_tdi_s),
    .sc01_shift_i(sc01_shift_s), .sc01_clock_i(sc01_clock_s),
    .icpu_if(icpu_if_s),
    .dcpu_if(dcpu_if_s),
    .irq_ext_i({icu_irq_s, {(irq_total_num_ext_c-1){1'b0}}}),
    .irq_m_soft_i (1'b0),   // no CLINT in this variant yet
    .irq_m_timer_i(1'b0)
  );

  // ── Memory subsystem ─────────────────────────────────────────────
  asMemTop #(
    .SP_BASE  (32'h0000_0000),
    .SP_DEPTH (1024)
  ) memtop (
    .clk_i  (clk_div_s),
    .rst_i  (rst_core_s),
    .icpu_if(icpu_if_s),
    .dcpu_if(dcpu_mem_if_s),
    .qspi_if(qspi_if_s)
  );

endmodule : as_top_mem
