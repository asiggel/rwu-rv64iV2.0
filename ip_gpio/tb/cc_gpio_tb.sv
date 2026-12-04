// cc_gpio_tb.sv
`timescale 1ns/1ps
/*
cc_gpio_tb - self-checking block test of as_gpio_top (Wishbone BPI, kernel,
as_irq_peripheral) against the GPIO0 specification.

  T1  reset values: ID, DIR, DATA, IRQSM, IMSC; pins after reset
  T2  ID register is read-only
  T3  DIR/DATA: output drive, output enable, read-back, input pins read
      the pin, bus writes to input bits are ignored
  T4  edge interrupt: rising and falling edge -> IRQSS, RIS[0], MIS, irq_o;
      IRQSM masking; IRQSC clear; output pins raise no interrupt
  T5  set wins over clear (IRQSC in the cycle of a new edge)
  T6  output -> input switch: no interrupt if the pad keeps its level, an
      edge if the external level differs from the driven one
  T7  ISR/ICR on RIS[0] and RIS[1], reserved RIS bits stay 0, IMSC
  T8  cs_o: one pulse after a write to DATA only
  T9  address decode: offsets outside the register set read 0
  T10 input latency pin -> DATA (2-FF synchronizer)
The pad is modelled: gpio_i = gpio_o where gpio_oe_o = 1, else ext_s.

Run: cmake -S . -B build && cmake --build build --target simulate
*/

import as_pack::*;

module cc_gpio_tb ();

  localparam int CLK_2_C = 5;
  localparam logic [7:0] ID_C    = 8'h00, DIR_C  = 8'h08, DATA_C = 8'h10,
                         IRQSS_C = 8'h18, IRQSM_C = 8'h20, IRQSC_C = 8'h28,
                         ISR_C   = 8'h30, RIS_C  = 8'h38, IMSC_C = 8'h40,
                         MIS_C   = 8'h48, ICR_C  = 8'h50;
  // Spec GPIO_ID: MOD_NUMBER 0x0001, 0xC0 = 64-bit module, REV 0x01
  localparam logic [63:0] SPEC_ID_C = 64'h0001_0000_0000_C001;

  logic clk_s, rst_s;
  logic [7:0]  addr_s;
  logic [63:0] wdat_s, rdat_s;
  logic        we_s, stb_s, cyc_s, ack_s;
  logic [7:0]  sel_s;
  logic        irq_s, cs_s;
  logic [nr_gpios-1:0] gpio_o_s, gpio_oe_s, gpio_i_s, ext_s;

  int pass_cnt_s, fail_cnt_s;
  logic [63:0] v_s;

  as_gpio_top #(.gpioaddr_width(8), .gpiodata_width(64)) DUT (
    .rst_i(rst_s), .clk_i(clk_s),
    .wbdAddr_i(addr_s), .wbdDat_i(wdat_s), .wbdDat_o(rdat_s), .wbdWe_i(we_s),
    .wbdSel_i(sel_s), .wbdStb_i(stb_s), .wbdAck_o(ack_s), .wbdCyc_i(cyc_s),
    .s_awaddr_i('0), .s_awvalid_i(1'b0), .s_awready_o(),
    .s_wdata_i('0), .s_wstrb_i('0), .s_wvalid_i(1'b0), .s_wready_o(),
    .s_bresp_o(), .s_bvalid_o(), .s_bready_i(1'b0),
    .s_araddr_i('0), .s_arvalid_i(1'b0), .s_arready_o(),
    .s_rdata_o(), .s_rresp_o(), .s_rvalid_o(), .s_rready_i(1'b0),
    .gpio_irq_o(irq_s), .gpio_o(gpio_o_s), .gpio_oe_o(gpio_oe_s),
    .gpio_i(gpio_i_s), .cs_o(cs_s));

  assign gpio_i_s = (gpio_oe_s & gpio_o_s) | (~gpio_oe_s & ext_s);

  always
  begin
    clk_s = 1'b0; #CLK_2_C;
    clk_s = 1'b1; #CLK_2_C;
  end

  task automatic chk(input string lbl, input logic [63:0] got, input logic [63:0] exp);
    if (got === exp)
    begin
      pass_cnt_s++;
      $display("PASS %s", lbl);
    end
    else
    begin
      fail_cnt_s++;
      $display("FAIL %s: got 0x%0h, expected 0x%0h", lbl, got, exp);
    end
  endtask

  // Zero-wait Wishbone: the write takes effect at the next rising edge.
  task automatic wb_write(input logic [7:0] a, input logic [63:0] d);
    @(negedge clk_s);
    addr_s = a; wdat_s = d; we_s = 1'b1; stb_s = 1'b1; cyc_s = 1'b1;
    @(posedge clk_s);
    #1;
    we_s = 1'b0; stb_s = 1'b0; cyc_s = 1'b0;
  endtask

  task automatic wb_read(input logic [7:0] a, output logic [63:0] d);
    @(negedge clk_s);
    addr_s = a; we_s = 1'b0; stb_s = 1'b1; cyc_s = 1'b1;
    #1;
    d = rdat_s;
    @(posedge clk_s);
    #1;
    stb_s = 1'b0; cyc_s = 1'b0;
  endtask

  task automatic clocks(input int n);
    repeat (n) @(posedge clk_s);
    #1;
  endtask

  task automatic clear_all();
    wb_write(IRQSC_C, '1);
    wb_write(ICR_C, '1);
  endtask

  initial
  begin
    pass_cnt_s = 0; fail_cnt_s = 0;
    addr_s = '0; wdat_s = '0; we_s = 1'b0; stb_s = 1'b0; cyc_s = 1'b0;
    sel_s = '1; ext_s = '0;
    rst_s = 1'b1;
    #(4*CLK_2_C);

    // ---------------------------------------------------------------- T1
    $display("--- T1 reset values");
    chk("T1 pins during reset: gpio_oe_o = 0 (all inputs)", 64'(gpio_oe_s), 64'h00);
    @(negedge clk_s);
    rst_s = 1'b0;
    wb_read(ID_C, v_s);    chk("T1 GPIO_ID reset value (spec)", v_s, SPEC_ID_C);
    wb_read(DIR_C, v_s);   chk("T1 GPIO_DIR reset value 0xFF (inputs)", v_s, 64'hFF);
    wb_read(DATA_C, v_s);  chk("T1 GPIO_DATA reset value", v_s, 64'h0);
    wb_read(IRQSM_C, v_s); chk("T1 IRQSM reset value (spec: all 1)", v_s, '1);
    wb_read(IMSC_C, v_s);  chk("T1 IMSC reset value (spec: all 1)", v_s, '1);
    wb_read(RIS_C, v_s);   chk("T1 RIS reset value", v_s, 64'h0);

    // ---------------------------------------------------------------- T2
    $display("--- T2 ID read-only");
    wb_read(ID_C, v_s);
    begin
      logic [63:0] id0;
      id0 = v_s;
      wb_write(ID_C, 64'h1234_5678_9ABC_DEF0);
      wb_read(ID_C, v_s);
      chk("T2 write to GPIO_ID has no effect", v_s, id0);
    end

    // ---------------------------------------------------------------- T3
    $display("--- T3 DIR / DATA");
    wb_write(DIR_C, 64'h0000_0000_0000_00F0);           // 7:4 in, 3:0 out
    chk("T3 gpio_oe_o = ~DIR", 64'(gpio_oe_s), 64'h0F);
    wb_write(DATA_C, 64'hAAAA_5555_0000_00A5);
    chk("T3 gpio_o[3:0] = DATA[3:0]", 64'(gpio_o_s[3:0]), 64'h5);
    ext_s = 8'b1001_0101;
    clocks(4);
    clear_all();
    wb_read(DATA_C, v_s);
    chk("T3 DATA[7:4] = pins, [3:0] = written value", v_s[7:0], 64'h95);
    chk("T3 DATA[63:8] keep the written value", v_s[63:8], 56'hAAAA_5555_0000_00);
    wb_write(DATA_C, 64'h0000_0000_0000_006A);
    wb_read(DATA_C, v_s);
    chk("T3 bus write to input bits ignored", v_s[7:4], 64'h9);
    chk("T3 bus write to output bits", v_s[3:0], 64'hA);

    // ---------------------------------------------------------------- T4
    $display("--- T4 edge interrupt");
    clear_all();
    clocks(2);
    chk("T4 no interrupt pending", 64'(irq_s), 64'h0);
    ext_s[4] = 1'b0;                                  // falling edge on pin 4
    clocks(5);
    wb_read(IRQSS_C, v_s); chk("T4 falling edge pin 4 -> IRQSS[4]", v_s, 64'h10);
    wb_read(RIS_C, v_s);   chk("T4 RIS[0] = 1", v_s, 64'h1);
    wb_read(MIS_C, v_s);   chk("T4 MIS[0] = 1", v_s, 64'h1);
    chk("T4 gpio_irq_o = 1", 64'(irq_s), 64'h1);
    wb_write(IRQSC_C, 64'h10);
    chk("T4 IRQSC clears, gpio_irq_o = 0", 64'(irq_s), 64'h0);
    ext_s[5] = 1'b1;                                  // rising edge pin 5
    clocks(5);
    wb_read(IRQSS_C, v_s); chk("T4 rising edge pin 5 -> IRQSS[5]", v_s, 64'h20);
    wb_write(IRQSM_C, 64'hDF);
    chk("T4 IRQSM[5] = 0 masks gpio_irq_o", 64'(irq_s), 64'h0);
    wb_read(RIS_C, v_s);   chk("T4 masked source: RIS[0] = 0", v_s, 64'h0);
    wb_write(IRQSM_C, '1);
    chk("T4 IRQSM[5] = 1 again: gpio_irq_o = 1", 64'(irq_s), 64'h1);
    clear_all();
    wb_write(DATA_C, 64'h0F);                            // output pins toggle
    clocks(5);
    wb_read(IRQSS_C, v_s); chk("T4 output pins raise no interrupt", v_s, 64'h0);

    // ---------------------------------------------------------------- T5
    $display("--- T5 set wins over clear");
    clear_all();
    begin
      int lat;
      // latency pin -> IRQSS
      @(negedge clk_s);
      ext_s[6] = ~ext_s[6];
      lat = 0;
      while (DUT.gpioIrq.irqss_r[6] !== 1'b1 && lat < 10)
      begin
        @(posedge clk_s); #1; lat++;
      end
      $display("     pin 6 -> IRQSS[6]: %0d rising clock edges", lat);
      wb_write(IRQSC_C, 64'h40);
      // new edge on pin 6 timed so that IRQSS is set in the clear cycle
      @(negedge clk_s);
      ext_s[6] = ~ext_s[6];
      repeat (lat - 1) @(posedge clk_s);
      @(negedge clk_s);
      addr_s = IRQSC_C; wdat_s = 64'h40; we_s = 1'b1; stb_s = 1'b1; cyc_s = 1'b1;
      @(posedge clk_s); #1;
      we_s = 1'b0; stb_s = 1'b0; cyc_s = 1'b0;
      wb_read(IRQSS_C, v_s);
      chk("T5 edge in the IRQSC cycle is kept", v_s, 64'h40);
    end

    // ---------------------------------------------------------------- T6
    $display("--- T6 output -> input switch");
    // pins were inputs at 0, then outputs driving 1 while the external level
    // also goes to 1: the pad stays 1 across the switch -> no interrupt
    wb_write(DIR_C, 64'hFF);
    ext_s = 8'h00;
    clocks(4);
    clear_all();
    wb_write(DIR_C, 64'h00);
    wb_write(DATA_C, 64'hFF);
    ext_s = 8'hFF;
    clocks(4);
    wb_write(DIR_C, 64'hFF);
    clocks(5);
    wb_read(IRQSS_C, v_s);
    chk("T6 switch to input, pad level unchanged: no interrupt", v_s, 64'h0);
    // outputs drive 1, external level 0: the pad falls after the switch,
    // a real edge on an input -> reported (spec: clear IRQSS after switching)
    wb_write(DIR_C, 64'h00);
    ext_s = 8'h00;
    clocks(4);
    clear_all();
    wb_write(DIR_C, 64'hFF);
    clocks(5);
    wb_read(IRQSS_C, v_s);
    chk("T6 switch to input, pad level changes: edge reported", v_s, 64'hFF);
    clear_all();

    // ---------------------------------------------------------------- T7
    $display("--- T7 ISR / ICR / IMSC");
    clear_all();
    wb_write(ISR_C, '1);
    wb_read(RIS_C, v_s);  chk("T7 ISR all 1: only RIS[1:0] exist", v_s, 64'h3);
    wb_write(IMSC_C, 64'h2);
    wb_read(MIS_C, v_s);  chk("T7 MIS = RIS & IMSC", v_s, 64'h2);
    wb_write(ICR_C, 64'h2);
    chk("T7 ICR[1]: gpio_irq_o = 0", 64'(irq_s), 64'h0);
    wb_read(RIS_C, v_s);  chk("T7 RIS[0] forced by ISR still set", v_s, 64'h1);
    wb_write(ICR_C, 64'h1);
    wb_read(RIS_C, v_s);  chk("T7 ICR[0] clears ISR-forced bit 0", v_s, 64'h0);
    wb_write(IMSC_C, '1);
    wb_read(ISR_C, v_s);  chk("T7 ISR reads 0", v_s, 64'h0);
    wb_read(ICR_C, v_s);  chk("T7 ICR reads 0", v_s, 64'h0);
    wb_read(IRQSC_C, v_s); chk("T7 IRQSC reads 0", v_s, 64'h0);

    // ---------------------------------------------------------------- T8
    $display("--- T8 cs_o");
    begin
      int n;
      n = 0;
      fork
        repeat (6) begin @(posedge clk_s); #1; n += cs_s; end
        wb_write(DATA_C, 64'h0);
      join
      chk("T8 one cs_o pulse after a DATA write", 64'(n), 64'd1);
      n = 0;
      fork
        repeat (6) begin @(posedge clk_s); #1; n += cs_s; end
        wb_write(DIR_C, 64'hFF);
      join
      chk("T8 no cs_o after a DIR write", 64'(n), 64'd0);
    end

    // ---------------------------------------------------------------- T9
    $display("--- T9 address decode");
    wb_read(8'h58, v_s); chk("T9 offset 0x58 reads 0", v_s, 64'h0);
    wb_read(8'hF8, v_s); chk("T9 offset 0xF8 reads 0", v_s, 64'h0);

    // ---------------------------------------------------------------- T10
    $display("--- T10 input latency");
    begin
      int lat;
      @(negedge clk_s);
      ext_s[0] = ~ext_s[0];
      lat = 0;
      while (DUT.data_reg_s[0] !== ext_s[0] && lat < 10)
      begin
        @(posedge clk_s); #1; lat++;
      end
      $display("     pin 0 -> DATA[0]: %0d rising clock edges", lat);
      chk("T10 pin -> DATA through a 2-FF synchronizer (>= 2 edges)",
          64'(lat >= 2), 64'd1);
    end

    $display("==================================================");
    $display("cc_gpio_tb: %0d PASS, %0d FAIL", pass_cnt_s, fail_cnt_s);
    if (fail_cnt_s == 0) $display("RESULT: ALL TESTS PASSED");
    else                 $display("RESULT: TESTS FAILED");
    $display("==================================================");
    $finish;
  end

endmodule : cc_gpio_tb
