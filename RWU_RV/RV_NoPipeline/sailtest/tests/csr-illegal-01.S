// csr-illegal-01.S -- CSR accesses and SYSTEM encodings that must raise
// an illegal-instruction exception (or must not), against Sail.
// Each access is recorded by the arch_test.h trap handler (mcause, mepc
// offset, mtval = instruction). The handler resumes at mepc + 8 (padding
// rule of arch_test.h), hence the nop after each access.
// t2 is preset to a marker, so a non-trapping read shows its value.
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
  RVTEST_CASE(1,"//check ISA:=regex(.*64.*); check ISA:=regex(.*I.*Zicsr.*); def rvtest_mtrap_routine=True; def TEST_CASE_1=True",csr_illegal)
  LA(x31, sig_res)
  li    t0, 1

#define TRY(...) li t2, 0x5a; __VA_ARGS__; nop; SIGD(t2)

  // writes to read-only CSRs (csr[11:10] = 11)
  TRY(csrw   mvendorid, t0)
  TRY(csrrs  t2, mhartid, t0)
  TRY(csrrwi t2, mimpid, 0)
  TRY(csrrsi t2, marchid, 1)
  TRY(csrw   cycle, t0)
  TRY(csrrc  t2, instret, t0)
  // read-only CSRs read with rs1 = x0 / uimm = 0: legal
  TRY(csrrc  t2, mconfigptr, x0)
  TRY(csrrci x0, cycle, 0)
  // misa is WARL: write is ignored, no trap
  TRY(csrrw  t2, misa, zero)
  // CSRs that do not exist in an M-only RV64I_Zicsr hart without CLINT
  TRY(csrr   t2, satp)
  TRY(csrr   t2, sstatus)
  TRY(csrr   t2, medeleg)
  TRY(csrr   t2, mideleg)
  TRY(csrr   t2, mcounteren)
  TRY(csrr   t2, menvcfg)
  TRY(csrr   t2, 0x7c0)
  TRY(csrr   t2, 0x800)
  // no Zihpm, PMP with 0 entries: Sail and DUT both trap
  TRY(csrr   t2, hpmcounter3)
  TRY(csrr   t2, pmpcfg0)
  TRY(csrr   t2, pmpaddr0)
  TRY(csrr   t2, mstatush)
  TRY(csrr   t2, mseccfg)
  TRY(csrr   t2, tselect)
  // SYSTEM encodings: reserved funct3 = 100, unknown funct3 = 000 forms
  TRY(.word 0x00004073)
  TRY(.word 0x00300073)
  TRY(.word 0x10200073)
  TRY(.word 0x7b200073)
  TRY(.word 0x105000f3)
#endif
RVTEST_CODE_END
RVMODEL_HALT
RVTEST_DATA_BEGIN
.align 4
RVTEST_DATA_END
RVMODEL_DATA_BEGIN
SAILTEST_SIG_AREA(40)
RVMODEL_DATA_END
