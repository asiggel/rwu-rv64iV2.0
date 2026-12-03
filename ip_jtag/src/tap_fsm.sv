
// tap_fsm.sv
`timescale 1ns/1ps

import as_pack::*;

module tap_fsm ( input  logic tck_i,          // Base clock
                 input  logic trst_i,         // Asynchronous reset
                 input  logic tms_i,          // Mode select
                 output logic ir_shift_o,     // For Mux: either shift tdi/tdo or capture data; Monitor only
                 output logic ir_clock_o,     // Clock the IR shift register (Latch?); Monitor only
                 output logic ir_upd_o,       // Clock (activate) the IR hold register; Monitor only
                 output logic dr_cap_o,       // capture data
                 output logic dr_shift_o,     // For Mux: either shift tdi/tdo or capture data
                 output logic dr_clock_o,     // Clock the DR shift register (Latch?)
                 output logic dr_upd_o,       // Clock (activate) the DR hold register
                 output logic jtag_rst_o,     // SW-reset of the FSM
                 output logic irdr_select_o,  // Selects between DR or IR TDO output
                 output logic tdo_ena_o       // Drives TDO either to 'Z' or to enable
                );
  typedef enum logic [3:0] {reset_st, run_test_idle_st,
                      select_dr_scan_st, capture_dr_st, shift_dr_st, exit1_dr_st, pause_dr_st, exit2_dr_st, update_dr_st,
                      select_ir_scan_st, capture_ir_st, shift_ir_st, exit1_ir_st, pause_ir_st, exit2_ir_st, update_ir_st} statetype_t;
  statetype_t state_s, nextstate_s;

  logic	trst_s;
  logic	ir_shift_s;    // For Mux: either shift tdi/tdo or capture data
  logic	ir_clock_s;    // Clock the IR shift register (Latch?)
  logic	ir_upd_s;      // Clock (activate) the IR hold register
  /* verilator lint_off UNUSEDSIGNAL */ // ir_cap_o output is commented out; signal kept for future reconnection
  logic	ir_cap_s;      // Load parallel data to IR
  /* verilator lint_on UNUSEDSIGNAL */

  logic	dr_shift_s;    // For Mux: either shift tdi/tdo or capture data
  logic	dr_clock_s;    // Clock the DR shift register (Latch?)
  logic	dr_upd_s;      // Clock (activate) the DR hold register
  logic	dr_cap_s;      // Load parallel data to DR

  logic	jtag_rst_s;    // Reset state; also software reset
  logic	irdr_select_s; // Select either IR or DR for TDO
  logic	tdo_ena_s;     // Select TDO or 'Z'

  // active-low TRST# per IEEE 1149.1
  assign trst_s = ~trst_i;

  // FSM block 2: delay
  always_ff @(posedge tck_i, posedge trst_s)
  begin
    if(trst_s == 1)
      state_s <= reset_st;
    else
      state_s <= nextstate_s;
  end

  // FSM block 1: nextstate, input CLC
  always_comb 
  begin
    nextstate_s = state_s;
    case(state_s)
      reset_st :          if (tms_i == 0)
                            nextstate_s = run_test_idle_st;
      run_test_idle_st :  if (tms_i == 1)
                            nextstate_s = select_dr_scan_st;
      select_dr_scan_st : if (tms_i == 1)
                            nextstate_s = select_ir_scan_st;
                          else // 0
                            nextstate_s = capture_dr_st;
      capture_dr_st :     if (tms_i == 0)
                            nextstate_s = shift_dr_st;
                          else // 1
                            nextstate_s = exit1_dr_st;
      shift_dr_st :       if (tms_i == 1)
                            nextstate_s = exit1_dr_st;
      exit1_dr_st :       if (tms_i == 0)
                            nextstate_s = pause_dr_st;
                          else // 1
                            nextstate_s = update_dr_st;
      pause_dr_st :       if (tms_i == 1)
                            nextstate_s = exit2_dr_st;
      exit2_dr_st :       if (tms_i == 0)
                            nextstate_s = shift_dr_st;
                          else // 1
                            nextstate_s = update_dr_st;
      update_dr_st :      if (tms_i == 0)
                            nextstate_s = run_test_idle_st;
                          else // 1
                            nextstate_s = select_dr_scan_st;
      select_ir_scan_st : if (tms_i == 1)
                            nextstate_s = reset_st;
                           else // 0
                            nextstate_s = capture_ir_st;
      capture_ir_st :      if (tms_i == 0)
                             nextstate_s = shift_ir_st;
                           else // 1
                             nextstate_s = exit1_ir_st;
      shift_ir_st :        if (tms_i == 1)
                             nextstate_s = exit1_ir_st;
      exit1_ir_st :        if (tms_i == 0)
                             nextstate_s = pause_ir_st;
                           else // 1
                             nextstate_s = update_ir_st;
      pause_ir_st :        if (tms_i == 1)
                             nextstate_s = exit2_ir_st;
      exit2_ir_st :        if (tms_i == 0)
                             nextstate_s = shift_ir_st;
                           else // 1
                             nextstate_s = update_ir_st;
      update_ir_st :       if (tms_i == 0)
                             nextstate_s = run_test_idle_st;
                           else // 1
                             nextstate_s = select_dr_scan_st;
      default :            nextstate_s = reset_st;
    endcase
  end // always_comb

  //----------------------------------------------------------------
  // FSM block 3: output CLC
  //----------------------------------------------------------------
  // IR
  assign ir_cap_s      = (state_s == capture_ir_st) ? 1 : 0;
  //assign ir_cap_o      = ir_cap_s;
  
  assign ir_shift_s    = (state_s == shift_ir_st) ? 1 : 0;
  always_ff @(negedge tck_i, posedge trst_s)
  begin
    if (trst_s)
      ir_shift_o <= 0;
    else
      ir_shift_o <= ir_shift_s;
  end
  
  // The update flip-flops (ir_cell, dr_cell) are clocked on the falling TCK
  // edge and use this strobe as a synchronous enable, so it is taken directly
  // from the state: the update happens on the falling edge in Update-IR /
  // Update-DR, as IEEE 1149.1 requires (JTAG-OI-06). A registered strobe
  // would delay it by one falling edge into the next state.
  assign ir_upd_s      = (state_s == update_ir_st) ? 1 : 0;
  assign ir_upd_o      = ir_upd_s;
  
  assign ir_clock_s    = ((state_s == shift_ir_st) | (state_s == capture_ir_st)) ? 1 : 0;
  always_ff @(negedge tck_i, posedge trst_s)
  begin
    if (trst_s)
      ir_clock_o <= 0;
    else
      ir_clock_o <= ir_clock_s;
  end

  // DR
  assign dr_cap_s      = (state_s == capture_dr_st) ? 1 : 0;
  assign dr_cap_o      = dr_cap_s;
  
  assign dr_shift_s    = (state_s == shift_dr_st) ? 1 : 0;
  always_ff @(negedge tck_i, posedge trst_s)
  begin
    if (trst_s)
      dr_shift_o <= 0;
    else
      dr_shift_o <= dr_shift_s;
  end
  
  // see ir_upd_o (JTAG-OI-06)
  assign dr_upd_s      = (state_s == update_dr_st) ? 1 : 0;
  assign dr_upd_o      = dr_upd_s;
  
  assign dr_clock_s    = ((state_s == shift_dr_st) | (state_s == capture_dr_st)) ? 1 : 0;
  always_ff @(negedge tck_i, posedge trst_s)
  begin
    if (trst_s)
      dr_clock_o <= 0;
    else
      dr_clock_o <= dr_clock_s;
  end

  // TRST
  // Registered like the other outputs: jtag_rst_o is an asynchronous reset
  // (IR, IDCODE, BYPASS). Decoded combinationally from state_s it glitched
  // when several state bits changed on one TCK edge (gate-level simulation:
  // 0.63 ns pulse in Run-Test/Idle -> Select-DR-Scan) and reset the IR.
  assign jtag_rst_s    = (state_s == reset_st) ? 1 : 0;
  always_ff @(negedge tck_i, posedge trst_s)
  begin
    if (trst_s)
      jtag_rst_o <= 1;
    else
      jtag_rst_o <= jtag_rst_s;
  end

  // TDO path select
  assign irdr_select_s = ((state_s == select_ir_scan_st) | (state_s == select_dr_scan_st) |
                          (state_s == capture_dr_st)     | (state_s == shift_dr_st)       |
                          (state_s == exit1_dr_st)       | (state_s == pause_dr_st)       | 
                          (state_s == exit2_dr_st)       | (state_s == update_dr_st)) ? 0 : 1;
  always_ff @(negedge tck_i, posedge trst_s)
  begin
    if (trst_s)
      irdr_select_o <= 0;
    else
      irdr_select_o <= irdr_select_s;
  end
  //assign irdr_select_o = irdr_select_s;

  // TDO enable, registered on the falling TCK edge together with the TDO
  // data (IEEE 1149.1): active from the falling edge in Shift-IR/Shift-DR,
  // inactive from the falling edge in Exit1. jtag.sv uses it directly -- a
  // second register there enabled the pad one cycle late and lost the first
  // bit of every scan at the pin.
  assign tdo_ena_s     = ((state_s == shift_ir_st) | (state_s == shift_dr_st)) ? 1 : 0;
  always_ff @(negedge tck_i, posedge trst_s)
  begin
    if (trst_s)
      tdo_ena_o <= 0;
    else
      tdo_ena_o <= tdo_ena_s;
  end
  //assign tdo_ena_o     = tdo_ena_s;

endmodule : tap_fsm


