
// as_pack.sv
`timescale 1ns/1ps

package as_pack;
  //typedef enum bit [1:0] {RED, YELLOW, GREEN, RDYEL} e_signal;

  //function common();
  //  $display("as Function.");
  //endfunction // common

  // typedef enum for opcode
  typedef enum logic [6:0]
  {
    OP_FENCE     = 7'b0001111, // 15,  I-type, fence / fence.i
    OP_LOAD      = 7'b0000011, // 3,   I-type, loads
    OP_OP_IMM    = 7'b0010011, // 19,  I-type (ADDI, ORI, etc.)
    OP_AUIPC     = 7'b0010111, // 23,  U-type, auipc
    OP_OP_IMMW   = 7'b0011011, // 27,  I-type, addiw, slliw, ...
    OP_STORE     = 7'b0100011, // 35,  S-type, stores
    OP_OP        = 7'b0110011, // 51,  R-type (ADD, SUB, etc.)
    OP_LUI       = 7'b0110111, // 55,  U-type, lui
    OP_OPW       = 7'b0111011, // 59,  R-type, addw, subw, ...
    OP_BRANCH    = 7'b1100011, // 99,  B-type, branches
    OP_JALR      = 7'b1100111, // 103, I-type, jalr
    OP_JAL       = 7'b1101111, // 111, J-type, jal
    OP_SYSTEM    = 7'b1110011  // 115, I-type, CSRs, mret
  } opcode_t;

  // typedef enum for ALU
  typedef enum logic [5:0]
  {
    ALU_ADD,
    ALU_SUB,
    ALU_AND,
    ALU_OR,
    ALU_XOR,
    ALU_SLT,
    ALU_SLTU,
    ALU_SLL,
    ALU_SRL,
    ALU_SRA,
    ALU_ADDW,
    ALU_SUBW,
    ALU_SLLW,
    ALU_SRLW,
    ALU_SRAW
  } alu_op_t;

  typedef enum logic [2:0]
  {
    BR_NONE,
    BR_EQ,
    BR_NE,
    BR_LT,
    BR_GE,
    BR_LTU,
    BR_GEU,
    BR_ALWAYS  // unconditional: JAL, JALR
  } br_op_t;
  
  typedef enum logic [2:0]
  {
    IMM_NONE,   // keine Immediate (R-type)
    IMM_I,      // I-type (addi, lw, jalr, csr…)
    IMM_S,      // S-type (stores)
    IMM_B,      // B-type (branches)
    IMM_U,      // U-type (lui, auipc)
    IMM_J       // J-type (jal)
  } imm_src_t;

  typedef enum logic [1:0]
  {
    RES_ALU,    // ALU-Ergebnis
    RES_MEM,    // Load-Daten
    RES_PC4,    // PC + 4 (jal / jalr)
    RES_CSR     // CSR-Read
  } result_src_t;

  typedef enum logic [1:0]
  {
    PC_PLUS4,
    PC_BRANCH,
    PC_JUMP,
    PC_TRAP
  } pc_src_t;

  typedef enum logic [1:0]
  {
    SRC_REGA,
    SRC_PC,
    SRC_ZERO
  } mux_a_t;

  typedef struct packed
  {
    logic       addr_len;   // bit 11 → ctrl_reg_i[8]
    logic       cpol;       // bit 10 → ctrl_reg_i[7]
    logic       cpha;       // bit  9 → ctrl_reg_i[6]
    logic       dual;       // bit  8 → ctrl_reg_i[5]
    logic       cs_hold;    // bit  7 → ctrl_reg_i[4]
    logic       xip;        // bit  6 → ctrl_reg_i[3]
    logic       ddr;        // bit  5 → ctrl_reg_i[2]
    logic       quad;       // bit  4 → ctrl_reg_i[1]
  } qspi_ctrl_t;
  // Im Top/BPI, Zuweisung aus dem 64-bit CTRL-Register:
  // qspi_ctrl_t ctrl_s;
  // assign ctrl_s = qspi_ctrl_t'(ctrl_reg_r[11:4]);
  //                                        ^^^^^ Bit 11=addr_len ... Bit 3=start
  
  
  // general
  localparam int       reg_width        = 64; // = data width
  //localparam int       reg_2_width      = 32; // = word width  // unused (Verilator UNUSEDPARAM)
  localparam int       iaddr_width      = 64; // must be = reg_width
  localparam int       daddr_width      = 64;
  localparam int       instr_width      = 32;
  // controls
  //localparam int       alusel_width     = 4; // ALU according Hennessy Pat.  // unused (Verilator UNUSEDPARAM)
  //localparam int       aluselrv_width   = 5; // ALU according Harris           // unused (Verilator UNUSEDPARAM)
  //localparam int       dmuxsel_width    = 2;                                   // unused (Verilator UNUSEDPARAM)
  //localparam int       immsrc_width     = 3;                                   // unused (Verilator UNUSEDPARAM)
  //localparam int       aluop_width      = 2;                                   // unused (Verilator UNUSEDPARAM)
  //localparam int       controls01_width = 14; // asMainDec                     // unused (Verilator UNUSEDPARAM)
  // instruction fields
  //localparam int       func7_width      = 7;                                   // unused (Verilator UNUSEDPARAM)
  localparam int       func3_width      = 3;
  localparam int       opcode_width     = 7;
  // register file
  localparam int       rwaddr_width     = 5;
  localparam int       nr_regs          = 32;

  // memories & peripherals
`ifdef ARCHTEST_MEM
  // Simulation only (riscv-arch-test, sailtest/): the tests need up to
  // 1.2 MB code (jal-01) and 12 KB data. I-Mem 2 MiB from 0x0, D-Mem window
  // 4 MiB with the test data at 0x200000. The CPU is unchanged.
  /* verilator lint_off UNUSEDPARAM */
  localparam int       dmemdepth        = 524288;
  localparam int       dmem_addr_width  = 22;
  localparam int       imemdepth        = 524288;
  /* verilator lint_on UNUSEDPARAM */
  localparam int       imem_addr_width  = 21;
  localparam logic [63:0] dmem_window_end = 64'h00000000_003FFFFF;
