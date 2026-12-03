// cc_axil_slave_bpi.sv - AXI4-Lite slave BPI
//
// Same kernel-side contract as the Wishbone slave BPI as_slave_bpi
// (spec Table asBpiContract): addr_o, dat_to_core_o, one-cycle wr_o/rd_o
// pulses, dat_from_core_i valid combinatorially while rd_o is high.
// The peripheral kernels behind it are unchanged.
//
//   Write: AW and W are accepted together and wr_o is pulsed; BRESP = OKAY
//          follows one cycle later. WSTRB is ignored: every write updates the
//          full 64-bit register, exactly as with as_slave_bpi, whose Wishbone
//          masters (asMBpi, old Variant B bridge) always drive SEL = '1. The
//          firmware relies on this (sb checkpoints to GPIO).
//   Read:  rd_o is pulsed in the AR handshake cycle, the read data is
//          registered in that cycle and returned on R one cycle later.
//          Read side effects (FIFO pop, clear-on-read) happen once per read.
//
// Spec: RV_PipelineCacheFwd/spec/03_arch/03_arch_bus_concept.tex
//       (AXI4-Lite Slave BPI)
`timescale 1ns/1ps

import as_pack::*;

module cc_axil_slave_bpi #(
  parameter int AW = 8
)(
  input  logic                 rst_i,
  input  logic                 clk_i,
  // kernel side
  output logic [AW-1:0]        addr_o,
  input  logic [reg_width-1:0] dat_from_core_i,
  output logic [reg_width-1:0] dat_to_core_o,
  output logic                 wr_o,
  output logic                 rd_o,
  // AXI4-Lite slave side
  input  logic [AW-1:0]        s_awaddr_i,
  input  logic                 s_awvalid_i,
  output logic                 s_awready_o,
  input  logic [reg_width-1:0] s_wdata_i,
  /* verilator lint_off UNUSEDSIGNAL */ // ignored, see header
  input  logic [wbdSel-1:0]    s_wstrb_i,
  /* verilator lint_on UNUSEDSIGNAL */
  input  logic                 s_wvalid_i,
  output logic                 s_wready_o,
  output logic [1:0]           s_bresp_o,
  output logic                 s_bvalid_o,
  input  logic                 s_bready_i,
  input  logic [AW-1:0]        s_araddr_i,
  input  logic                 s_arvalid_i,
  output logic                 s_arready_o,
  output logic [reg_width-1:0] s_rdata_o,
  output logic [1:0]           s_rresp_o,
  output logic                 s_rvalid_o,
  input  logic                 s_rready_i
);

  typedef enum logic [1:0] {
    IDLE_ST  = 2'b00,
    BRESP_ST = 2'b01,
    RRESP_ST = 2'b10
  } bpi_state_t;

  localparam logic [1:0] RESP_OKAY   = 2'b00;

  bpi_state_t           bpi_state_s;
  bpi_state_t           bpi_nextstate_s;
  logic                 wr_acc_s;
  logic                 rd_acc_s;
  logic [reg_width-1:0] rdata_r;

  // MEALY: wr_acc_s/rd_acc_s depend on state AND s_awvalid_i/s_wvalid_i/
  // s_arvalid_i. AW and W are accepted in the same cycle and rd_o must fall
  // into the AR handshake cycle (kernel contract); a registered version would
  // add one wait cycle per access. A write wins over a simultaneous read,
  // the read is accepted in the next idle cycle.
  assign wr_acc_s  = (bpi_state_s == IDLE_ST) && s_awvalid_i && s_wvalid_i;
  assign rd_acc_s  = (bpi_state_s == IDLE_ST) && s_arvalid_i && !wr_acc_s;

  assign s_awready_o   = wr_acc_s;
  assign s_wready_o    = wr_acc_s;
  assign s_arready_o   = rd_acc_s;
  assign wr_o          = wr_acc_s;
  assign rd_o          = rd_acc_s;
  assign addr_o        = wr_acc_s ? s_awaddr_i : s_araddr_i;
  assign dat_to_core_o = s_wdata_i;

  assign s_bvalid_o = (bpi_state_s == BRESP_ST);
  assign s_bresp_o  = RESP_OKAY;
  assign s_rvalid_o = (bpi_state_s == RRESP_ST);
  assign s_rdata_o  = rdata_r;
  assign s_rresp_o  = RESP_OKAY;

  // FSM block: input logic
  always_comb
  begin
    bpi_nextstate_s = bpi_state_s;
    case (bpi_state_s)
      IDLE_ST:  if (wr_acc_s)        bpi_nextstate_s = BRESP_ST;
                else if (rd_acc_s)   bpi_nextstate_s = RRESP_ST;
      BRESP_ST: if (s_bready_i)      bpi_nextstate_s = IDLE_ST;
      RRESP_ST: if (s_rready_i)      bpi_nextstate_s = IDLE_ST;
      default:                       bpi_nextstate_s = IDLE_ST;
    endcase
  end

  // FSM block: delay
  always_ff @(posedge clk_i, posedge rst_i)
  begin
    if (rst_i)
      bpi_state_s <= IDLE_ST;
    else
      bpi_state_s <= bpi_nextstate_s;
  end

  always_ff @(posedge clk_i, posedge rst_i)
  begin
    if (rst_i) begin
      rdata_r <= '0;
    end else begin
      if (rd_acc_s) rdata_r <= dat_from_core_i;
    end
  end

endmodule : cc_axil_slave_bpi
