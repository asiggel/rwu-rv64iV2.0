// cc_axi4_ic.sv - parametric AXI4 interconnect (full protocol, AR/R/AW/W/B)
//
//   NR_MASTERS x NR_SLAVES, address map with base and mask per slave.
//   An address outside every slave region goes to an internal default slave
//   that answers with DECERR (reads: ARLEN+1 beats, writes: after WLAST).
//   Read and write channels are decoded and arbitrated separately, per slave.
//   A slave is locked to one master from the grant until the last R beat
//   (read) or the B handshake (write), so a burst is never interrupted and
//   responses go back to the lock owner (no reordering, no interleaving;
//   one outstanding transaction per master and direction).
//   ARB_MODE "FIXED": the requesting master with the smallest M_PRIO wins.
//   ARB_MODE "ROUND_ROBIN": rotating priority, starting after the last grant.
//
// Variant B: 3 masters (I-Cache, D-Cache, uncached port), 2 slaves
// (QSPI data port, AXI4-to-AXI4-Lite bridge). Variant C reuses the block.
// Replaces asMemArb in Variant B.
//
// Spec: RV_PipelineCacheFwd/spec/03_arch/03_arch_bus_concept.tex
//       (AXI4 Interconnect cc_axi4_ic)
`timescale 1ns/1ps

import as_pack::*;

module cc_axi4_ic #(
  parameter int NR_MASTERS = 3,
  parameter int NR_SLAVES  = 2,
  parameter int ADDR_W     = 33,
  parameter int DATA_W     = 64,
  parameter int ID_W       = 4,
  parameter logic [NR_SLAVES-1:0][ADDR_W-1:0] SLV_BASE = '0,
  parameter logic [NR_SLAVES-1:0][ADDR_W-1:0] SLV_MASK = '0,
  parameter logic [NR_MASTERS-1:0][3:0]       M_PRIO   = '0,
  parameter string ARB_MODE = "FIXED"
)(
  input  logic      clk_i,
  input  logic      rst_i,
  as_axi4_if.slave  m_if [NR_MASTERS],
  as_axi4_if.master s_if [NR_SLAVES]
);

  // ── imports / typedefs / localparams ──────────────────────────────────────
  localparam int NS = NR_SLAVES + 1;                  // + default slave
  localparam int DS = NR_SLAVES;                      // default slave index
  localparam int MW = (NR_MASTERS > 1) ? $clog2(NR_MASTERS) : 1;
  localparam int SW = $clog2(NS);

  localparam logic [1:0] RESP_DECERR = 2'b11;

  typedef enum logic {
    FREE_ST = 1'b0,
    LOCK_ST = 1'b1
  } lock_state_t;

  typedef enum logic [1:0] {
    DS_IDLE_ST = 2'b00,
    DS_DATA_ST = 2'b01,
    DS_RESP_ST = 2'b10
  } ds_state_t;

  // ── signal declarations ───────────────────────────────────────────────────
  // master side, copied from / to the interface array
  logic [NR_MASTERS-1:0] m_arvalid_s, m_arready_s, m_rready_s;
  logic [NR_MASTERS-1:0] m_rvalid_s, m_rlast_s;
  logic [NR_MASTERS-1:0] m_awvalid_s, m_awready_s, m_wvalid_s, m_wready_s;
  logic [NR_MASTERS-1:0] m_wlast_s, m_bready_s, m_bvalid_s;
  logic [ID_W-1:0]       m_arid_s    [NR_MASTERS];
  logic [ADDR_W-1:0]     m_araddr_s  [NR_MASTERS];
  logic [7:0]            m_arlen_s   [NR_MASTERS];
  logic [2:0]            m_arsize_s  [NR_MASTERS];
  logic [1:0]            m_arburst_s [NR_MASTERS];
  logic [ID_W-1:0]       m_rid_s     [NR_MASTERS];
  logic [DATA_W-1:0]     m_rdata_s   [NR_MASTERS];
  logic [1:0]            m_rresp_s   [NR_MASTERS];
  logic [ID_W-1:0]       m_awid_s    [NR_MASTERS];
  logic [ADDR_W-1:0]     m_awaddr_s  [NR_MASTERS];
  logic [7:0]            m_awlen_s   [NR_MASTERS];
  logic [2:0]            m_awsize_s  [NR_MASTERS];
  logic [1:0]            m_awburst_s [NR_MASTERS];
  logic [DATA_W-1:0]     m_wdata_s   [NR_MASTERS];
  logic [DATA_W/8-1:0]   m_wstrb_s   [NR_MASTERS];
  logic [ID_W-1:0]       m_bid_s     [NR_MASTERS];
  logic [1:0]            m_bresp_s   [NR_MASTERS];
  logic [SW-1:0]         m_ar_sel_s  [NR_MASTERS];
  logic [SW-1:0]         m_aw_sel_s  [NR_MASTERS];

  // slave side, index DS = default slave
  logic [NS-1:0]         s_arvalid_s, s_arready_s, s_rready_s;
  logic [NS-1:0]         s_rvalid_s, s_rlast_s;
  logic [NS-1:0]         s_awvalid_s, s_awready_s, s_wvalid_s, s_wready_s;
  logic [NS-1:0]         s_wlast_s, s_bready_s, s_bvalid_s;
  logic [ID_W-1:0]       s_arid_s    [NS];
  logic [ADDR_W-1:0]     s_araddr_s  [NS];
  logic [7:0]            s_arlen_s   [NS];
  logic [2:0]            s_arsize_s  [NS];
  logic [1:0]            s_arburst_s [NS];
  logic [ID_W-1:0]       s_rid_s     [NS];
  logic [DATA_W-1:0]     s_rdata_s   [NS];
  logic [1:0]            s_rresp_s   [NS];
  logic [ID_W-1:0]       s_awid_s    [NS];
  logic [ADDR_W-1:0]     s_awaddr_s  [NS];
  logic [7:0]            s_awlen_s   [NS];
  logic [2:0]            s_awsize_s  [NS];
  logic [1:0]            s_awburst_s [NS];
  logic [DATA_W-1:0]     s_wdata_s   [NS];
  logic [DATA_W/8-1:0]   s_wstrb_s   [NS];
  logic [ID_W-1:0]       s_bid_s     [NS];
  logic [1:0]            s_bresp_s   [NS];

  // per-slave lock FSMs
  lock_state_t           rd_state_s     [NS];
  lock_state_t           rd_nextstate_s [NS];
  lock_state_t           wr_state_s     [NS];
  lock_state_t           wr_nextstate_s [NS];
  logic [NR_MASTERS-1:0] rd_req_s       [NS];
  logic [NR_MASTERS-1:0] wr_req_s       [NS];
  logic [MW-1:0]         rd_owner_r     [NS];
  logic [MW-1:0]         wr_owner_r     [NS];

  // default slave
  ds_state_t             ds_rd_state_s, ds_rd_nextstate_s;
  ds_state_t             ds_wr_state_s, ds_wr_nextstate_s;
  logic [7:0]            ds_rcnt_r;
  logic [ID_W-1:0]       ds_rid_r;
  logic [ID_W-1:0]       ds_bid_r;

  // ── functions ─────────────────────────────────────────────────────────────
  function automatic logic [SW-1:0] decode(input logic [ADDR_W-1:0] addr);
    logic [SW-1:0] sel;
    sel = SW'(DS);
    for (int j = NR_SLAVES - 1; j >= 0; j--)
      if ((addr & SLV_MASK[j]) == SLV_BASE[j]) sel = SW'(j);
    return sel;
  endfunction

  function automatic logic [MW-1:0] arb_pick(input logic [NR_MASTERS-1:0] req,
                                             input logic [MW-1:0]         last);
    logic [MW-1:0] sel;
    logic          found;
    int            best;
    int            idx;
    sel   = '0;
    found = 1'b0;
    best  = 16;
    if (ARB_MODE == "ROUND_ROBIN") begin
      for (int k = 1; k <= NR_MASTERS; k++) begin
        idx = (int'(last) + k) % NR_MASTERS;
        if (!found && req[idx]) begin
          sel   = MW'(idx);
          found = 1'b1;
        end
      end
    end else begin
      for (int m = 0; m < NR_MASTERS; m++)
        if (req[m] && (int'(M_PRIO[m]) < best)) begin
          best = int'(M_PRIO[m]);
          sel  = MW'(m);
        end
    end
    return sel;
  endfunction

  // ── assign statements ─────────────────────────────────────────────────────
  // default slave: DECERR responder
  assign s_arready_s[DS] = (ds_rd_state_s == DS_IDLE_ST);
  assign s_rvalid_s[DS]  = (ds_rd_state_s == DS_DATA_ST);
  assign s_rlast_s[DS]   = (ds_rcnt_r == 8'd0);
  assign s_rid_s[DS]     = ds_rid_r;
  assign s_rdata_s[DS]   = '0;
  assign s_rresp_s[DS]   = RESP_DECERR;
  assign s_awready_s[DS] = (ds_wr_state_s == DS_IDLE_ST);
  assign s_wready_s[DS]  = (ds_wr_state_s == DS_DATA_ST);
  assign s_bvalid_s[DS]  = (ds_wr_state_s == DS_RESP_ST);
  assign s_bid_s[DS]     = ds_bid_r;
  assign s_bresp_s[DS]   = RESP_DECERR;

  // ── always_comb blocks ────────────────────────────────────────────────────
  always_comb
  begin
    for (int m = 0; m < NR_MASTERS; m++) begin
      m_ar_sel_s[m] = decode(m_araddr_s[m]);
      m_aw_sel_s[m] = decode(m_awaddr_s[m]);
    end
  end

  always_comb
  begin
    for (int j = 0; j < NS; j++)
      for (int m = 0; m < NR_MASTERS; m++) begin
        rd_req_s[j][m] = m_arvalid_s[m] && (m_ar_sel_s[m] == SW'(j));
        wr_req_s[j][m] = m_awvalid_s[m] && (m_aw_sel_s[m] == SW'(j));
      end
  end

  // FSM block: input logic (read and write locks of every slave)
  always_comb
  begin
    for (int j = 0; j < NS; j++) begin
      rd_nextstate_s[j] = rd_state_s[j];
      case (rd_state_s[j])
        FREE_ST: if (|rd_req_s[j]) rd_nextstate_s[j] = LOCK_ST;
        LOCK_ST: if (s_rvalid_s[j] && s_rready_s[j] && s_rlast_s[j])
                   rd_nextstate_s[j] = FREE_ST;
        default:   rd_nextstate_s[j] = FREE_ST;
      endcase
      wr_nextstate_s[j] = wr_state_s[j];
      case (wr_state_s[j])
        FREE_ST: if (|wr_req_s[j]) wr_nextstate_s[j] = LOCK_ST;
        LOCK_ST: if (s_bvalid_s[j] && s_bready_s[j])
                   wr_nextstate_s[j] = FREE_ST;
        default:   wr_nextstate_s[j] = FREE_ST;
      endcase
    end
  end

  // FSM block: output logic -- slave side, driven by the lock owner
  always_comb
  begin
    for (int j = 0; j < NS; j++) begin
      s_arvalid_s[j] = (rd_state_s[j] == LOCK_ST) && m_arvalid_s[rd_owner_r[j]] &&
                       (m_ar_sel_s[rd_owner_r[j]] == SW'(j));
      s_arid_s[j]    = m_arid_s[rd_owner_r[j]];
      s_araddr_s[j]  = m_araddr_s[rd_owner_r[j]];
      s_arlen_s[j]   = m_arlen_s[rd_owner_r[j]];
      s_arsize_s[j]  = m_arsize_s[rd_owner_r[j]];
      s_arburst_s[j] = m_arburst_s[rd_owner_r[j]];
      s_rready_s[j]  = (rd_state_s[j] == LOCK_ST) && m_rready_s[rd_owner_r[j]];

      s_awvalid_s[j] = (wr_state_s[j] == LOCK_ST) && m_awvalid_s[wr_owner_r[j]] &&
                       (m_aw_sel_s[wr_owner_r[j]] == SW'(j));
      s_awid_s[j]    = m_awid_s[wr_owner_r[j]];
      s_awaddr_s[j]  = m_awaddr_s[wr_owner_r[j]];
      s_awlen_s[j]   = m_awlen_s[wr_owner_r[j]];
      s_awsize_s[j]  = m_awsize_s[wr_owner_r[j]];
      s_awburst_s[j] = m_awburst_s[wr_owner_r[j]];
      s_wvalid_s[j]  = (wr_state_s[j] == LOCK_ST) && m_wvalid_s[wr_owner_r[j]];
      s_wdata_s[j]   = m_wdata_s[wr_owner_r[j]];
      s_wstrb_s[j]   = m_wstrb_s[wr_owner_r[j]];
      s_wlast_s[j]   = m_wlast_s[wr_owner_r[j]];
      s_bready_s[j]  = (wr_state_s[j] == LOCK_ST) && m_bready_s[wr_owner_r[j]];
    end
  end

  // FSM block: output logic -- master side, from the slave it owns
  always_comb
  begin
    for (int m = 0; m < NR_MASTERS; m++) begin
      m_arready_s[m] = 1'b0;
      m_rvalid_s[m]  = 1'b0;
      m_rid_s[m]     = '0;
      m_rdata_s[m]   = '0;
      m_rresp_s[m]   = 2'b00;
      m_rlast_s[m]   = 1'b0;
      m_awready_s[m] = 1'b0;
      m_wready_s[m]  = 1'b0;
      m_bvalid_s[m]  = 1'b0;
      m_bid_s[m]     = '0;
      m_bresp_s[m]   = 2'b00;
      for (int j = 0; j < NS; j++) begin
        if ((rd_state_s[j] == LOCK_ST) && (rd_owner_r[j] == MW'(m))) begin
          m_arready_s[m] = s_arready_s[j] && (m_ar_sel_s[m] == SW'(j));
          m_rvalid_s[m]  = s_rvalid_s[j];
          m_rid_s[m]     = s_rid_s[j];
          m_rdata_s[m]   = s_rdata_s[j];
          m_rresp_s[m]   = s_rresp_s[j];
          m_rlast_s[m]   = s_rlast_s[j];
        end
        if ((wr_state_s[j] == LOCK_ST) && (wr_owner_r[j] == MW'(m))) begin
          m_awready_s[m] = s_awready_s[j] && (m_aw_sel_s[m] == SW'(j));
          m_wready_s[m]  = s_wready_s[j];
          m_bvalid_s[m]  = s_bvalid_s[j];
          m_bid_s[m]     = s_bid_s[j];
          m_bresp_s[m]   = s_bresp_s[j];
        end
      end
    end
  end

  // FSM block: input logic (default slave, read)
  always_comb
  begin
    ds_rd_nextstate_s = ds_rd_state_s;
    case (ds_rd_state_s)
      DS_IDLE_ST: if (s_arvalid_s[DS]) ds_rd_nextstate_s = DS_DATA_ST;
      DS_DATA_ST: if (s_rready_s[DS] && (ds_rcnt_r == 8'd0))
                    ds_rd_nextstate_s = DS_IDLE_ST;
      default:      ds_rd_nextstate_s = DS_IDLE_ST;
    endcase
  end

  // FSM block: input logic (default slave, write)
  always_comb
  begin
    ds_wr_nextstate_s = ds_wr_state_s;
    case (ds_wr_state_s)
      DS_IDLE_ST: if (s_awvalid_s[DS]) ds_wr_nextstate_s = DS_DATA_ST;
      DS_DATA_ST: if (s_wvalid_s[DS] && s_wlast_s[DS])
                    ds_wr_nextstate_s = DS_RESP_ST;
      DS_RESP_ST: if (s_bready_s[DS]) ds_wr_nextstate_s = DS_IDLE_ST;
      default:      ds_wr_nextstate_s = DS_IDLE_ST;
    endcase
  end

  // ── always_ff blocks ──────────────────────────────────────────────────────
  // FSM block: delay (lock FSMs)
  always_ff @(posedge clk_i, posedge rst_i)
  begin
    if (rst_i) begin
      for (int j = 0; j < NS; j++) begin
        rd_state_s[j] <= FREE_ST;
        wr_state_s[j] <= FREE_ST;
      end
    end else begin
      for (int j = 0; j < NS; j++) begin
        rd_state_s[j] <= rd_nextstate_s[j];
        wr_state_s[j] <= wr_nextstate_s[j];
      end
    end
  end

  // Grant: the owner is chosen when a free slave sees a request. For
  // round-robin the owner register also holds the last granted master.
  always_ff @(posedge clk_i, posedge rst_i)
  begin
    if (rst_i) begin
      for (int j = 0; j < NS; j++) begin
        rd_owner_r[j] <= '0;
        wr_owner_r[j] <= '0;
      end
    end else begin
      for (int j = 0; j < NS; j++) begin
        if ((rd_state_s[j] == FREE_ST) && (|rd_req_s[j]))
          rd_owner_r[j] <= arb_pick(rd_req_s[j], rd_owner_r[j]);
        if ((wr_state_s[j] == FREE_ST) && (|wr_req_s[j]))
          wr_owner_r[j] <= arb_pick(wr_req_s[j], wr_owner_r[j]);
      end
    end
  end

  // FSM block: delay (default slave)
  always_ff @(posedge clk_i, posedge rst_i)
  begin
    if (rst_i) begin
      ds_rd_state_s <= DS_IDLE_ST;
      ds_wr_state_s <= DS_IDLE_ST;
    end else begin
      ds_rd_state_s <= ds_rd_nextstate_s;
      ds_wr_state_s <= ds_wr_nextstate_s;
    end
  end

  always_ff @(posedge clk_i, posedge rst_i)
  begin
    if (rst_i) begin
      ds_rcnt_r <= '0;
      ds_rid_r  <= '0;
      ds_bid_r  <= '0;
    end else begin
      if ((ds_rd_state_s == DS_IDLE_ST) && s_arvalid_s[DS]) begin
        ds_rcnt_r <= s_arlen_s[DS];
        ds_rid_r  <= s_arid_s[DS];
      end else if ((ds_rd_state_s == DS_DATA_ST) && s_rready_s[DS] && (ds_rcnt_r != 8'd0))
        ds_rcnt_r <= ds_rcnt_r - 8'd1;
      if ((ds_wr_state_s == DS_IDLE_ST) && s_awvalid_s[DS])
        ds_bid_r <= s_awid_s[DS];
    end
  end

  // ── generate blocks ───────────────────────────────────────────────────────
  for (genvar m = 0; m < NR_MASTERS; m++) begin : g_mst
    assign m_arvalid_s[m]  = m_if[m].arvalid;
    assign m_arid_s[m]     = m_if[m].arid;
    assign m_araddr_s[m]   = m_if[m].araddr;
    assign m_arlen_s[m]    = m_if[m].arlen;
    assign m_arsize_s[m]   = m_if[m].arsize;
    assign m_arburst_s[m]  = m_if[m].arburst;
    assign m_rready_s[m]   = m_if[m].rready;
    assign m_awvalid_s[m]  = m_if[m].awvalid;
    assign m_awid_s[m]     = m_if[m].awid;
    assign m_awaddr_s[m]   = m_if[m].awaddr;
    assign m_awlen_s[m]    = m_if[m].awlen;
    assign m_awsize_s[m]   = m_if[m].awsize;
    assign m_awburst_s[m]  = m_if[m].awburst;
    assign m_wvalid_s[m]   = m_if[m].wvalid;
    assign m_wdata_s[m]    = m_if[m].wdata;
    assign m_wstrb_s[m]    = m_if[m].wstrb;
    assign m_wlast_s[m]    = m_if[m].wlast;
    assign m_bready_s[m]   = m_if[m].bready;

    assign m_if[m].arready = m_arready_s[m];
    assign m_if[m].rvalid  = m_rvalid_s[m];
    assign m_if[m].rid     = m_rid_s[m];
    assign m_if[m].rdata   = m_rdata_s[m];
    assign m_if[m].rresp   = m_rresp_s[m];
    assign m_if[m].rlast   = m_rlast_s[m];
    assign m_if[m].awready = m_awready_s[m];
    assign m_if[m].wready  = m_wready_s[m];
    assign m_if[m].bvalid  = m_bvalid_s[m];
    assign m_if[m].bid     = m_bid_s[m];
    assign m_if[m].bresp   = m_bresp_s[m];
  end

  for (genvar j = 0; j < NR_SLAVES; j++) begin : g_slv
    assign s_if[j].arvalid = s_arvalid_s[j];
    assign s_if[j].arid    = s_arid_s[j];
    assign s_if[j].araddr  = s_araddr_s[j];
    assign s_if[j].arlen   = s_arlen_s[j];
    assign s_if[j].arsize  = s_arsize_s[j];
    assign s_if[j].arburst = s_arburst_s[j];
    assign s_if[j].rready  = s_rready_s[j];
    assign s_if[j].awvalid = s_awvalid_s[j];
    assign s_if[j].awid    = s_awid_s[j];
    assign s_if[j].awaddr  = s_awaddr_s[j];
    assign s_if[j].awlen   = s_awlen_s[j];
    assign s_if[j].awsize  = s_awsize_s[j];
    assign s_if[j].awburst = s_awburst_s[j];
    assign s_if[j].wvalid  = s_wvalid_s[j];
    assign s_if[j].wdata   = s_wdata_s[j];
    assign s_if[j].wstrb   = s_wstrb_s[j];
    assign s_if[j].wlast   = s_wlast_s[j];
    assign s_if[j].bready  = s_bready_s[j];

    assign s_arready_s[j]  = s_if[j].arready;
    assign s_rvalid_s[j]   = s_if[j].rvalid;
    assign s_rid_s[j]      = s_if[j].rid;
    assign s_rdata_s[j]    = s_if[j].rdata;
    assign s_rresp_s[j]    = s_if[j].rresp;
    assign s_rlast_s[j]    = s_if[j].rlast;
    assign s_awready_s[j]  = s_if[j].awready;
    assign s_wready_s[j]   = s_if[j].wready;
    assign s_bvalid_s[j]   = s_if[j].bvalid;
    assign s_bid_s[j]      = s_if[j].bid;
    assign s_bresp_s[j]    = s_if[j].bresp;
  end

endmodule : cc_axi4_ic
