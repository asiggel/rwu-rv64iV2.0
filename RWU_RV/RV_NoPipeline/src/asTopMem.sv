
// asTopMem.sv
`timescale 1ns/1ps

import as_pack::*;

//--------------------------------------------
// 2Do:
// - Insert a BS chain (cc_bscan, all pins except JTAG).                      (Done)
// - Insert WB bus for instruction and for data.                                (Done)
// - Design WB master BPI and WB slave BPI. Implement WB.                       (Done)
// - Design a GPIO peripheral.                                                  (Done)
// - implement IRQs
//--------------------------------------------


module as_top_mem (input logic                       clk_i,
                  input  logic                       rst_i,
                  // JTAG
                  input  logic                       tck_i,      // Test Clock
                  input  logic                       trst_i,     // TAPC reset
                  input  logic                       tms_i,      // Test Mode Select
                  input  logic                       tdi_i,      // Test Data In
                  output logic                       tdo_o,      // Test Data Out
                  output logic                       tdo_oe_o,   // TDO output enable (tri-state in the pad)
                  // GPIO: tri-state in the pad ring (cc_chip_top) or in the testbench
                  output logic [nr_gpios-1:0]        gpio_o,
                  output logic [nr_gpios-1:0]        gpio_oe_o,
                  input  logic [nr_gpios-1:0]        gpio_i,
                  output logic                       cs_o,
                  // UART0
                  output logic                       uart0_tx_o,
                  input  logic                       uart0_rx_i,
                  // Test outputs (no boundary-scan cells): core clock and
                  // core reset, to see the synchronous reset release at the tester
                  output logic                       clk_core_o,
                  output logic                       rst_core_o
                 );

  // data bus
  //logic [reg_width-1:0]   dBusDataRdDmemxxx_s; // data out from dmem
  logic [reg_width-1:0]   dBusDataRdDmem_s; // data out from dmem
  logic [reg_width-1:0]   dBusDataRdGpio_s; // data out from GPIO
  logic [reg_width-1:0]   dBusDataRdQspi_s; // data out from QSPI
  logic [reg_width-1:0]   dBusDataRdCgu_s;  // data out from CGU
  logic [reg_width-1:0]   dBusDataRdUart_s; // data out from UART0
  logic [reg_width-1:0]   dBusDataRdIcu_s;  // data out from ICU0
  logic [reg_width-1:0]   dBusDataRd_s; // data out of MUX
  logic [reg_width-1:0]   dBusDataWr_s; // data in to dmem
  logic [daddr_width-1:0] dBusAddr_s;   // address for dmem
  //logic			  dMemRd_s;     // read enable for dmem
  //logic			  dMemWr_s;     // write enable for dmem
  // D-Mem MBPI - CPU
  logic [reg_width-1:0]   dBusDataRd3_s;
  logic [reg_width-1:0]	  dBusDataWr3_s;
  logic [daddr_width-1:0] dBusAddr3_s;
  logic                   dMemWr3_s;
  logic                   dBusReq3_s;  // load/store bus cycle from the CPU
  
  // instruction bus
  logic [instr_width-1:0] iBusDataRd_s; // data out from imem = Instruction
  logic [instr_width-1:0] iBusDataWr_s; // data in to imem            -- not connected
  logic [iaddr_width-1:0] iBusAddr_s;   // address for imem
  logic			  iMemWr_s;     // write enable for imem      -- not connected
  logic [instr_width-1:0] ir_s;
  
  logic [iaddr_width-1:0] iBusAddr3_s;
  logic [instr_width-1:0] iBusDataRd3_s;
  

  // JTAG
  logic tap_rst_s;
  logic	sc01_tdo_s, sc01_tdi_s, sc01_clock_s, sc01_mode_s;
  // Shift enable of the inserted scan chain: used by Genus
  // (define_shift_enable on as_jtag/sc01_shift_o), not by the RTL.
  /* verilator lint_off UNUSEDSIGNAL */
  logic	sc01_shift_s;
  /* verilator lint_on UNUSEDSIGNAL */
  logic tck_scan_s;
  logic im_tdo_s, im_tdi_s, im_shift_s, im_clock_s, im_upd_s, im_upd_del_s, im_mode_s;
  logic bs_tdo_s, bs_tdi_s, bs_shift_s, bs_clock_s, bs_upd_s, bs_mode_s, bs_intest_s;
  // core side of the boundary-scan register (cc_bscan)
  logic [nr_gpios-1:0] gpio_o_s, gpio_oe_s, gpio_i_s;
  logic uart0_tx_s, uart0_rx_s;
  // JTAG: I-Mem scan chain
  logic [im_scan_length-1:0] im_datai_s, im_datao_s;
  // JTAG: I-Mem Address MUX
  logic [im_addr_width-1:0] iBusAddr2_s;   // address for imem
  logic [im_addr_width-1:0] im_addr_s;   // address for imem from chain
  logic			  mux_sel_s;
  logic [6:0]		  opcode_s;
  logic [2:0]		  func3_s;

  logic wbdwe_s;
  logic wbdstb1_s;
  logic wbdstbGpio_s;
  logic wbdstbCgu_s;
  logic wbdstbUart_s;
  logic wbdstbIcu_s;
  logic wbdcyc_s;
  logic [wbdSel-1:0]          sel_s;
  logic asGpioCs_s;
  logic wdbAckGpio_s;
  logic wdbAckQspi_s;
  logic wdbAckCgu_s;
  logic wdbAckUart_s;
  logic wdbAckIcu_s;
  logic irq_uart_s;
  logic icu_irq_s;

  logic	wbdstDMem_s;
  logic	wdbAckDmem_s;
  //logic	wdbAckDmemxxx_s;
  //logic [dmem_addr_width-1:0] adr_bpi_2_dmem_s;
  //logic [reg_width-1:0]       dat_dmem_2_bpi_s;
  //logic [reg_width-1:0]       dat_bpi_2_dmem_s;
  //logic	wr_bpi_2_dmem_s;

  logic	wdbAckAll_s;

  logic [chipsel-1:0] csx_s; // one bit per peripheral

  logic clk_core_s, clk_qspi_s, clk_bus1_s, clk_bus2_s;

  // arbiter
  logic	gnt0_s, wbdcycarb_s;

  // IRQs
  //logic	[nr_gpios-1:0]            irq_gpio_s;
  logic				  irq_gpiox_s;
  //logic				  stall_ir_s;

  logic				  clk_div_s;

  logic rst_clk_s;    // CGU dividers: rst_i released synchronously to clk_i
  logic rst_sync_s;   // rst_i released synchronously to clk_div_s
  logic rst_core_s;   // all flip-flops on clk_div_s

  //--------------------------------------------
  // Reset
  //--------------------------------------------
  // One synchronizer per clock domain, so that the release reaches every
  // flip-flop within one period of its own clock (STA: recovery/removal).
  // The CGU dividers start first; their clock clk_core then releases the
  // core two clk_core edges later. A single clk_i synchronizer for the core
  // left the reset tree (~4000 flip-flops) one clk_i period: -0.6 ns.
  // DFT: in SCANTEST the tester stops clk_i and the core clock is the gated
  // TCK, so the synchronizer would keep an unknown value; sc01_mode_s
  // (static TAP register, IR = SCANTEST) holds the core reset inactive
  // instead, and Genus sees a controlled asynchronous reset.
  assign rst_core_s = rst_sync_s & ~sc01_mode_s;

  // TEST OUTPUT: clock and reset tapped to pads for observation only; no
  // logic in the clock or reset path.
  assign clk_core_o = clk_div_s;
  assign rst_core_o = rst_core_s;

  cc_rst_sync rst_sync_clk  (.clk_i(clk_i),     .rst_i(rst_i), .rst_o(rst_clk_s));
  cc_rst_sync rst_sync_core (.clk_i(clk_div_s), .rst_i(rst_i), .rst_o(rst_sync_s));

  // Cache interfaces (disabled – CPU ties all outputs to 0 until asMemTop is wired)
  as_icache_if icpu_if_s (.clk_i(clk_div_s), .rst_i(rst_core_s));
  as_dcache_if dcpu_if_s (.clk_i(clk_div_s), .rst_i(rst_core_s));

  //--------------------------------------------
  // Memory Map Data Bus:
  // - see package
  //--------------------------------------------

  //--------------------------------------------
  // Address Decoder
  //--------------------------------------------
  as_decode addressDecode (dBusAddr_s, csx_s);
  
  //--------------------------------------------
  // Data Mux: Peripherals to Master
  //--------------------------------------------
  assign dBusDataRdQspi_s = {reg_width{1'b0}}; // QSPI not yet wired in RV_NoPipeline
  always_comb
  begin
    case (csx_s) // one-hot
      6'b000001:  dBusDataRd_s = dBusDataRdDmem_s;
      6'b000010:  dBusDataRd_s = dBusDataRdGpio_s;
      6'b000100:  dBusDataRd_s = dBusDataRdQspi_s;
      6'b001000:  dBusDataRd_s = dBusDataRdCgu_s;
      6'b010000:  dBusDataRd_s = dBusDataRdUart_s;
      6'b100000:  dBusDataRd_s = dBusDataRdIcu_s;
      default:    dBusDataRd_s = {reg_width{1'b0}};
    endcase
  end
  
  //--------------------------------------------
  // GPIO Peripheral
  //--------------------------------------------
  assign wbdstbGpio_s = wbdstb1_s & wbdcycarb_s & csx_s[1];

  as_gpio_top #(gpio_addr_width,reg_width) 
                            asGpio(.rst_i(rst_core_s),
                                   .clk_i(clk_div_s),
                                   .wbdAddr_i(dBusAddr_s[gpio_addr_width-1:0]),
                                   .wbdDat_i(dBusDataWr_s),
                                   .wbdDat_o(dBusDataRdGpio_s), 
                                   .wbdWe_i(wbdwe_s),
                                   .wbdSel_i(sel_s),
                                   .wbdStb_i(wbdstbGpio_s),
                                   .wbdAck_o(wdbAckGpio_s),
                                   .wbdCyc_i(wbdcycarb_s),
                                   // AXI4-Lite BPI side unused (BPI_TYPE = "WB")
                                   .s_awaddr_i('0), .s_awvalid_i(1'b0), .s_awready_o(),
                                   .s_wdata_i('0), .s_wstrb_i('0), .s_wvalid_i(1'b0), .s_wready_o(),
                                   .s_bresp_o(), .s_bvalid_o(), .s_bready_i(1'b0),
                                   .s_araddr_i('0), .s_arvalid_i(1'b0), .s_arready_o(),
                                   .s_rdata_o(), .s_rresp_o(), .s_rvalid_o(), .s_rready_i(1'b0),
				   .gpio_irq_o(irq_gpiox_s),
                                   .gpio_o(gpio_o_s),
                                   .gpio_oe_o(gpio_oe_s),
                                   .gpio_i(gpio_i_s),
                                   .cs_o(asGpioCs_s)
                                  );

  //--------------------------------------------
  // CGU
  //--------------------------------------------
  assign wbdstbCgu_s = wbdstb1_s & wbdcycarb_s & csx_s[3];

  as_cgu_top #(cgu_addr_width) 
         cgu (.clk_i(clk_i),
              .clk_wb_i(clk_div_s),
              .rst_i(rst_clk_s),
              .rst_wb_i(rst_core_s),
              .wbdAddr_i(dBusAddr_s[cgu_addr_width-1:0]),
              .wbdDat_i(dBusDataWr_s),
              .wbdDat_o(dBusDataRdCgu_s),
              .wbdWe_i(wbdwe_s),
              .wbdSel_i(sel_s),
              .wbdStb_i(wbdstbCgu_s),
              .wbdAck_o(wdbAckCgu_s),
              .wbdCyc_i(wbdcycarb_s),
              // AXI4-Lite BPI side unused (BPI_TYPE = "WB")
              .s_awaddr_i('0), .s_awvalid_i(1'b0), .s_awready_o(),
              .s_wdata_i('0), .s_wstrb_i('0), .s_wvalid_i(1'b0), .s_wready_o(),
              .s_bresp_o(), .s_bvalid_o(), .s_bready_i(1'b0),
              .s_araddr_i('0), .s_arvalid_i(1'b0), .s_arready_o(),
              .s_rdata_o(), .s_rresp_o(), .s_rvalid_o(), .s_rready_i(1'b0),
	      .clk_bus1_o(clk_bus1_s),
              .clk_bus2_o(clk_bus2_s),
              .clk_qspi_o(clk_qspi_s),
              .clk_core_o(clk_core_s)
             );
  
  // Scan test (JTAG SCANTEST): the core runs on TCK, one pulse per Capture-DR
  // and per Shift-DR, so shift and capture are fully controlled from the
  // tester through the TAP. Library cells, so that the clock path is not
  // built from arbitrary gates (cc_clk_gate / cc_clk_mux2, XFAB_CLKCELLS).
  cc_clk_gate scan_ckgate (.clk_i(tck_i), .en_i(sc01_clock_s), .te_i(1'b0),
                           .gclk_o(tck_scan_s));

  cc_clk_mux2 core_ckmux (.clk0_i(clk_core_s), .clk1_i(tck_scan_s),
                          .sel_i(sc01_mode_s), .clk_o(clk_div_s));

  //--------------------------------------------
  // UART0  (base 0x0000_0001_0000_0600, 512 B)
  //--------------------------------------------
  localparam int UART0_AW = 8;
  assign wbdstbUart_s = wbdstb1_s & wbdcycarb_s & csx_s[4];

  as_uart_top #(
    .UART_ADDR_WIDTH(UART0_AW),
    .UART_DATA_WIDTH(reg_width),
    .FIFO_DEPTH(16)
  ) uart0 (
    .clk_i      (clk_div_s),
    .rst_i      (rst_core_s),
    .wbdAddr_i  (dBusAddr_s[UART0_AW-1:0]),
    .wbdDat_i   (dBusDataWr_s),
    .wbdDat_o   (dBusDataRdUart_s),
    .wbdWe_i    (wbdwe_s),
    .wbdSel_i   (sel_s),
    .wbdStb_i   (wbdstbUart_s),
    .wbdAck_o   (wdbAckUart_s),
    .wbdCyc_i   (wbdcycarb_s),
    // AXI4-Lite BPI side unused (BPI_TYPE = "WB")
    .s_awaddr_i('0), .s_awvalid_i(1'b0), .s_awready_o(),
    .s_wdata_i('0), .s_wstrb_i('0), .s_wvalid_i(1'b0), .s_wready_o(),
    .s_bresp_o(), .s_bvalid_o(), .s_bready_i(1'b0),
    .s_araddr_i('0), .s_arvalid_i(1'b0), .s_arready_o(),
    .s_rdata_o(), .s_rresp_o(), .s_rvalid_o(), .s_rready_i(1'b0),
    .tx_o       (uart0_tx_s),
    .rx_i       (uart0_rx_s),
    .uart_irq_o (irq_uart_s)
  );

  //--------------------------------------------
  // ICU0  (base 0x0000_0001_0000_0800, 512 B, cs[5])
  // Aggregates GPIO0 + UART0 (+2 tied-off spares, +3 further reserved) into
  // the single external interrupt bit the CPU consumes. QSPI0 does not
  // exist in this variant, so source 2 is permanently tied to 0.
  //--------------------------------------------
  localparam int ICU0_AW = 8;
  assign wbdstbIcu_s = wbdstb1_s & wbdcycarb_s & csx_s[5];

  cc_icu_top #(.ICU_ADDR_WIDTH(ICU0_AW), .ICU_DATA_WIDTH(reg_width))
  icu0 (
    .rst_i      (rst_core_s),
    .clk_i      (clk_div_s),
    .wbdAddr_i  (dBusAddr_s[ICU0_AW-1:0]),
    .wbdDat_i   (dBusDataWr_s),
    .wbdDat_o   (dBusDataRdIcu_s),
    .wbdWe_i    (wbdwe_s),
    .wbdSel_i   (sel_s),
    .wbdStb_i   (wbdstbIcu_s),
    .wbdAck_o   (wdbAckIcu_s),
    .wbdCyc_i   (wbdcycarb_s),
    // AXI4-Lite BPI side unused (BPI_TYPE = "WB")
    .s_awaddr_i('0), .s_awvalid_i(1'b0), .s_awready_o(),
    .s_wdata_i('0), .s_wstrb_i('0), .s_wvalid_i(1'b0), .s_wready_o(),
    .s_bresp_o(), .s_bvalid_o(), .s_bready_i(1'b0),
    .s_araddr_i('0), .s_arvalid_i(1'b0), .s_arready_o(),
    .s_rdata_o(), .s_rresp_o(), .s_rvalid_o(), .s_rready_i(1'b0),
    .irq_src_i  ({5'b0, 1'b0, irq_uart_s, irq_gpiox_s}), // {reserved[7:3]=0, QSPI0(n/a)=0, UART0, GPIO0} = icu_num_sources(8) bits
    .icu_irq_o  (icu_irq_s)
  );

  //--------------------------------------------
  // CPU
  //--------------------------------------------
  assign wdbAckQspi_s = 1'b0;

  assign wdbAckAll_s = (wdbAckDmem_s || wdbAckGpio_s || wdbAckQspi_s ||
                        wdbAckCgu_s  || wdbAckUart_s || wdbAckIcu_s) && gnt0_s;
  
  as_cpux cpu (.clk_i(clk_div_s), // clk_core, or gated TCK in scan test
              .rst_i(rst_core_s),
              .ir_o(ir_s),
               // instruction bus (legacy flat BPI)
              .iBusAddr_o(iBusAddr3_s),
              .iBusDataRd_i(iBusDataRd3_s),
               // data bus (legacy flat BPI)
              .dBusAddr_o(dBusAddr3_s),
              .dBusDataWr_o(dBusDataWr3_s),
              .dBusDataRd_i(dBusDataRd3_s),
              .dBusWe_o(dMemWr3_s),
              .dBusReq_o(dBusReq3_s),
               // cache interfaces (disabled until asMemTop is wired)
              .icpu_if(icpu_if_s),
              .dcpu_if(dcpu_if_s),
               // IRQ
              .irq_ext_i(icu_irq_s),
              .irq_m_soft_i(1'b0),  // no CLINT in this variant yet
              .irq_m_timer_i(1'b0)
             );

  //--------------------------------------------
  // Arbiter
  //--------------------------------------------
  assign wbdcycarb_s = wbdcyc_s;
  assign gnt0_s      = wbdcyc_s;

  //--------------------------------------------
  // Instruction memory
  //--------------------------------------------
  // M-BPI
  as_master_bpi #(64, 32) mInstrBpi(
                                   .rst_i(rst_core_s),
                                   .clk_i(clk_i),
                                   .addr_i(iBusAddr3_s),          // Address: between BPI and CPU
                                   .dat_from_core_i('b0),         // not connected
                                   .dat_to_core_o(iBusDataRd3_s), // Data (Instruction): between BPI and CPU
                                   .wr_i(1'b0),                   // not connected
                                   .req_i(1'b1),                  // STB/CYC not connected
                                   .wb_m_addr_o(iBusAddr_s),      // Address: between BPI and I-Mem
                                   .wb_m_dat_i(iBusDataRd_s),     // Data (Instruction): between BPI and I-Mem
                                   .wb_m_dat_o(),                 // not connected
                                   .wb_m_we_o(),                  // not connected
                                   .wb_m_sel_o(),                 // not connected
                                   .wb_m_stb_o(),                 // not connected
                                   .wb_m_ack_i(1'b1),             // not connected
                                   .wb_m_cyc_o()                  // not connected
                                  );
  // 2Do: I-Mem needs a slave BPI.
  
  // delay of im_upd
  always_ff @(posedge tck_i, posedge tap_rst_s) 
  begin
    if(tap_rst_s == 1)
    begin
      im_upd_del_s <= 1'b0;
    end
    else
    begin
      im_upd_del_s <= im_upd_s; // nonblocking assignment
    end
  end
  
  assign im_addr_s    = im_datao_s[im_scan_length-1:instr_width+1]; // address part of scan chain
  assign iMemWr_s     = im_datao_s[0] & im_upd_del_s;               // wr_e is the lsb of the scan chain AND im_upd_del_s
  assign iBusDataWr_s = im_datao_s[instr_width:1];                  // data part of scan chain
  assign mux_sel_s    = im_datao_s[0] & im_upd_del_s;               // address mux select; activated when we is on
  assign iBusAddr2_s = (mux_sel_s == 0) ? iBusAddr_s[imem_addr_width-1:0] : im_addr_s; // address is either PC or scan chain
  as_imem imem (.tck_i(tck_i),                             // writing to I-Mem with TCK (tck_i, clk_core_s)
                .clk_i(clk_div_s),
                .im_mode_i(im_mode_s),                     // JTAG I_MEM instruction: macro clocked by TCK
                .addr_i(iBusAddr2_s[imem_addr_width-1:0]), // PC or scan-chain
                .data_i(iBusDataWr_s),                     // scan-chain
                .wr_i(iMemWr_s),                           // scan-chain
                .data_o(iBusDataRd_s)                      // Instruction
               );

  //--------------------------------------------
  // data memory
  //--------------------------------------------
  // M-BPI
  as_master_bpi #(64, 64) mDataBpi(
                                   .rst_i(rst_core_s),
                                   .clk_i(clk_i),
                                   .addr_i(dBusAddr3_s),            // X Address to D-Mem (Logic - BPI)
                                   .dat_from_core_i(dBusDataWr3_s), // X Data to D-Mem (Logic - BPI)
                                   .dat_to_core_o(dBusDataRd3_s),   // X Data from D-Mem (BPI - Logic)
                                   .wr_i(dMemWr3_s),// X Write enable (= not read)
                                   .req_i(dBusReq3_s),
                                   .wb_m_addr_o(dBusAddr_s),     // X Address to D-Mem (BPI - Mem)
                                   .wb_m_dat_i(dBusDataRd_s),    // X Data from Mem (Mem - BPI)
                                   .wb_m_dat_o(dBusDataWr_s),    // X Data to D-Mem (BPI - Mem)
                                   .wb_m_we_o(wbdwe_s),
                                   .wb_m_sel_o(sel_s),
                                   .wb_m_stb_o(wbdstb1_s),
                                   .wb_m_ack_i(wdbAckAll_s),
                                   .wb_m_cyc_o(wbdcyc_s)
                                  );
  
  assign wbdstDMem_s = wbdstb1_s & wbdcycarb_s & csx_s[0];
  assign opcode_s    = ir_s[6:0];
  assign func3_s     = ir_s[14:12];

  as_dmem_top #(dmem_addr_width)
              DMem (.clk_i(clk_div_s),
                    .rst_i(rst_core_s),
                    .wbdAddr_i(dBusAddr_s[dmem_addr_width-1:0]),
                    .wbdDat_i(dBusDataWr_s),
                    .wbdDat_o(dBusDataRdDmem_s),
                    .wbdWe_i(wbdwe_s),
                    .wbdSel_i(sel_s),
                    .wbdStb_i(wbdstDMem_s),
                    .wbdAck_o(wdbAckDmem_s),
                    .wbdCyc_i(wbdcycarb_s),
                    .opcode_i(opcode_s), // iBusDataRd_s[6:0]
                    .func3_i(func3_s)    // iBusDataRd_s[14:12]
                   );
  
  //--------------------------------------------
  // JTAG
  //--------------------------------------------
  jtag as_jtag (.tck_i(tck_i),
                .trst_i(trst_i),
                .tms_i(tms_i),
                .tdi_i(tdi_i),
                .tdo_o(tdo_o),
                .tdo_oe_o(tdo_oe_o),
                .tap_rst_o(tap_rst_s),
                .dr_cap_o(),
                .sc01_tdo_i(sc01_tdo_s),
                .sc01_tdi_o(sc01_tdi_s),
                .sc01_shift_o(sc01_shift_s),
                .sc01_clock_o(sc01_clock_s),
                .im_tdo_i(im_tdo_s),
                .im_tdi_o(im_tdi_s),
                .im_shift_o(im_shift_s),
                .im_clock_o(im_clock_s),
                .im_upd_o(im_upd_s),
                .im_mode_o(im_mode_s),
                .bs_tdo_i(bs_tdo_s),
                .bs_tdi_o(bs_tdi_s),
                .bs_shift_o(bs_shift_s),
                .bs_clock_o(bs_clock_s),
                .bs_upd_o(bs_upd_s),
                .bs_mode_o(bs_mode_s),
                .sc01_mode_o(sc01_mode_s),
                .bs_intest_o(bs_intest_s)
               );

  // Boundary scan: every pin except the JTAG pins (bsdl/cc_chip_top.bsd).
  // Transparent outside EXTEST/INTEST.
  cc_bscan bscan (.tck_i(tck_i),
                  .trst_i(tap_rst_s),
                  .shift_i(bs_shift_s),
                  .clock_i(bs_clock_s),
                  .upd_i(bs_upd_s),
                  .extest_i(bs_mode_s),
                  .intest_i(bs_intest_s),
                  .tdi_i(bs_tdi_s),
                  .tdo_o(bs_tdo_s),
                  .pin_clk_i(clk_i),
                  .pin_rst_i(rst_i),
                  .pin_uart0_rx_i(uart0_rx_i),
                  .pin_gpio_i(gpio_i),
                  .pin_gpio_o(gpio_o),
                  .pin_gpio_oe_o(gpio_oe_o),
                  .pin_cs_o(cs_o),
                  .pin_uart0_tx_o(uart0_tx_o),
                  .core_uart0_rx_o(uart0_rx_s),
                  .core_gpio_i_o(gpio_i_s),
                  .core_gpio_o_i(gpio_o_s),
                  .core_gpio_oe_i(gpio_oe_s),
                  .core_cs_i(asGpioCs_s),
                  .core_uart0_tx_i(uart0_tx_s)
                 );

  // Scan chain hookup: a chain of length 0 in the RTL; connect_scan_chains
  // puts the inserted chain between as_jtag/sc01_tdi_o and as_jtag/sc01_tdo_i
  // (01b_rv64_syn.tcl). Also kept for synthesis: tied to 0 instead, Genus
  // removed the sc01_tdi_o mux (no load) and the sc01_tdo_i input of the TDO
  // mux (constant) before the chain was connected -- TDO stayed 0 in SCANTEST.
  assign sc01_tdo_s = sc01_tdi_s;

  //--------------------------------------------
  // Scan chain for I-Mem
  //--------------------------------------------
  assign im_datai_s  = {im_scan_length{1'b0}}; // paralell load; all zero
  
  dr_reg #(.dr_width(im_scan_length)) 
       imem_load (.tck_i(tck_i),
                  .trst_i(tap_rst_s),
                  .mode_i(im_mode_s),
                  .dr_shift_i(im_shift_s),
                  .dr_clock_i(im_clock_s),
                  .dr_upd_i(im_upd_s),
                  .data_i(im_datai_s),// parallel in to chain
                  .ser_i(im_tdi_s),
                  .data_o(im_datao_s),// to I-Mem, parallel access of scan chain
                  .ser_o(im_tdo_s)
		 );
  
 
endmodule : as_top_mem