`else
  /* verilator lint_off UNUSEDPARAM */ // used by flat-SRAM modules (asIMem, old asTopMem) not compiled in the Cache build
  localparam int       dmemdepth        = 1024; // amount of double words (if reg_width = 64); 1024 doubles = 8192 bytes => addr_width = 13
  localparam int       dmem_addr_width  = 13;   // address for all bytes (8192 double words * 8 Bytes = 65536 Bytes => 16 bit address)
  localparam int       imemdepth        = 8192; // 12 bit address, but the lower 2 will not be used; word alligned
  /* verilator lint_on UNUSEDPARAM */
  localparam int       imem_addr_width  = 15;   // (8192 words accessible => 15 - 2 bits address)
  localparam logic [63:0] dmem_window_end = 64'h00000000_0000FFFF; // D-Mem decoded 64 KiB, aliases every 8 KiB
`endif
  localparam int       cgu_addr_width   = 8;
  

  // external
  localparam int       nr_gpios         = 8; // 0 - 255
  localparam int       gpio_addr_width  = 8;
  //localparam int       cs_width         = 2;

  // tapc
  localparam int       ir_width = 8;
  //localparam int       dr1_width = 8;
  localparam int       id_width = 32;
  localparam int       nr_drs = 5; // BY, BS, I-Mem, Scan, USERCODE
  localparam int       im_addr_width = imem_addr_width; // #address lines
  localparam int       im_data_width = instr_width;     // #data lines
  /* verilator lint_off UNUSEDPARAM */ // used by old flat-SRAM asTopMem (JTAG iMem scan chain), not in Cache build
  localparam int       im_scan_length = im_addr_width + im_data_width + 1; // +1 for w_en; only writing
  /* verilator lint_on UNUSEDPARAM */

  localparam int       chipsel = 6;   // DMem, GPIO, QSPI, CGU, UART0, ICU0
  localparam int       wbdSel = 8;

  // ICU (Interrupt Control Unit)
  localparam int       icu_num_sources = 8; // fixed register-map width (1 byte per bitmap reg);
                                             // only a subset is wired to real peripherals per chip,
                                             // the rest are tied to 1'b0 (reserved for future IP)
  // Source index assignment (identical on both chip variants -> shared FW driver)
  localparam int       icu_src_gpio0_c  = 0;
  localparam int       icu_src_uart0_c  = 1;
  localparam int       icu_src_qspi0_c  = 2; // RV_PipelineCacheFwd only; tied to 0 in RV_NoPipeline
  localparam int       icu_src_spare0_c = 3; // reserved, tied to 0 on both chips
  localparam int       icu_src_spare1_c = 4; // reserved, tied to 0 on both chips
                                             // 5,6,7: reserved, tied to 0 on both chips

  // CGU
  // Division factors: f_zybo = 125 MHz
  //                   div = 2:   f = 62.5 MHz
  //                   div = 4:   f = 31.25 MHz
  //                   div = 5:   f = 25 MHz
  //                   div = 25:  f = 5 MHz
  //                   div = 200: f = 625 kHz
  //                   div = 400: f = 312.5 kHz
  //localparam int       clk_zybo_per = 8;    // ns, f = 125 MHz  // unused (Verilator UNUSEDPARAM)
  //localparam int       clk_core_per = 1600; // ns, f = 625 kHz
  localparam int       clk_core_div = 80;
  //localparam int       clk_qspi_per = 200;  // ns, 20 Mbit/s -> f = 5 MHz -> div = 25
  localparam int       clk_qspi_div = 4;
  localparam int       clk_bus1_div = 80;
  localparam int       clk_bus2_div = 100;

  // Memory map
  //localparam logic [63:0]       dmem_start_address_c           = 64'h00000000_00000000; // byte address  // unused (Verilator UNUSEDPARAM)
  //localparam logic [63:0]       dmem_end_address_c             = 64'h00000000_0000FFFF;               // unused (Verilator UNUSEDPARAM)
  //localparam logic [63:0]       gpio_start_address_c           = 64'h00000001_00000000;               // unused (Verilator UNUSEDPARAM)
  //localparam logic [63:0]       gpio_end_address_c             = 64'h00000001_0000005F; // 12 regs     // unused (Verilator UNUSEDPARAM)
  //localparam logic [63:0]       qspi_start_address_c           = 64'h00000001_00000060;               // unused (Verilator UNUSEDPARAM)
  //localparam logic [63:0]       qspi_end_address_c             = 64'h00000001_000000BF; // 12 regs     // unused (Verilator UNUSEDPARAM)
  //localparam logic [63:0]       cgu_start_address_c            = 64'h00000001_000000C0;               // unused (Verilator UNUSEDPARAM)
  //localparam logic [63:0]       cgu_end_address_c              = 64'h00000001_0000011F; // 12 regs     // unused (Verilator UNUSEDPARAM)
  localparam logic [63:0]       uart0_start_address_c          = 64'h00000001_00000600; // byte address, lower 8 bits = 0x00
  localparam logic [63:0]       uart0_end_address_c            = 64'h00000001_000007FF; // 512 bytes (64 x 8-byte registers)
  localparam logic [63:0]       icu0_start_address_c           = 64'h00000001_00000800; // byte address, lower 8 bits = 0x00
  localparam logic [63:0]       icu0_end_address_c             = 64'h00000001_000009FF; // 512 bytes

  // register addresses
  //localparam int       gpio_base_addr_c               = 64'h00000001_00000000; // byte address
  //localparam int       gpio_nr_regs_c                 = 2; // 8 bytes each
  //localparam int       gpio_end_addr_c                = gpio_base_addr_c + gpio_nr_regs_c*8 - 1;
  // GPIO
  localparam logic [63:0]       gpio_id_reg_addr_offs_c        =  0;
  localparam logic [63:0]       gpio_id_reg_addr_rst_c         = 64'h0001_0000_0000_C001; // read-only: MOD 0x0001, 0xC0 = 64-bit module, REV 0x01
  localparam logic [63:0]       gpio_direction_reg_addr_offs_c =  8;
  localparam logic [63:0]       gpio_direction_reg_addr_rst_c  = 64'h00000000_000000FF; // all pins inputs after reset
  localparam logic [63:0]       gpio_data_reg_addr_offs_c      = 16;
  localparam logic [63:0]       gpio_data_reg_addr_rst_c       = '0;
  localparam logic [63:0]       gpio_irqss_reg_addr_offs_c     = 24;
  localparam logic [63:0]       gpio_irqsm_reg_addr_offs_c     = 32;
  localparam logic [63:0]       gpio_irqsm_reg_rst_c           =  '1;
  localparam logic [63:0]       gpio_irqsc_reg_addr_offs_c     = 40;
  localparam logic [63:0]       gpio_isr_reg_addr_offs_c       = 48;
  localparam logic [63:0]       gpio_ris_reg_addr_offs_c       = 56;
  localparam logic [63:0]       gpio_imsc_reg_addr_offs_c      = 64;
  localparam logic [63:0]       gpio_imsc_reg_rst_c            =  '1;
  localparam logic [63:0]       gpio_mis_reg_addr_offs_c       = 72;
  localparam logic [63:0]       gpio_icr_reg_addr_offs_c       = 80; // wo: write-1-to-clear (only ISR-forced RIS bits; GPIO sources clear via IRQSC)
  // QSPI  // unused (Verilator UNUSEDPARAM) — QSPI IP not yet instantiated in RV_NoPipeline
  //localparam logic [63:0]       qspi_id_reg_addr_offs_c        =  0;
  //localparam logic [63:0]       qspi_id_reg_addr_rst_c         = 64'h00000000_00000010;
  //localparam logic [63:0]       qspi_ctrl_reg_addr_offs_c      =  8; // check
  //localparam logic [63:0]       qspi_ctrl_reg_addr_rst_c       = '0; // check
  //localparam logic [63:0]       qspi_cmd_reg_addr_offs_c       = 16; // check
  //localparam logic [63:0]       qspi_cmd_reg_addr_rst_c        = '0; // check
  //localparam logic [63:0]       qspi_addr_reg_addr_offs_c      = 24; // check
  //localparam logic [63:0]       qspi_addr_reg_rst_c            = '0; // check
  //localparam logic [63:0]       qspi_len_reg_addr_offs_c       = 32; // check
  //localparam logic [63:0]       qspi_len_reg_rst_c             = '0; // check
  //localparam logic [63:0]       qspi_dummy_reg_addr_offs_c     = 40; // check
  //localparam logic [63:0]       qspi_dummy_reg_rst_c           = '0; // check
  //localparam logic [63:0]       qspi_clkdiv_reg_addr_offs_c    = 48; // check
  //localparam logic [63:0]       qspi_clkdiv_reg_rst_c          = '0; // check
  //localparam logic [63:0]       qspi_timeout_reg_addr_offs_c   = 56; // check
  //localparam logic [63:0]       qspi_timeout_reg_rst_c         = '0; // check
  //localparam logic [63:0]       qspi_isr_reg_addr_offs_c       = 64; // check
  //localparam logic [63:0]       qspi_isr_reg_rst_c             = '0;
  //localparam logic [63:0]       qspi_ris_reg_addr_offs_c       = 72; // check
  //localparam logic [63:0]       qspi_ris_reg_rst_c             = '0;
  //localparam logic [63:0]       qspi_imsc_reg_addr_offs_c      = 80; // check
  //localparam logic [63:0]       qspi_imsc_reg_rst_c            = '1;
  //localparam logic [63:0]       qspi_mis_reg_addr_offs_c       = 88; // check
  //localparam logic [63:0]       qspi_mis_reg_rst_c             = '0;
  //localparam logic [63:0]       qspi_icr_reg_addr_offs_c       = 96; // check
  //localparam logic [63:0]       qspi_icr_reg_rst_c             = '0;
  //localparam logic [63:0]       qspi_rx_reg_addr_offs_c        = 104; // check
  //localparam logic [63:0]       qspi_rx_reg_rst_c              = '0;
  //localparam logic [63:0]       qspi_tx_reg_addr_offs_c        = 112; // check
  //localparam logic [63:0]       qspi_tx_reg_rst_c              = '0;
  //localparam logic [63:0]       qspi_fifost_reg_addr_offs_c    = 120; // check
  //localparam logic [63:0]       qspi_fifost_reg_rst_c          = '0;
  //localparam logic [63:0]       qspi_xip_reg_addr_offs_c       = 128; // check
  //localparam logic [63:0]       qspi_xip_reg_rst_c             = 64'h00000000_000000A0;
  //localparam logic [63:0]       qspi_stat_reg_addr_offs_c      = 136; // check
  //localparam logic [63:0]       qspi_stat_reg_rst_c            = '0;

  localparam logic [63:0]       cgu_id_reg_addr_offs_c         =  0;
  localparam logic [63:0]       cgu_id_reg_addr_rst_c          = 64'h00000000_00000010;

  // ICU (Interrupt Control Unit), base 0x00000001_00000800, cs[5]
  // Register map (8-byte aligned, matches GPIO0/UART0 ID/RIS/IMSC/MIS/ICR/ISR
  // naming convention): 1 bit per source in RIS/IMSC/MIS/ICR/ISR (icu_num_sources
  // wide), 4-bit priority nibble per source packed into PRIO[31:0].
  localparam logic [63:0]       icu_id_reg_addr_offs_c         =  0;
  localparam logic [63:0]       icu_id_reg_rst_c               = 64'h00000000_00000040;
  localparam logic [63:0]       icu_ris_reg_addr_offs_c        =  8; // ro: raw (sticky) pending, 1 bit/source
  localparam logic [63:0]       icu_ris_reg_rst_c              = '0;
  localparam logic [63:0]       icu_imsc_reg_addr_offs_c       = 16; // rw: per-source mask enable (1=enabled)
  localparam logic [63:0]       icu_imsc_reg_rst_c             = 64'h00000000_000000FF; // all sources enabled by default
  localparam logic [63:0]       icu_mis_reg_addr_offs_c        = 24; // ro: masked status = RIS & IMSC
  localparam logic [63:0]       icu_mis_reg_rst_c              = '0;
  localparam logic [63:0]       icu_icr_reg_addr_offs_c        = 32; // wo: write-1-to-clear (RIS)
  localparam logic [63:0]       icu_isr_reg_addr_offs_c        = 40; // wo: write-1-to-set (SW test/force, RIS)
  localparam logic [63:0]       icu_prio_reg_addr_offs_c       = 48; // rw: [31:0] = 8x4-bit priority, source i -> bits[4i+3:4i]
  // Reset priorities: GPIO0=7, UART0=6, QSPI0=5, spares/reserved=0 (higher = more urgent)
  localparam logic [63:0]       icu_prio_reg_rst_c             = 64'h00000000_00000567;
  localparam logic [63:0]       icu_irqid_reg_addr_offs_c      = 56; // ro: bit[3]=VALID, bits[2:0]=id of highest-prio pending&masked source
  localparam logic [63:0]       icu_ctrl_reg_addr_offs_c       = 64; // rw: bit[0]=GIE (global interrupt enable), reset=1
  localparam logic [63:0]       icu_ctrl_reg_rst_c             = 64'h00000000_00000001;

  //localparam logic [63:0]       dmem_id_reg_addr_offs_c        =  0;                       // unused (Verilator UNUSEDPARAM)
  //localparam logic [63:0]       dmem_id_reg_addr_rst_c         = 64'h00000000_00000011;    // unused (Verilator UNUSEDPARAM)

  //IRQ
  //localparam int       irq_total_num_c                =  8;  // unused (Verilator UNUSEDPARAM)
  localparam int       irq_total_num_ext_c            =  8;

