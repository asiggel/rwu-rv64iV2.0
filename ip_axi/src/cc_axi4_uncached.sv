// cc_axi4_uncached.sv - uncached CPU port (D-bus -> AXI4 single-beat master)
//
//   Converts one CPU load or store to the peripheral region into one AXI4
//   single-beat transaction (AxLEN = 0, AxSIZE = 3, 8-byte aligned address).
//   Load:  the 64-bit R data is extracted and extended like a D-Cache hit
//          (dc_size, address bits [2:0]).
//   Store: WDATA/WSTRB as delivered by the CPU (byte lanes already placed).
//   The CPU waits in MEM for the response: rvalid_o (OKAY) or err_o
//   (SLVERR/DECERR -> load or store access fault), one cycle each.
//   At most one access is outstanding.
//
// Spec: RV_PipelineCacheFwd/spec/03_arch/03_arch_bus_concept.tex
//       (Uncached CPU Port)
`timescale 1ns/1ps

import as_pack::*;

module cc_axi4_uncached #(
  parameter int             ADDR_W = 33,
  parameter logic [3:0]     AXI_ID = 4'h3
)(
  input  logic        clk_i,
  input  logic        rst_i,
  // D-bus side (request already decoded to the peripheral region)
  input  logic        req_i,
  input  logic        wr_i,
  input  logic [2:0]  size_i,
  input  logic [63:0] addr_i,
  input  logic [63:0] wdata_i,
  input  logic [7:0]  wstrb_i,
  output logic        rvalid_o,
  output logic        err_o,
  output logic [63:0] rdata_o,
  // AXI4 master
  as_axi4_if.master   m_axi
);

  // ── typedefs / localparams ────────────────────────────────────────────────
  localparam logic [1:0] RESP_OKAY  = 2'b00;
  localparam logic [1:0] BURST_INCR = 2'b01;

  typedef enum logic [2:0] {
    IDLE_ST = 3'd0,
    AR_ST   = 3'd1,
    R_ST    = 3'd2,
    AW_ST   = 3'd3,   // AW and W are offered together
    B_ST    = 3'd4,
    RESP_ST = 3'd5    // one-cycle answer to the CPU
  } unc_state_t;

  // ── signal declarations ───────────────────────────────────────────────────
  unc_state_t        unc_state_s, unc_nextstate_s;
  logic [ADDR_W-1:0] addr_r;
  logic [2:0]        size_r;
  logic [63:0]       wdata_r;
  logic [7:0]        wstrb_r;
  logic [63:0]       rdata_r;
  logic              err_r;
  logic              aw_done_r;
  logic              w_done_r;

  // ── functions ─────────────────────────────────────────────────────────────
  function automatic logic [63:0] extract_load(input logic [63:0] dw,
                                               input logic [2:0]  byte_off,
                                               input logic [2:0]  size);
    logic [63:0] result;
    logic [63:0] sh;
    sh = dw >> {byte_off, 3'b000};
    case (size)
      3'b000:  result = {{56{sh[7]}},  sh[7:0]};
      3'b001:  result = {{48{sh[15]}}, sh[15:0]};
      3'b010:  result = {{32{sh[31]}}, sh[31:0]};
      3'b100:  result = {56'b0, sh[7:0]};
      3'b101:  result = {48'b0, sh[15:0]};
      3'b110:  result = {32'b0, sh[31:0]};
      default: result = dw;
    endcase
    return result;
  endfunction

  // ── assign statements ─────────────────────────────────────────────────────
  assign m_axi.arid    = AXI_ID;
  assign m_axi.araddr  = {addr_r[ADDR_W-1:3], 3'b000};
  assign m_axi.arlen   = 8'd0;
  assign m_axi.arsize  = 3'b011;
  assign m_axi.arburst = BURST_INCR;
  assign m_axi.arvalid = (unc_state_s == AR_ST);
  assign m_axi.rready  = (unc_state_s == R_ST);

  assign m_axi.awid    = AXI_ID;
  assign m_axi.awaddr  = {addr_r[ADDR_W-1:3], 3'b000};
  assign m_axi.awlen   = 8'd0;
  assign m_axi.awsize  = 3'b011;
  assign m_axi.awburst = BURST_INCR;
  assign m_axi.awvalid = (unc_state_s == AW_ST) && !aw_done_r;
  assign m_axi.wdata   = wdata_r;
  assign m_axi.wstrb   = wstrb_r;
  assign m_axi.wlast   = 1'b1;
  assign m_axi.wvalid  = (unc_state_s == AW_ST) && !w_done_r;
  assign m_axi.bready  = (unc_state_s == B_ST);

  assign rvalid_o = (unc_state_s == RESP_ST) && !err_r;
  assign err_o    = (unc_state_s == RESP_ST) && err_r;
  assign rdata_o  = rdata_r;

  // ── always_comb blocks ────────────────────────────────────────────────────
  // FSM block: input logic
  always_comb
  begin
    unc_nextstate_s = unc_state_s;
    case (unc_state_s)
      IDLE_ST: if (req_i) unc_nextstate_s = wr_i ? AW_ST : AR_ST;
      AR_ST:   if (m_axi.arready) unc_nextstate_s = R_ST;
      R_ST:    if (m_axi.rvalid)  unc_nextstate_s = RESP_ST;
      AW_ST:   if ((aw_done_r || m_axi.awready) && (w_done_r || m_axi.wready))
                 unc_nextstate_s = B_ST;
      B_ST:    if (m_axi.bvalid)  unc_nextstate_s = RESP_ST;
      RESP_ST:                    unc_nextstate_s = IDLE_ST;
      default:                    unc_nextstate_s = IDLE_ST;
    endcase
  end

  // ── always_ff blocks ──────────────────────────────────────────────────────
  // FSM block: delay
  always_ff @(posedge clk_i, posedge rst_i)
  begin
    if (rst_i)
      unc_state_s <= IDLE_ST;
    else
      unc_state_s <= unc_nextstate_s;
  end

  always_ff @(posedge clk_i, posedge rst_i)
  begin
    if (rst_i) begin
      addr_r    <= '0;
      size_r    <= '0;
      wdata_r   <= '0;
      wstrb_r   <= '0;
      rdata_r   <= '0;
      err_r     <= 1'b0;
      aw_done_r <= 1'b0;
      w_done_r  <= 1'b0;
    end else begin
      case (unc_state_s)
        IDLE_ST:
          if (req_i) begin
            addr_r    <= addr_i[ADDR_W-1:0];
            size_r    <= size_i;
            wdata_r   <= wdata_i;
            wstrb_r   <= wstrb_i;
            aw_done_r <= 1'b0;
            w_done_r  <= 1'b0;
          end
        R_ST:
          if (m_axi.rvalid) begin
            rdata_r <= extract_load(m_axi.rdata, addr_r[2:0], size_r);
            err_r   <= (m_axi.rresp != RESP_OKAY);
          end
        AW_ST: begin
          if (m_axi.awready) aw_done_r <= 1'b1;
          if (m_axi.wready)  w_done_r  <= 1'b1;
        end
        B_ST:
          if (m_axi.bvalid) err_r <= (m_axi.bresp != RESP_OKAY);
        default: ;
      endcase
    end
  end

endmodule : cc_axi4_uncached
