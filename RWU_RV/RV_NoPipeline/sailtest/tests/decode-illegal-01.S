// decode-illegal-01.S -- encodings outside RV64I_Zicsr_Zifencei that must
// raise an illegal-instruction exception, and legal ones next to them that
// must not, against Sail.
// Each trap is recorded by the arch_test.h trap handler (mcause, mepc
// offset, mtval = instruction). The handler resumes at mepc + 8, hence the
// nop after each instruction. t2 is preset to a marker; a legal instruction
// that writes t2 shows its result instead.
// All tested instructions write t2 (rd = x7) and read t0/t1 (x5/x6).
#include "model_test.h"
#include "arch_test.h"
#include "sailtest.h"
RVTEST_ISA("RV64I_Zicsr")
.section .text.init
.globl rvtest_entry_point
rvtest_entry_point:
RVMODEL_BOOT
RVTEST_CODE_BEGIN
#ifdef TEST_CASE_1
  RVTEST_CASE(1,"//check ISA:=regex(.*64.*); check ISA:=regex(.*I.*Zicsr.*); def rvtest_mtrap_routine=True; def TEST_CASE_1=True",decode_illegal)
  LA(x31, sig_res)
  li    t0, 0x1234
  li    t1, 3

#define TRY(...) li t2, 0x5a; __VA_ARGS__; nop; SIGD(t2)

  // OP (0x33), rd = t2, rs1 = t0, rs2 = t1: func7 other than 0000000 /
  // 0100000 (ADD/SUB, SRL/SRA) is reserved, M extension func7 = 0000001
  TRY(.word 0x006283b3)   // add  t2, t0, t1           legal
  TRY(.word 0x406283b3)   // sub  t2, t0, t1           legal
  TRY(.word 0x026283b3)   // mul  t2, t0, t1           illegal (M)
  TRY(.word 0x0262c3b3)   // div  t2, t0, t1           illegal (M)
  TRY(.word 0x0262f3b3)   // remu t2, t0, t1           illegal (M)
  TRY(.word 0x4062f3b3)   // and, func7 = 0100000      illegal
  TRY(.word 0x406293b3)   // sll, func7 = 0100000      illegal
  TRY(.word 0x4062d3b3)   // sra  t2, t0, t1           legal
  TRY(.word 0x8062d3b3)   // srl, func7 = 1000000      illegal
  TRY(.word 0x0062a3b3)   // slt  t2, t0, t1           legal
  TRY(.word 0x2062b3b3)   // sltu, func7 = 0010000     illegal
  // OP-32 (0x3b)
  TRY(.word 0x006283bb)   // addw t2, t0, t1           legal
  TRY(.word 0x026283bb)   // mulw                      illegal (M)
  TRY(.word 0x406293bb)   // sllw, func7 = 0100000     illegal
  TRY(.word 0x0262d3bb)   // divuw                     illegal (M)
  TRY(.word 0x4062d3bb)   // sraw t2, t0, t1           legal
  // OP-IMM (0x13): RV64 shamt is 6 bit, imm[11:6] = 000000 / 010000
  TRY(.word 0x03f29393)   // slli t2, t0, 63           legal
  TRY(.word 0x04029393)   // slli, imm[11:6] = 000001  illegal
  TRY(.word 0x40029393)   // slli, imm[11:6] = 010000  illegal
  TRY(.word 0x43f2d393)   // srai t2, t0, 63           legal
  TRY(.word 0x0202d393)   // srli t2, t0, 32           legal
  TRY(.word 0x8012d393)   // srli, imm[11:6] = 100000  illegal
  TRY(.word 0x4412d393)   // srai, imm[11:6] = 010001  illegal
  // OP-IMM-32 (0x1b): shamt is 5 bit, imm[11:5] = 0000000 / 0100000
  TRY(.word 0x01f2939b)   // slliw t2, t0, 31          legal
  TRY(.word 0x0202939b)   // slliw, shamt[5] = 1       illegal
  TRY(.word 0x0202d39b)   // srliw, shamt[5] = 1       illegal
  TRY(.word 0x41f2d39b)   // sraiw t2, t0, 31          legal
  TRY(.word 0x4202d39b)   // sraiw, shamt[5] = 1       illegal
  TRY(.word 0x0012939b)   // slliw t2, t0, 1           legal
  // JALR with func3 != 000
  TRY(.word 0x000293e7)   // jalr, func3 = 001         illegal
  // MISC-MEM (0x0f): FENCE, FENCE.I legal (Zifencei), func3 010..111 reserved
  TRY(fence)
  TRY(.word 0x0000100f)   // fence.i                   legal (Zifencei)
  TRY(.word 0x0000200f)   // func3 = 010               illegal
  TRY(.word 0x0000700f)   // func3 = 111               illegal
#endif
RVTEST_CODE_END
RVMODEL_HALT
RVTEST_DATA_BEGIN
.align 4
RVTEST_DATA_END
RVMODEL_DATA_BEGIN
SAILTEST_SIG_AREA(40)
RVMODEL_DATA_END
