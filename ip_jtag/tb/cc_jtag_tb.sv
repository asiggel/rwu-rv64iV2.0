// cc_jtag_tb.sv
`timescale 1ns/1ps
/*
cc_jtag_tb - self-checking block test of jtag.sv (TAP controller, IR,
IR decode, IDCODE, BYPASS, TDO path). Replaces the old tb_jtag.sv.

The testbench drives TMS/TDI after the falling TCK edge and samples TDO at
the rising edge, as a JTAG probe does. A reference model of the TAP state
machine (IEEE 1149.1, figure "TAP controller state diagram") follows every
TCK cycle; after each falling edge the DUT state, tdo_oe_o and tap_rst_o are
compared with it.

  T1  TRST# = 0: Test-Logic-Reset, tap_rst_o, TDO disabled; IDCODE selected
  T2  random TMS walk (fixed seed): every one of the 32 state transitions
      (16 states x TMS 0/1), incl. Pause-DR/IR and Exit2-DR/IR, is taken
      and checked against the model; five TMS = 1 reach Test-Logic-Reset
      from every state
  T3  IR capture value 0xF1 (bits [1:0] = 01), IR shifted LSB first
  T4  IDCODE 0x1A064001 after Test-Logic-Reset and after IR = 0x04
  T5  BYPASS (0xFF) and undecoded opcodes: 1-bit register, captures 0
  T6  scans interrupted in Pause-IR / Pause-DR continue correctly
  T7  decode per instruction: static mode outputs, clock/shift/update of
      the selected chain only, TDI routing, TDO multiplexer, dr_cap_o
  T8  TRST# asserted in the middle of a DR scan: immediate reset, IR back
      to IDCODE

Run: cmake -S . -B build && cmake --build build --target simulate
     (xsim; -DSIMULATOR=verilator for Verilator)
*/

import as_pack::*;

module cc_jtag_tb ();

  // TAP states in the order of statetype_t in tap_fsm.sv: the model is
  // compared with DUT.tapc.state_s as an integer.
  localparam int RST_C  = 0,  RTI_C  = 1,
                 SDR_C  = 2,  CDR_C  = 3,  SHDR_C = 4,  E1DR_C = 5,
                 PDR_C  = 6,  E2DR_C = 7,  UDR_C  = 8,
                 SIR_C  = 9,  CIR_C  = 10, SHIR_C = 11, E1IR_C = 12,
                 PIR_C  = 13, E2IR_C = 14, UIR_C  = 15;
  localparam int TCK_2_C = 10;
  localparam logic [31:0] IDCODE_C = 32'h1A06_4001;
  // BYPASS, RUNBIST, USERCODE, CLAMP, HIGHZ (not implemented) and two
  // undecoded opcodes
  localparam logic [7:0] BYPASS_OPS_C [7] = '{8'hFF, 8'h03, 8'h05, 8'h06,
                                              8'h07, 8'h42, 8'hFE};

  logic tck_s, trst_s, tms_s, tdi_s;
  logic tdo_s, tap_rst_s, dr_cap_s, tdo_oe_s;
  logic sc01_tdo_s, sc01_tdi_s, sc01_shift_s, sc01_clock_s, sc01_mode_s;
  logic im_tdo_s, im_tdi_s, im_shift_s, im_clock_s, im_upd_s, im_mode_s;
  logic bs_tdo_s, bs_tdi_s, bs_shift_s, bs_clock_s, bs_upd_s, bs_mode_s;
  logic bs_intest_s;

  int   exp_state_s;
  int   pass_cnt_s, fail_cnt_s;
  bit   arc_seen_s [16][2];
  logic [63:0] out_s;
  logic [7:0]  irv_s;

  jtag DUT (.tck_i(tck_s), .trst_i(trst_s), .tms_i(tms_s), .tdi_i(tdi_s),
            .tdo_o(tdo_s), .tap_rst_o(tap_rst_s), .dr_cap_o(dr_cap_s),
            .sc01_tdo_i(sc01_tdo_s), .sc01_tdi_o(sc01_tdi_s),
            .sc01_shift_o(sc01_shift_s), .sc01_clock_o(sc01_clock_s),
            .im_tdo_i(im_tdo_s), .im_tdi_o(im_tdi_s), .im_shift_o(im_shift_s),
            .im_clock_o(im_clock_s), .im_upd_o(im_upd_s), .im_mode_o(im_mode_s),
            .bs_tdo_i(bs_tdo_s), .bs_tdi_o(bs_tdi_s), .bs_shift_o(bs_shift_s),
            .bs_clock_o(bs_clock_s), .bs_upd_o(bs_upd_s), .bs_mode_o(bs_mode_s),
            .tdo_oe_o(tdo_oe_s), .sc01_mode_o(sc01_mode_s),
            .bs_intest_o(bs_intest_s));

  always
  begin
    tck_s = 1'b0; #TCK_2_C;
    tck_s = 1'b1; #TCK_2_C;
  end

  function automatic int tap_next(input int st, input logic tms);
    case (st)
      RST_C:  return tms ? RST_C  : RTI_C;
      RTI_C:  return tms ? SDR_C  : RTI_C;
      SDR_C:  return tms ? SIR_C  : CDR_C;
      CDR_C:  return tms ? E1DR_C : SHDR_C;
      SHDR_C: return tms ? E1DR_C : SHDR_C;
      E1DR_C: return tms ? UDR_C  : PDR_C;
      PDR_C:  return tms ? E2DR_C : PDR_C;
      E2DR_C: return tms ? UDR_C  : SHDR_C;
      UDR_C:  return tms ? SDR_C  : RTI_C;
      SIR_C:  return tms ? RST_C  : CIR_C;
      CIR_C:  return tms ? E1IR_C : SHIR_C;
      SHIR_C: return tms ? E1IR_C : SHIR_C;
      E1IR_C: return tms ? UIR_C  : PIR_C;
      PIR_C:  return tms ? E2IR_C : PIR_C;
      E2IR_C: return tms ? UIR_C  : SHIR_C;
      default: return tms ? SDR_C : RTI_C;   // UIR_C
    endcase
  endfunction

  task automatic chk(input string lbl, input logic got, input logic exp);
    if (got === exp)
      pass_cnt_s++;
    else
    begin
      fail_cnt_s++;
      $display("FAIL [%0t] %s: got %b, expected %b", $time, lbl, got, exp);
    end
  endtask

  task automatic chk64(input string lbl, input logic [63:0] got, input logic [63:0] exp);
    if (got === exp)
    begin
      pass_cnt_s++;
      $display("PASS [%0t] %s", $time, lbl);
    end
    else
    begin
      fail_cnt_s++;
      $display("FAIL [%0t] %s: got 0x%0h, expected 0x%0h", $time, lbl, got, exp);
    end
  endtask

  // One TCK cycle: TMS/TDI are already applied after the last falling edge;
  // TDO is sampled at the rising edge, the state is checked after the next
  // falling edge (state, TDO enable and tap_rst_o are registered there).
  task automatic step(input logic tms, input logic tdi, output logic tdo);
    tms_s = tms;
    tdi_s = tdi;
    @(posedge tck_s);
    tdo = tdo_s;
    arc_seen_s[exp_state_s][tms] = 1'b1;
    exp_state_s = tap_next(exp_state_s, tms);
    @(negedge tck_s);
    #1;
    if (int'(DUT.tapc.state_s) !== exp_state_s)
    begin
      fail_cnt_s++;
      $display("FAIL [%0t] TAP state %0d, model %0d", $time,
               int'(DUT.tapc.state_s), exp_state_s);
      exp_state_s = int'(DUT.tapc.state_s);
    end
    else
      pass_cnt_s++;
    chk("tdo_oe_o only in Shift-IR/DR", tdo_oe_s,
        (exp_state_s == SHIR_C) || (exp_state_s == SHDR_C));
    chk("tap_rst_o only in Test-Logic-Reset", tap_rst_s, exp_state_s == RST_C);
  endtask

  task automatic tms_seq(input logic tms);
    logic dummy;
    step(tms, 1'b0, dummy);
  endtask

  task automatic goto_rti();
    repeat (5) tms_seq(1'b1);
    tms_seq(1'b0);
  endtask

  // Shift n bits (LSB first) from the Shift state; the last bit leaves with
  // TMS = 1 to Exit1. out[i] is the TDO bit seen while in[i] is shifted in.
  task automatic shift_bits(input int n, input logic [63:0] in, output logic [63:0] out);
    logic b;
    out = '0;
    for (int i = 0; i < n; i++)
    begin
      step(i == n - 1, in[i], b);
      out[i] = b;
    end
  endtask

  // Run-Test/Idle -> IR scan of 8 bits -> Run-Test/Idle; returns the
  // captured IR value.
  task automatic load_ir(input logic [7:0] ir, output logic [7:0] cap);
    logic [63:0] o;
    tms_seq(1'b1); tms_seq(1'b1); tms_seq(1'b0); tms_seq(1'b0);
    shift_bits(8, {56'b0, ir}, o);
    tms_seq(1'b1); tms_seq(1'b0);
    cap = o[7:0];
  endtask

  // Run-Test/Idle -> DR scan of n bits -> Run-Test/Idle.
  task automatic scan_dr(input int n, input logic [63:0] in, output logic [63:0] out);
    tms_seq(1'b1); tms_seq(1'b0); tms_seq(1'b0);
    shift_bits(n, in, out);
    tms_seq(1'b1); tms_seq(1'b0);
  endtask

  // DR scan with a break after k bits: Exit1 -> Pause (3 cycles) -> Exit2 ->
  // Shift, then the remaining bits.
  task automatic scan_dr_pause(input int n, input int k, input logic [63:0] in,
                               output logic [63:0] out);
    logic [63:0] o1, o2;
    tms_seq(1'b1); tms_seq(1'b0); tms_seq(1'b0);
    shift_bits(k, in, o1);
    tms_seq(1'b0); tms_seq(1'b0); tms_seq(1'b0);
    tms_seq(1'b1); tms_seq(1'b0);
    shift_bits(n - k, in >> k, o2);
    tms_seq(1'b1); tms_seq(1'b0);
    out = o1 | (o2 << k);
  endtask

  // Decode of one instruction, chain flags: bs (EXTEST/INTEST/SAMPLE),
  // im (I_MEM), sc (SCANTEST).
  task automatic check_decode(input string name, input logic [7:0] ir,
                              input logic bs, input logic im, input logic sc);
    logic [7:0] cap;
    logic d;
    load_ir(ir, cap);
    chk({name, ": bs_mode_o (EXTEST)"},   bs_mode_s,   ir == 8'h00);
    chk({name, ": bs_intest_o (INTEST)"}, bs_intest_s, ir == 8'h01);
    chk({name, ": im_mode_o (I_MEM)"},    im_mode_s,   im);
    chk({name, ": sc01_mode_o (SCANTEST)"}, sc01_mode_s, sc);
    tms_seq(1'b1);                        // Select-DR-Scan
    tms_seq(1'b0);                        // Capture-DR
    chk({name, ": dr_cap_o in Capture-DR"}, dr_cap_s, 1'b1);
    tdi_s = 1'b1;
    {bs_tdo_s, im_tdo_s, sc01_tdo_s} = {bs, im, sc};
    step(1'b0, 1'b1, d);                  // Shift-DR
    chk({name, ": dr_cap_o 0 in Shift-DR"}, dr_cap_s, 1'b0);
    chk({name, ": bs_clock_o"},   bs_clock_s,   bs);
    chk({name, ": im_clock_o"},   im_clock_s,   im);
    chk({name, ": sc01_clock_o"}, sc01_clock_s, sc);
    chk({name, ": sc01_shift_o"}, sc01_shift_s, sc);
    chk({name, ": bs_tdi_o routes TDI"},   bs_tdi_s,   bs);
    chk({name, ": im_tdi_o routes TDI"},   im_tdi_s,   im);
    chk({name, ": sc01_tdi_o routes TDI"}, sc01_tdi_s, sc);
    if (bs || im || sc)
    begin
      // TDO follows the selected chain, not the others
      chk({name, ": TDO = selected chain (1)"}, tdo_s, 1'b1);
      {bs_tdo_s, im_tdo_s, sc01_tdo_s} = ~{bs, im, sc};
      step(1'b0, 1'b1, d);
      chk({name, ": TDO = selected chain (0)"}, tdo_s, 1'b0);
    end
    tms_seq(1'b1);                        // Exit1-DR
    tms_s = 1'b1;
    @(posedge tck_s);                     // -> Update-DR
    arc_seen_s[exp_state_s][1] = 1'b1;
    exp_state_s = tap_next(exp_state_s, 1'b1);
    #1;
    chk({name, ": bs_upd_o in Update-DR"}, bs_upd_s, bs);
    chk({name, ": im_upd_o in Update-DR"}, im_upd_s, im);
    @(negedge tck_s);
    #1;
    tms_seq(1'b0);                        // Run-Test/Idle
    {bs_tdo_s, im_tdo_s, sc01_tdo_s} = 3'b000;
  endtask

  initial
  begin
    pass_cnt_s = 0; fail_cnt_s = 0;
    tms_s = 1'b1; tdi_s = 1'b0; trst_s = 1'b0;
    {bs_tdo_s, im_tdo_s, sc01_tdo_s} = 3'b000;
    exp_state_s = RST_C;

    // ---------------------------------------------------------------- T1
    $display("--- T1 TRST#");
    #(3*TCK_2_C);
    chk("T1 TRST# = 0: Test-Logic-Reset", int'(DUT.tapc.state_s) == RST_C, 1'b1);
    chk("T1 TRST# = 0: tap_rst_o = 1",    tap_rst_s, 1'b1);
    chk("T1 TRST# = 0: TDO disabled",     tdo_oe_s,  1'b0);
    @(negedge tck_s);
    trst_s = 1'b1;
    tms_seq(1'b1);
    tms_seq(1'b0);
    scan_dr(32, 64'hFFFF_FFFF, out_s);
    chk64("T1 IDCODE selected after TRST#", out_s[31:0], IDCODE_C);

    // ---------------------------------------------------------------- T2
    $display("--- T2 state transitions");
    for (int i = 0; i < 3000; i++)
    begin
      logic d;
      step(1'($urandom_range(0, 1)), 1'($urandom_range(0, 1)), d);
    end
    begin
      int miss;
      miss = 0;
      for (int s = 0; s < 16; s++)
        for (int t = 0; t < 2; t++)
          if (!arc_seen_s[s][t])
          begin
            miss++;
            $display("     transition not taken: state %0d, TMS %0d", s, t);
          end
      chk64("T2 all 32 transitions taken", 64'(miss), 64'd0);
    end
    for (int s = 0; s < 16; s++)
    begin
      // reach state s from Test-Logic-Reset along the model, then 5 x TMS=1
      int guard;
      repeat (5) tms_seq(1'b1);
      guard = 0;
      while (exp_state_s != s && guard < 40)
      begin
        logic d;
        step(1'($urandom_range(0, 1)), 1'b0, d);
        guard++;
      end
      repeat (5) tms_seq(1'b1);
      chk($sformatf("T2 5 x TMS=1 from state %0d -> Test-Logic-Reset", s),
          exp_state_s == RST_C && int'(DUT.tapc.state_s) == RST_C, 1'b1);
    end

    // ---------------------------------------------------------------- T3
    $display("--- T3 IR capture");
    goto_rti();
    load_ir(8'hFF, irv_s);
    chk64("T3 IR capture value 0xF1 (bits 1:0 = 01)", 64'(irv_s), 64'hF1);

    // ---------------------------------------------------------------- T4
    $display("--- T4 IDCODE");
    goto_rti();
    scan_dr(32, 64'h0, out_s);
    chk64("T4 Test-Logic-Reset selects IDCODE", out_s[31:0], IDCODE_C);
    load_ir(8'h04, irv_s);
    scan_dr(40, 64'h00_5A5A_5A5A, out_s);
    chk64("T4 IR 0x04: IDCODE, then TDI", out_s[39:0], {8'h5A, IDCODE_C});

    // ---------------------------------------------------------------- T5
    $display("--- T5 BYPASS");
    foreach (BYPASS_OPS_C[k])
    begin
      logic [7:0] op;
      op = BYPASS_OPS_C[k];
      load_ir(op, irv_s);
      scan_dr(16, 64'h0000_B38F, out_s);
      chk64($sformatf("T5 IR 0x%02h: 1-bit bypass, captures 0", op),
            out_s[15:0], 64'h0000_671E);
    end

    // ---------------------------------------------------------------- T6
    $display("--- T6 Pause-IR / Pause-DR");
    goto_rti();
    // IR scan 0xFF in two parts with Pause-IR, then BYPASS must be active
    tms_seq(1'b1); tms_seq(1'b1); tms_seq(1'b0); tms_seq(1'b0);
    shift_bits(3, 64'h7, out_s);
    tms_seq(1'b0); tms_seq(1'b0); tms_seq(1'b1); tms_seq(1'b0);
    begin
      logic [63:0] o2;
      shift_bits(5, 64'h1F, o2);
      out_s = out_s | (o2 << 3);
    end
    tms_seq(1'b1); tms_seq(1'b0);
    chk64("T6 IR capture through Pause-IR", out_s[7:0], 64'hF1);
    scan_dr(16, 64'h0000_B38F, out_s);
    chk64("T6 IR loaded through Pause-IR (BYPASS)", out_s[15:0], 64'h0000_671E);
    load_ir(8'h04, irv_s);
    scan_dr_pause(32, 13, 64'h0, out_s);
    chk64("T6 IDCODE read through Pause-DR", out_s[31:0], IDCODE_C);

    // ---------------------------------------------------------------- T7
    $display("--- T7 instruction decode");
    goto_rti();
    check_decode("EXTEST",   8'h00, 1'b1, 1'b0, 1'b0);
    check_decode("INTEST",   8'h01, 1'b1, 1'b0, 1'b0);
    check_decode("SAMPLE",   8'h02, 1'b1, 1'b0, 1'b0);
    check_decode("IDCODE",   8'h04, 1'b0, 1'b0, 1'b0);
    check_decode("I_MEM",    8'h80, 1'b0, 1'b1, 1'b0);
    check_decode("SCANTEST", 8'h81, 1'b0, 1'b0, 1'b1);
    check_decode("BYPASS",   8'hFF, 1'b0, 1'b0, 1'b0);

    // ---------------------------------------------------------------- T8
    $display("--- T8 TRST# during a scan");
    load_ir(8'hFF, irv_s);
    tms_seq(1'b1); tms_seq(1'b0); tms_seq(1'b0);   // Shift-DR
    #(TCK_2_C/2);
    trst_s = 1'b0;
    #1;
    chk("T8 TRST# = 0: Test-Logic-Reset at once", int'(DUT.tapc.state_s) == RST_C, 1'b1);
    chk("T8 TRST# = 0: tap_rst_o = 1",            tap_rst_s, 1'b1);
    chk("T8 TRST# = 0: TDO disabled",             tdo_oe_s,  1'b0);
    @(negedge tck_s);
    trst_s = 1'b1;
    exp_state_s = RST_C;
    tms_seq(1'b0);
    scan_dr(32, 64'h0, out_s);
    chk64("T8 IR back to IDCODE after TRST#", out_s[31:0], IDCODE_C);

    $display("==================================================");
    $display("cc_jtag_tb: %0d PASS, %0d FAIL", pass_cnt_s, fail_cnt_s);
    if (fail_cnt_s == 0) $display("RESULT: ALL TESTS PASSED");
    else                 $display("RESULT: TESTS FAILED");
    $display("==================================================");
    $finish;
  end

  initial
  begin
    #5000000;
    $display("FAIL: watchdog timeout");
    $finish;
  end

endmodule : cc_jtag_tb
