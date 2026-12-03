
// jtag.sv
`timescale 1ns/1ps

import as_pack::*;

module jtag ( input logic  tck_i,        // Test Clock
              input logic  trst_i,       // TAPC reset
              input logic  tms_i,        // Test Mode Select
              input logic  tdi_i,        // Test Data In
              output logic tdo_o,        // Test Data Out
              output logic tap_rst_o,    // Reset from TAPC
              output logic dr_cap_o,     // DR capture
              input logic  sc01_tdo_i,   // Scan Chain: serial end
              output logic sc01_tdi_o,   // Scan Chain: serial begin
              output logic sc01_shift_o, // Scan Chain: shift enable
              output logic sc01_clock_o, // Scan Chain: clock enable
              input logic  im_tdo_i,     // I-Mem: serial end
              output logic im_tdi_o,     // I-Mem: serial begin
              output logic im_shift_o,   // I-Mem: shift enable
              output logic im_clock_o,   // I-Mem: clock enable
              output logic im_upd_o,     // I-Mem: update slave
              output logic im_mode_o,    // I-Mem: function or serial
              input  logic bs_tdo_i,     // BS: serial end
              output logic bs_tdi_o,     // BS: serial begin
              output logic bs_shift_o,   // BS: shift enable
              output logic bs_clock_o,   // BS: clock enable
              output logic bs_upd_o,     // BS: update slave
              output logic bs_mode_o,    // BS: function or serial
              // last, so that positional instances (ip_jtag/tb) stay valid
              output logic tdo_oe_o,     // TDO output enable, active high; tri-state in the pad
              output logic sc01_mode_o,  // Scan Chain: SCANTEST loaded, core clock = TCK
              output logic bs_intest_o   // BS: INTEST loaded, input cells drive the core
              
              );

  logic	tapc_rst_s, jtag_rst_s;
  logic	ir_shift_s, ir_clock_s, ir_upd_s;
  logic	id_shift_s, id_clock_s, id_upd_s, id_mode_s;
  logic	dr_shift_s, dr_clock_s, dr_upd_s;
  logic	irdr_select_s;
  logic	tdo_ena_s;

  logic	[ir_width:0]   ser_ir_s;
  // IEEE 1149.1: Test-Logic-Reset selects IDCODE (JTAG-OI-02).
  localparam logic [ir_width-1:0] ir_rst_s  = 'h04;
  // Capture value; IEEE 1149.1 requires bits [1:0] = 01 next to TDO.
  localparam logic [ir_width-1:0] ir_data_s = 'hf1;
  logic [ir_width-1:0] ir_s; //IR
  logic		       tdo_ir_s;

  logic [nr_drs-1:0]   sel_tdo_s;

  logic		       by_shift_s, by_clock_s;

  logic		       tdo_by_s;

  logic		       tdo_id_s;
  logic [id_width-1:0] id_data_s;

  logic		       tdo_1st_s;
  logic		       tdo_2nd_s;
  logic		       tdo_3rd_s;


  //----------------------------------------
  // TAPC
  //----------------------------------------
  tap_fsm tapc (.tck_i(tck_i),                 // from IO
                .trst_i(trst_i),               // from IO
                .tms_i(tms_i),                 // from IO
                .ir_shift_o(ir_shift_s),       // to IR
                .ir_clock_o(ir_clock_s),       // to IR
                .ir_upd_o(ir_upd_s),           // to IR
                .dr_cap_o(dr_cap_o),
                .dr_shift_o(dr_shift_s),       // to IR Dec
                .dr_clock_o(dr_clock_s),       // to IR Dec
                .dr_upd_o(dr_upd_s),           // to IR Dec
                .jtag_rst_o(tapc_rst_s),       // to rst OR
                .irdr_select_o(irdr_select_s), // to mux2: IR or DRs TDO
                .tdo_ena_o(tdo_ena_s)          // to TDO TriState buffer
               );
  assign jtag_rst_s = tapc_rst_s | ~trst_i;
  assign tap_rst_o  = jtag_rst_s;

  //----------------------------------------
  // IR
  //----------------------------------------
  // TDI enters the MSB, bit 0 is next to TDO: the LSB is shifted first, as
  // IEEE 1149.1 and the BSDL opcodes assume (JTAG-OI-01).
  assign ser_ir_s[ir_width] = tdi_i;
  genvar i;
  generate
    for (i=0;i<ir_width;i++)
    begin
      ir_cell #(.IR_RST_VAL(ir_rst_s[i])) ircell (
                      .tck_i(tck_i),           // from IO
                      .trst_i(jtag_rst_s),     // from rst OR
                      .ir_shift_i(ir_shift_s), // from FSM
                      .ir_clock_i(ir_clock_s), // from FSM
                      .ir_upd_i(ir_upd_s),     // from FSM
                      .data_i(ir_data_s[i]),   // from constant
                      .ser_i(ser_ir_s[i+1]),   // from tdi_i and internal
                      .data_o(ir_s[i]),        // to ir_decode; IR
                      .ser_o(ser_ir_s[i])      // to 2nd tdo mux
                     );
    end
  endgenerate
  assign tdo_ir_s = ser_ir_s[0];               // to to 2nd tdo mux

  //----------------------------------------
  // IR Decode
  //----------------------------------------
  ir_decode irdecode (dr_shift_s,dr_clock_s,dr_upd_s,ir_s,sel_tdo_s,bs_mode_o,by_shift_s,by_clock_s,bs_shift_o,bs_clock_o,bs_upd_o,id_shift_s,id_clock_s,id_upd_s,id_mode_s,im_shift_o,im_clock_o,im_upd_o,im_mode_o,sc01_clock_o,sc01_shift_o,sc01_mode_o,bs_intest_o);
  /*ir_decode irdecode (.dr_shift_i(dr_shift_s),    // from FSM
                      .dr_clock_i(dr_clock_s),    // from FSM
                      .dr_upd_i(dr_upd_s),        // from FSM
                      .ir_i(ir_s),                // from IR
                      .sel_tdo_o(sel_tdo_s),      // to 1st tdo mux
                      .test_mode_o(bs_mode_o),    // to BS register; IO
                      .by_shift_o(by_shift_s),    // to bypass register
                      .by_clock_o(by_clock_s),    // to bypass register
                      .bs_shift_o(bs_shift_o),    // to BS register; IO
                      .bs_clock_o(bs_clock_o),    // to BS register; IO
                      .bs_upd_o(bs_upd_o),        // to BS register; IO
                      .id_shift_o(id_shift_s),    // to IDCODE register
                      .id_clock_o(id_clock_s),    // to IDCODE register
                      .id_upd_o(id_upd_s),        // to IDCODE register
                      .id_mode_o(id_mode_s),      // to IDCODE register
                      .im_shift_o(im_shift_o),    // to I-Mem; IO
                      .im_clock_o(im_clock_o),    // to I-Mem; IO
                      .im_upd_o(im_upd_o),        // to I-Mem; IO
                      .im_mode_o(im_mode_o),       // to I-Mem; IO
		      -sc01_clock_o(sc01_clock_o), // to Scan Chain 01; IO
                      .sc01_shift_o(sc01_shift_o)  // to Scan Chain 01; IO
                     );*/

  //----------------------------------------
  // IDCODE Data Register
  //----------------------------------------
  // Test chip without a JEDEC manufacturer code: version 1, part 0xA064
  // (Variant A, RV64), manufacturer 0 (not assigned by JEDEC), LSB 1.
  assign id_data_s  = 32'h1A06_4001;
  dr_reg #(.dr_width(32)) idcode (.tck_i(tck_i), // from IO
                  .trst_i(jtag_rst_s),           // from rst OR
                  .mode_i(id_mode_s),            // from IR-Decode
                  .dr_shift_i(id_shift_s),       // from IR-Decode
                  .dr_clock_i(id_clock_s),       // from IR-Decode
                  .dr_upd_i(id_upd_s),           // from IR-Decode
                  .data_i(id_data_s),            // from constant
                  .ser_i(tdi_i),                 // from IO
                  .data_o(),                     // open
                  .ser_o(tdo_id_s)               // to to 1st tdo mux
		 );

  //----------------------------------------
  // Bypass Register
  //----------------------------------------
  by_cell bypass (.tck_i(tck_i),            // from IO
                  .trst_i(jtag_rst_s),      // from rst OR
                  .by_shift_i(by_shift_s),  // from IR-Decode
                  .by_clock_i(by_clock_s),  // from IR-Decode
                  .ser_i(tdi_i),            // from IO
                  .ser_o(tdo_by_s)          // to to 1st tdo mux
		 );

  //----------------------------------------
  // Scan Chain 01
  //----------------------------------------
  //assign sc01_tdi_o = tdi_i;

  //----------------------------------------
  // I-Mem Chain
  //----------------------------------------
  //assign im_tdi_o = tdi_i;

  //----------------------------------------
  // BS Chain
  //----------------------------------------
  //assign bs_tdi_o = tdi_i;

  always_comb
  begin
    case(sel_tdo_s)
      0       : begin              // BYPASS
                  sc01_tdi_o = 0; 
                  im_tdi_o   = 0; 
                  bs_tdi_o   = 0;  
                end
      1       : begin              // IDCODE (TDI not used in IDCODE DR path)
                  sc01_tdi_o = 0;
                  im_tdi_o   = 0;
                  bs_tdi_o   = 0;
                end
      2       : begin              // BS-Chain
                  sc01_tdi_o = 0; 
                  im_tdi_o   = 0; 
                  bs_tdi_o   = tdi_i;  
                end
      3       : begin              // I-Mem Chain
                  sc01_tdi_o = 0; 
                  im_tdi_o   = tdi_i; 
                  bs_tdi_o   = 0;  
                end
      4       : begin              // Scan Chain 01
                  sc01_tdi_o = tdi_i; 
                  im_tdi_o   = 0; 
                  bs_tdi_o   = 0;  
                end
      default : begin              // BYPASS
                  sc01_tdi_o = 0; 
                  im_tdi_o   = 0; 
                  bs_tdi_o   = 0;  
                end
    endcase
  end

  //----------------------------------------
  // 1st TDO Mux
  //----------------------------------------
  always_comb
  begin
    case(sel_tdo_s)
      0       : tdo_1st_s = tdo_by_s;   // BYPASS
      1       : tdo_1st_s = tdo_id_s;   // IDCODE
      2       : tdo_1st_s = bs_tdo_i;   // BS-Chain
      3       : tdo_1st_s = im_tdo_i;   // I-Mem Chain
      4       : tdo_1st_s = sc01_tdo_i; // Scan Chain 01
      default : tdo_1st_s = tdo_by_s;   // BYPASS
    endcase
  end // always_comb

  //----------------------------------------
  // 2nd TDO Mux
  //----------------------------------------
  assign tdo_2nd_s = (irdr_select_s == 0) ? tdo_1st_s : tdo_ir_s;

  //----------------------------------------
  // TDO neg-edge FF
  //----------------------------------------
  always_ff @(negedge tck_i, posedge jtag_rst_s)
  begin
    if(jtag_rst_s == 1)
      tdo_3rd_s <= 0;
    else
      tdo_3rd_s <= tdo_2nd_s;
  end

  //----------------------------------------
  // TDO driven on falling TCK edge per IEEE 1149.1; the tri-state driver is
  // in the pad (cc_chip_top) or in the testbench. The enable comes from the
  // TAP, already registered on the same falling edge as tdo_3rd_s.
  //----------------------------------------
  assign tdo_o    = tdo_3rd_s;
  assign tdo_oe_o = tdo_ena_s;


endmodule : jtag