endpackage

// ---------------------------------------------------------------------------
// CPU -- I-Cache interface
// Spec: 03_arch_memory_concept.tex, subsec. "Instruction Bus (CPU -- I-Cache)"
// ---------------------------------------------------------------------------
/* verilator lint_off UNUSEDSIGNAL */ // interface ports clk_i/rst_i and modport-restricted members not used by all consumers
interface as_icache_if (input logic clk_i,
                        input logic rst_i);
  logic [63:0] ic_addr;
  logic        ic_req;
  logic        ic_flush;
  logic        ic_stall;
  logic        ic_flush_done;
  logic        ic_err;
  logic [31:0] ic_rdata;
  logic        ic_rvalid;
  modport cpu  (output ic_addr, ic_req, ic_flush,
                input  ic_stall, ic_flush_done, ic_err,
                       ic_rdata, ic_rvalid);
  modport cache(input  ic_addr, ic_req, ic_flush,
                output ic_stall, ic_flush_done, ic_err,
                       ic_rdata, ic_rvalid);
endinterface
/* verilator lint_on UNUSEDSIGNAL */

// ---------------------------------------------------------------------------
// CPU -- D-Cache interface
// Spec: 03_arch_memory_concept.tex, subsec. "Data Bus (CPU -- D-Cache)"
// ---------------------------------------------------------------------------
/* verilator lint_off UNUSEDSIGNAL */
interface as_dcache_if (input logic clk_i,
                        input logic rst_i);
  logic [63:0] dc_addr;
  logic        dc_req;
  logic        dc_wr;
  logic [2:0]  dc_size;
  logic [63:0] dc_wdata;
  logic [7:0]  dc_wstrb;
  logic        dc_flush;
  logic        dc_stall;
  logic        dc_flush_done;
  logic        dc_err;
  logic [63:0] dc_rdata;
  logic        dc_rvalid;
  modport cpu  (output dc_addr, dc_req, dc_wr, dc_size,
                       dc_wdata, dc_wstrb, dc_flush,
                input  dc_stall, dc_flush_done, dc_err,
                       dc_rdata, dc_rvalid);
  modport cache(input  dc_addr, dc_req, dc_wr, dc_size,
                       dc_wdata, dc_wstrb, dc_flush,
                output dc_stall, dc_flush_done, dc_err,
                       dc_rdata, dc_rvalid);
