// cc_instr_decode_tb.sv
`timescale 1ns/1ps
/*
cc_instr_decode_tb - exhaustive block test of as_instr_decode (shared by
Variant A and B) against an instruction table written from the RISC-V
RV64I/Zicsr/Zifencei base encoding, independent of the RTL structure.

All 2^17 combinations of opcode (7 bit), func3 (3 bit) and func7 (7 bit)
are applied. For a legal instruction every output is compared with the
table; for every other encoding the decoder must set trap_illegal_instr_o
and must have no effect: no register write, no D-Mem read or write, no
branch, no jump.

SYSTEM (opcode 0x73) is legal here for every func3/func7: ECALL, EBREAK,
MRET, WFI and the CSR address are decoded by cc_trap_csr (own block test).

Run: cmake -S . -B build && cmake --build build --target simulate
*/

import as_pack::*;

module cc_instr_decode_tb;

  typedef struct packed {
    logic        legal;
    result_src_t res;
    logic        dwr, drd, srcb, regwr, jump;
    mux_a_t      srca;
    imm_src_t    imm;
    alu_op_t     alu;
    br_op_t      br;
  } exp_t;

  logic [6:0]  op_s;
  logic [2:0]  f3_s;
  logic [6:0]  f7_s;
  result_src_t res_s;
  logic        dwr_s, drd_s, srcb_s, regwr_s, jump_s, trap_s;
  mux_a_t      srca_s;
  imm_src_t    imm_s;
  alu_op_t     alu_s;
  br_op_t      br_s;
  // Initialised here: Verilator 5.049 lost the counters when they were set
  // to 0 at the start of the initial block below (read back as 0 at the end).
  int          pass_cnt_s = 0, fail_cnt_s = 0, n_legal_s = 0;

  as_instr_decode DUT (
    .instr_opcode_i(op_s), .instr_func3_i(f3_s), .instr_func7_i(f7_s),
    .take_i(1'b0),
    .mux_resultSrc_o(res_s), .en_dMemWr_o(dwr_s), .en_dMemRd_o(drd_s),
    .mux_aluSrcB_o(srcb_s), .mux_aluSrcA_o(srca_s), .en_regWr_o(regwr_s),
    .mux_jump_o(jump_s), .sel_immSrc_o(imm_s), .alu_op_o(alu_s),
    .br_op_o(br_s), .trap_illegal_instr_o(trap_s));

  function automatic exp_t base();
    exp_t e;
    e.legal = 1'b0; e.res = RES_ALU; e.dwr = 1'b0; e.drd = 1'b0; e.srcb = 1'b0;
    e.regwr = 1'b0; e.jump = 1'b0; e.srca = SRC_REGA; e.imm = IMM_NONE;
    e.alu = ALU_ADD; e.br = BR_NONE;
    return e;
  endfunction

  // Reference table, one entry per RV64I instruction.
  function automatic exp_t ref_decode(input logic [6:0] op, input logic [2:0] f3, input logic [6:0] f7);
    exp_t e;
    e = base();
    case (op)
      7'b0110111: begin e.legal = 1; e.regwr = 1; e.imm = IMM_U; e.srca = SRC_ZERO; e.srcb = 1; end // LUI
      7'b0010111: begin e.legal = 1; e.regwr = 1; e.imm = IMM_U; e.srca = SRC_PC;   e.srcb = 1; end // AUIPC
      7'b1101111: begin e.legal = 1; e.regwr = 1; e.imm = IMM_J; e.res = RES_PC4; e.br = BR_ALWAYS; end // JAL
      7'b1100111: if (f3 == 3'b000)                                                                  // JALR
                  begin e.legal = 1; e.regwr = 1; e.imm = IMM_I; e.res = RES_PC4; e.br = BR_ALWAYS; e.jump = 1; end
      7'b1100011: begin                                                                              // branches
                    e.imm = IMM_B;
                    case (f3)
                      3'b000: begin e.legal = 1; e.br = BR_EQ;  end
                      3'b001: begin e.legal = 1; e.br = BR_NE;  end
                      3'b100: begin e.legal = 1; e.br = BR_LT;  end
                      3'b101: begin e.legal = 1; e.br = BR_GE;  end
                      3'b110: begin e.legal = 1; e.br = BR_LTU; end
                      3'b111: begin e.legal = 1; e.br = BR_GEU; end
                      default: ;
                    endcase
                  end
      7'b0000011: if (f3 != 3'b111)                                                                  // LB..LWU, LD
                  begin e.legal = 1; e.regwr = 1; e.drd = 1; e.srcb = 1; e.imm = IMM_I; e.res = RES_MEM; end
      7'b0100011: if (f3[2] == 1'b0)                                                                 // SB..SD
                  begin e.legal = 1; e.dwr = 1; e.srcb = 1; e.imm = IMM_S; end
      7'b0010011: begin                                                                              // OP-IMM
                    e.regwr = 1; e.srcb = 1; e.imm = IMM_I;
                    case (f3)
                      3'b000: begin e.legal = 1; e.alu = ALU_ADD;  end // ADDI
                      3'b010: begin e.legal = 1; e.alu = ALU_SLT;  end // SLTI
                      3'b011: begin e.legal = 1; e.alu = ALU_SLTU; end // SLTIU
                      3'b100: begin e.legal = 1; e.alu = ALU_XOR;  end // XORI
                      3'b110: begin e.legal = 1; e.alu = ALU_OR;   end // ORI
                      3'b111: begin e.legal = 1; e.alu = ALU_AND;  end // ANDI
                      3'b001: if (f7[6:1] == 6'b000000) begin e.legal = 1; e.alu = ALU_SLL; end // SLLI
                      3'b101: if (f7[6:1] == 6'b000000) begin e.legal = 1; e.alu = ALU_SRL; end // SRLI
                              else if (f7[6:1] == 6'b010000) begin e.legal = 1; e.alu = ALU_SRA; end // SRAI
                      default: ;
                    endcase
                  end
      7'b0011011: begin                                                                              // OP-IMM-32
                    e.regwr = 1; e.srcb = 1; e.imm = IMM_I;
                    case (f3)
                      3'b000: begin e.legal = 1; e.alu = ALU_ADDW; end // ADDIW
                      3'b001: if (f7 == 7'b0000000) begin e.legal = 1; e.alu = ALU_SLLW; end // SLLIW
                      3'b101: if (f7 == 7'b0000000) begin e.legal = 1; e.alu = ALU_SRLW; end // SRLIW
                              else if (f7 == 7'b0100000) begin e.legal = 1; e.alu = ALU_SRAW; end // SRAIW
                      default: ;
                    endcase
                  end
      7'b0110011: begin                                                                              // OP
                    e.regwr = 1;
                    if (f7 == 7'b0000000)
                    begin
                      e.legal = 1;
                      case (f3)
                        3'b000: e.alu = ALU_ADD;
                        3'b001: e.alu = ALU_SLL;
                        3'b010: e.alu = ALU_SLT;
                        3'b011: e.alu = ALU_SLTU;
                        3'b100: e.alu = ALU_XOR;
                        3'b101: e.alu = ALU_SRL;
                        3'b110: e.alu = ALU_OR;
                        default: e.alu = ALU_AND;
                      endcase
                    end
                    else if (f7 == 7'b0100000 && f3 == 3'b000) begin e.legal = 1; e.alu = ALU_SUB; end
                    else if (f7 == 7'b0100000 && f3 == 3'b101) begin e.legal = 1; e.alu = ALU_SRA; end
                  end
      7'b0111011: begin                                                                              // OP-32
                    e.regwr = 1;
                    if      (f7 == 7'b0000000 && f3 == 3'b000) begin e.legal = 1; e.alu = ALU_ADDW; end
                    else if (f7 == 7'b0100000 && f3 == 3'b000) begin e.legal = 1; e.alu = ALU_SUBW; end
                    else if (f7 == 7'b0000000 && f3 == 3'b001) begin e.legal = 1; e.alu = ALU_SLLW; end
                    else if (f7 == 7'b0000000 && f3 == 3'b101) begin e.legal = 1; e.alu = ALU_SRLW; end
                    else if (f7 == 7'b0100000 && f3 == 3'b101) begin e.legal = 1; e.alu = ALU_SRAW; end
                  end
      7'b0001111: if (f3 == 3'b000 || f3 == 3'b001) e.legal = 1;                                     // FENCE, FENCE.I
      7'b1110011: begin e.legal = 1; e.res = RES_CSR; e.regwr = (f3 != 3'b000); end                // SYSTEM
      default: ;
    endcase
    return e;
  endfunction

  task automatic fail(input string what, input exp_t e);
    fail_cnt_s = fail_cnt_s + 1;
    if (fail_cnt_s <= 20)
      $display("FAIL op=%07b f3=%03b f7=%07b: %s (legal=%0d trap=%0d regwr=%0d/%0d dwr=%0d/%0d drd=%0d/%0d br=%s/%s alu=%s/%s imm=%s/%s res=%s/%s srca=%s/%s srcb=%0d/%0d jump=%0d/%0d)",
               op_s, f3_s, f7_s, what, e.legal, trap_s, regwr_s, e.regwr, dwr_s, e.dwr, drd_s, e.drd,
               br_s.name(), e.br.name(), alu_s.name(), e.alu.name(), imm_s.name(), e.imm.name(),
               res_s.name(), e.res.name(), srca_s.name(), e.srca.name(), srcb_s, e.srcb, jump_s, e.jump);
  endtask

  task automatic check_one();
    exp_t e;
    e = ref_decode(op_s, f3_s, f7_s);
    if (e.legal)
    begin
      n_legal_s = n_legal_s + 1;
      if (trap_s !== 1'b0 || regwr_s !== e.regwr || dwr_s !== e.dwr || drd_s !== e.drd ||
          br_s !== e.br || jump_s !== e.jump || alu_s !== e.alu || imm_s !== e.imm ||
          res_s !== e.res || srca_s !== e.srca || srcb_s !== e.srcb)
        fail("legal instruction decoded wrongly", e);
      else
        pass_cnt_s = pass_cnt_s + 1;
    end
    else
    begin
      if (trap_s !== 1'b1 || regwr_s !== 1'b0 || dwr_s !== 1'b0 || drd_s !== 1'b0 ||
          br_s !== BR_NONE || jump_s !== 1'b0)
        fail("illegal encoding not trapped or not inert", e);
      else
        pass_cnt_s = pass_cnt_s + 1;
    end
  endtask

  initial
  begin
    for (int op = 0; op < 128; op++)
      for (int f3 = 0; f3 < 8; f3++)
        for (int f7 = 0; f7 < 128; f7++)
        begin
          op_s = 7'(op); f3_s = 3'(f3); f7_s = 7'(f7);
          #1;
          check_one();
        end

    $display("%0d legal and %0d illegal encodings checked", n_legal_s, 131072 - n_legal_s);
    $display("==================================================");
    $display("cc_instr_decode_tb: %0d PASS, %0d FAIL", pass_cnt_s, fail_cnt_s);
    if (fail_cnt_s == 0 && pass_cnt_s == 131072) $display("RESULT: ALL TESTS PASSED");
    else                                         $display("RESULT: TESTS FAILED");
    $display("==================================================");
    $finish;
  end

endmodule : cc_instr_decode_tb
