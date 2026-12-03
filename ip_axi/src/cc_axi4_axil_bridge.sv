// cc_axi4_axil_bridge.sv - AXI4 slave -> AXI4-Lite master, with address decoder
//
//   One AXI4 transaction at a time; read and write are accepted alternately,
//   never in parallel. A single-beat transaction becomes one AXI4-Lite
//   transfer. A burst (AxLEN > 0, INCR or FIXED) is split into single
//   AXI4-Lite transfers: every read beat returns the RRESP of its transfer,
//   a write returns the worst BRESP of all its transfers. AxID is stored and
//   returned with R and B.
//   Behind the bridge an address decoder selects peripheral i when
//   (addr & P_MASK[i]) == P_BASE[i]; an unmapped address is answered with
//   DECERR by an internal default slave.
//
// Spec: RV_PipelineCacheFwd/spec/03_arch/03_arch_bus_concept.tex
//       (AXI4-to-AXI4-Lite Bridge)
`timescale 1ns/1ps

import as_pack::*;

module cc_axi4_axil_bridge #(
  parameter int NR_PERIPH = 5,
  parameter int ADDR_W    = 33,
  parameter int DATA_W    = 64,
  parameter int ID_W      = 4,
  parameter logic [NR_PERIPH-1:0][ADDR_W-1:0] P_BASE = '0,
  parameter logic [NR_PERIPH-1:0][ADDR_W-1:0] P_MASK = '0
)(
  input  logic      clk_i,
  input  logic      rst_i,
  as_axi4_if.slave  s_axi,
  cc_axil_if.master p_if [NR_PERIPH]
);

  // ── imports / typedefs / localparams ──────────────────────────────────────
  localparam int NP = NR_PERIPH + 1;                  // + default slave
  localparam int DP = NR_PERIPH;                      // default slave index
  localparam int PW = $clog2(NP);

  localparam logic [1:0] RESP_OKAY   = 2'b00;
  localparam logic [1:0] RESP_DECERR = 2'b11;
  localparam logic [1:0] BURST_FIXED = 2'b00;

  typedef enum logic [2:0] {
    IDLE_ST  = 3'd0,
    RADDR_ST = 3'd1,   // AXI4-Lite AR of the current beat
    RDATA_ST = 3'd2,   // AXI4-Lite R passed on as one AXI4 R beat
    WDATA_ST = 3'd3,   // take one AXI4 W beat
    WADDR_ST = 3'd4,   // AXI4-Lite AW + W of the current beat
    WRESP_ST = 3'd5,   // AXI4-Lite B of the current beat
    BRESP_ST = 3'd6    // AXI4 B with the worst response
  } br_state_t;

  typedef enum logic [1:0] {
    DP_IDLE_ST  = 2'b00,
    DP_RDATA_ST = 2'b01,
    DP_BRESP_ST = 2'b10
  } dp_state_t;

  // ── signal declarations ───────────────────────────────────────────────────
  br_state_t           br_state_s, br_nextstate_s;
  logic                rd_pick_s;
  logic                wr_pick_s;
  logic                last_rd_r;         // last accepted transaction was a read
  logic [ADDR_W-1:0]   addr_r;
  logic [ID_W-1:0]     id_r;
  logic [7:0]          cnt_r;             // beats left after the current one
  logic [2:0]          size_r;
  logic [1:0]          burst_r;
  logic [DATA_W-1:0]   wdata_r;
  logic [DATA_W/8-1:0] wstrb_r;
  logic [1:0]          wresp_r;           // worst write response so far
  logic                aw_done_r;
  logic                w_done_r;
  logic [ADDR_W-1:0]   addr_next_s;

  // AXI4-Lite master side of the bridge (before the decoder)
  logic                m_awvalid_s, m_awready_s;
  logic                m_wvalid_s,  m_wready_s;
  logic                m_bvalid_s,  m_bready_s;
  logic [1:0]          m_bresp_s;
  logic                m_arvalid_s, m_arready_s;
  logic                m_rvalid_s,  m_rready_s;
  logic [DATA_W-1:0]   m_rdata_s;
  logic [1:0]          m_rresp_s;

  // decoder
  logic [PW-1:0]       p_sel_s;
  logic [NP-1:0]       p_awready_s, p_wready_s, p_bvalid_s, p_arready_s, p_rvalid_s;
  logic [1:0]          p_bresp_s [NP];
  logic [DATA_W-1:0]   p_rdata_s [NP];
  logic [1:0]          p_rresp_s [NP];

  // default slave
  dp_state_t           dp_state_s, dp_nextstate_s;

  // ── functions ─────────────────────────────────────────────────────────────
  function automatic logic [PW-1:0] decode(input logic [ADDR_W-1:0] addr);
    logic [PW-1:0] sel;
    sel = PW'(DP);
    for (int i = NR_PERIPH - 1; i >= 0; i--)
      if ((addr & P_MASK[i]) == P_BASE[i]) sel = PW'(i);
    return sel;
  endfunction

  // ── assign statements ─────────────────────────────────────────────────────
  // MEALY: rd_pick_s/wr_pick_s depend on state AND s_axi.arvalid/awvalid;
  // AxREADY is given in the cycle the request is seen, so the address phase
  // costs no extra cycle. last_rd_r alternates read and write.
  assign rd_pick_s = (br_state_s == IDLE_ST) && s_axi.arvalid &&
                     (!s_axi.awvalid || !last_rd_r);
  assign wr_pick_s = (br_state_s == IDLE_ST) && s_axi.awvalid && !rd_pick_s;

  assign addr_next_s = (burst_r == BURST_FIXED) ? addr_r
                                                : addr_r + (ADDR_W'(1) << size_r);

  // AXI4 slave side
  assign s_axi.arready = rd_pick_s;
  assign s_axi.awready = wr_pick_s;
  assign s_axi.wready  = (br_state_s == WDATA_ST);
  // MEALY: the R beat is the AXI4-Lite R passed through (RDATA_ST and
  // m_rvalid_s), so a beat costs no extra register stage.
  assign s_axi.rvalid  = (br_state_s == RDATA_ST) && m_rvalid_s;
  assign s_axi.rdata   = m_rdata_s;
  assign s_axi.rresp   = m_rresp_s;
  assign s_axi.rlast   = (cnt_r == 8'd0);
  assign s_axi.rid     = id_r;
  assign s_axi.bvalid  = (br_state_s == BRESP_ST);
  assign s_axi.bresp   = wresp_r;
  assign s_axi.bid     = id_r;

  // AXI4-Lite master side
  assign m_arvalid_s = (br_state_s == RADDR_ST);
  assign m_rready_s  = (br_state_s == RDATA_ST) && s_axi.rready;
  assign m_awvalid_s = (br_state_s == WADDR_ST) && !aw_done_r;
  assign m_wvalid_s  = (br_state_s == WADDR_ST) && !w_done_r;
  assign m_bready_s  = (br_state_s == WRESP_ST);

  // decoder: the bridge holds addr_r for the whole AXI4-Lite transfer
  assign p_sel_s     = decode(addr_r);
  assign m_awready_s = p_awready_s[p_sel_s];
  assign m_wready_s  = p_wready_s[p_sel_s];
  assign m_bvalid_s  = p_bvalid_s[p_sel_s];
  assign m_bresp_s   = p_bresp_s[p_sel_s];
  assign m_arready_s = p_arready_s[p_sel_s];
  assign m_rvalid_s  = p_rvalid_s[p_sel_s];
  assign m_rdata_s   = p_rdata_s[p_sel_s];
  assign m_rresp_s   = p_rresp_s[p_sel_s];

  // default slave: DECERR; takes AW and W together (the bridge offers both)
  assign p_arready_s[DP] = (dp_state_s == DP_IDLE_ST);
  assign p_rvalid_s[DP]  = (dp_state_s == DP_RDATA_ST);
  assign p_rdata_s[DP]   = '0;
  assign p_rresp_s[DP]   = RESP_DECERR;
  assign p_awready_s[DP] = (dp_state_s == DP_IDLE_ST) && !(m_arvalid_s && (p_sel_s == PW'(DP)));
  assign p_wready_s[DP]  = p_awready_s[DP];
  assign p_bvalid_s[DP]  = (dp_state_s == DP_BRESP_ST);
  assign p_bresp_s[DP]   = RESP_DECERR;

  // ── always_comb blocks ────────────────────────────────────────────────────
  // FSM block: input logic
  always_comb
  begin
    br_nextstate_s = br_state_s;
    case (br_state_s)
      IDLE_ST:  if (rd_pick_s)        br_nextstate_s = RADDR_ST;
                else if (wr_pick_s)   br_nextstate_s = WDATA_ST;
      RADDR_ST: if (m_arready_s)      br_nextstate_s = RDATA_ST;
      RDATA_ST: if (m_rvalid_s && s_axi.rready)
                  br_nextstate_s = (cnt_r == 8'd0) ? IDLE_ST : RADDR_ST;
      WDATA_ST: if (s_axi.wvalid)     br_nextstate_s = WADDR_ST;
      WADDR_ST: if ((aw_done_r || m_awready_s) && (w_done_r || m_wready_s))
                  br_nextstate_s = WRESP_ST;
      WRESP_ST: if (m_bvalid_s)
                  br_nextstate_s = (cnt_r == 8'd0) ? BRESP_ST : WDATA_ST;
      BRESP_ST: if (s_axi.bready)     br_nextstate_s = IDLE_ST;
      default:                        br_nextstate_s = IDLE_ST;
    endcase
  end

  // FSM block: input logic (default slave)
  always_comb
  begin
    dp_nextstate_s = dp_state_s;
    case (dp_state_s)
      DP_IDLE_ST:  if (m_arvalid_s && (p_sel_s == PW'(DP)))
                     dp_nextstate_s = DP_RDATA_ST;
                   else if (m_awvalid_s && m_wvalid_s && (p_sel_s == PW'(DP)))
                     dp_nextstate_s = DP_BRESP_ST;
      DP_RDATA_ST: if (m_rready_s)  dp_nextstate_s = DP_IDLE_ST;
      DP_BRESP_ST: if (m_bready_s)  dp_nextstate_s = DP_IDLE_ST;
      default:                      dp_nextstate_s = DP_IDLE_ST;
    endcase
  end

  // ── always_ff blocks ──────────────────────────────────────────────────────
  // FSM block: delay
  always_ff @(posedge clk_i, posedge rst_i)
  begin
    if (rst_i)
      br_state_s <= IDLE_ST;
    else
      br_state_s <= br_nextstate_s;
  end

  // FSM block: delay (default slave)
  always_ff @(posedge clk_i, posedge rst_i)
  begin
    if (rst_i)
      dp_state_s <= DP_IDLE_ST;
    else
      dp_state_s <= dp_nextstate_s;
  end

  always_ff @(posedge clk_i, posedge rst_i)
  begin
    if (rst_i) begin
      last_rd_r <= 1'b0;
      addr_r    <= '0;
      id_r      <= '0;
      cnt_r     <= '0;
      size_r    <= '0;
      burst_r   <= '0;
      wdata_r   <= '0;
      wstrb_r   <= '0;
      wresp_r   <= RESP_OKAY;
      aw_done_r <= 1'b0;
      w_done_r  <= 1'b0;
    end else begin
      case (br_state_s)
        IDLE_ST: begin
          if (rd_pick_s) begin
            last_rd_r <= 1'b1;
            addr_r    <= s_axi.araddr;
            id_r      <= s_axi.arid;
            cnt_r     <= s_axi.arlen;
            size_r    <= s_axi.arsize;
            burst_r   <= s_axi.arburst;
          end else if (wr_pick_s) begin
            last_rd_r <= 1'b0;
            addr_r    <= s_axi.awaddr;
            id_r      <= s_axi.awid;
            cnt_r     <= s_axi.awlen;
            size_r    <= s_axi.awsize;
            burst_r   <= s_axi.awburst;
            wresp_r   <= RESP_OKAY;
          end
        end
        RDATA_ST:
          if (m_rvalid_s && s_axi.rready && (cnt_r != 8'd0)) begin
            cnt_r  <= cnt_r - 8'd1;
            addr_r <= addr_next_s;
          end
        WDATA_ST:
          if (s_axi.wvalid) begin
            wdata_r   <= s_axi.wdata;
            wstrb_r   <= s_axi.wstrb;
            aw_done_r <= 1'b0;
            w_done_r  <= 1'b0;
          end
        WADDR_ST: begin
          if (m_awready_s) aw_done_r <= 1'b1;
          if (m_wready_s)  w_done_r  <= 1'b1;
        end
        WRESP_ST:
          if (m_bvalid_s) begin
            if (m_bresp_s > wresp_r) wresp_r <= m_bresp_s;
            if (cnt_r != 8'd0) begin
              cnt_r  <= cnt_r - 8'd1;
              addr_r <= addr_next_s;
            end
          end
        default: ;
      endcase
    end
  end

  // ── generate blocks ───────────────────────────────────────────────────────
  for (genvar i = 0; i < NR_PERIPH; i++) begin : g_per
    assign p_if[i].awaddr  = addr_r;
    assign p_if[i].awvalid = m_awvalid_s && (p_sel_s == PW'(i));
    assign p_if[i].wdata   = wdata_r;
    assign p_if[i].wstrb   = wstrb_r;
    assign p_if[i].wvalid  = m_wvalid_s && (p_sel_s == PW'(i));
    assign p_if[i].bready  = m_bready_s && (p_sel_s == PW'(i));
    assign p_if[i].araddr  = addr_r;
    assign p_if[i].arvalid = m_arvalid_s && (p_sel_s == PW'(i));
    assign p_if[i].rready  = m_rready_s && (p_sel_s == PW'(i));

    assign p_awready_s[i]  = p_if[i].awready;
    assign p_wready_s[i]   = p_if[i].wready;
    assign p_bvalid_s[i]   = p_if[i].bvalid;
    assign p_bresp_s[i]    = p_if[i].bresp;
    assign p_arready_s[i]  = p_if[i].arready;
    assign p_rvalid_s[i]   = p_if[i].rvalid;
    assign p_rdata_s[i]    = p_if[i].rdata;
    assign p_rresp_s[i]    = p_if[i].rresp;
  end

endmodule : cc_axi4_axil_bridge