endinterface
/* verilator lint_on UNUSEDSIGNAL */

// ---------------------------------------------------------------------------
// AXI4 cache memory bus (I/D-Cache <--> Memory Arbiter <--> QSPI data port)
// Spec: 03_arch_memory_concept.tex, subsec. "AXI4 Memory Bus"
//       Parameters: ADDR_W=32, DATA_W=64, ID_W=4
//       Channels used: AR, R (read-only for cache fills);
//                      AW, W, B present for completeness / D-Cache write-back
// ---------------------------------------------------------------------------
/* verilator lint_off UNUSEDSIGNAL */ // clk_i/rst_i structural ports; AW/W/B write-channel members unused (D-Cache is read-only in current SoC)
interface as_axi4_if #(
  parameter int ADDR_W = 32,
  parameter int DATA_W = 64,
  parameter int ID_W   = 4,
  parameter int STRB_W = DATA_W / 8
)(
  input logic clk_i,
  input logic rst_i
);
  // AR channel
  logic [ID_W-1:0]   arid;
  logic [ADDR_W-1:0] araddr;
  logic [7:0]        arlen;
  logic [2:0]        arsize;
  logic [1:0]        arburst;
  logic              arvalid;
  logic              arready;
  // R channel
  logic [ID_W-1:0]   rid;
  logic [DATA_W-1:0] rdata;
  logic [1:0]        rresp;
  logic              rlast;
  logic              rvalid;
  logic              rready;
  // AW channel
  logic [ID_W-1:0]   awid;
  logic [ADDR_W-1:0] awaddr;
  logic [7:0]        awlen;
  logic [2:0]        awsize;
  logic [1:0]        awburst;
  logic              awvalid;
  logic              awready;
  // W channel
  logic [DATA_W-1:0] wdata;
  logic [STRB_W-1:0] wstrb;
  logic              wlast;
  logic              wvalid;
  logic              wready;
  // B channel
  logic [ID_W-1:0]   bid;
  logic [1:0]        bresp;
  logic              bvalid;
  logic              bready;

  modport master (
    output arid, araddr, arlen, arsize, arburst, arvalid,
           rready,
           awid, awaddr, awlen, awsize, awburst, awvalid,
           wdata, wstrb, wlast, wvalid,
           bready,
    input  arready,
           rid, rdata, rresp, rlast, rvalid,
           awready,
           wready,
           bid, bresp, bvalid
  );
  modport slave (
    input  arid, araddr, arlen, arsize, arburst, arvalid,
           rready,
           awid, awaddr, awlen, awsize, awburst, awvalid,
           wdata, wstrb, wlast, wvalid,
           bready,
    output arready,
           rid, rdata, rresp, rlast, rvalid,
           awready,
           wready,
           bid, bresp, bvalid
  );
endinterface
/* verilator lint_on UNUSEDSIGNAL */

