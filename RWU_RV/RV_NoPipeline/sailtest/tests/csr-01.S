// csr-01.S -- machine-mode CSRs of RV_NoPipeline against Sail:
// read/write/set/clear forms, WARL fields, read-only IDs, counters.
// No trap is expected; one would show up in the trap signature.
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
  RVTEST_CASE(1,"//check ISA:=regex(.*64.*); check ISA:=regex(.*I.*Zicsr.*); def rvtest_mtrap_routine=True; def TEST_CASE_1=True",csr)
  LA(x31, sig_res)

  // mscratch: all six instruction forms (the handler of arch_test.h owns
  // mscratch, so it is restored before anything can trap)
  csrr  s0, mscratch
  LI(t0, 0x0123456789abcdef)
  csrrw t1, mscratch, t0
  csrr  t2, mscratch;       SIGD(t2)
  LI(t0, 0xff00ff00ff00ff00)
  csrrs t1, mscratch, t0;   SIGD(t1)
  csrr  t2, mscratch;       SIGD(t2)
  LI(t0, 0x00ff00ff00ff00ff)
  csrrc t1, mscratch, t0;   SIGD(t1)
  csrr  t2, mscratch;       SIGD(t2)
  csrrwi t1, mscratch, 0x15; SIGD(t1)
  csrrsi t1, mscratch, 0x0a; SIGD(t1)
  csrrci t1, mscratch, 0x11; SIGD(t1)
  csrr  t2, mscratch;       SIGD(t2)
  csrw  mscratch, s0

  // mtvec: direct, vectored, all ones; reserved MODE 2/3 (WARL: Sail
  // keeps the old value, the DUT clears MODE[1]) -> only MODE < 2 checked
  csrr  s0, mtvec
  LI(t0, 0x12345678);  csrw mtvec, t0; csrr t2, mtvec; SIGD(t2)
  LI(t0, 0x12345679);  csrw mtvec, t0; csrr t2, mtvec; SIGD(t2)
  LI(t0, 0x1234567a);  csrw mtvec, t0; csrr t2, mtvec; andi t2, t2, 2; SIGD(t2)
  LI(t0, 0x1234567b);  csrw mtvec, t0; csrr t2, mtvec; andi t2, t2, 2; SIGD(t2)
  li    t0, -1;        csrw mtvec, t0; csrr t2, mtvec; SIGD(t2)
  csrw  mtvec, s0

  // mepc (IALIGN = 32), mtval, mcause (legal values only, WLRL)
  li    t0, -1;              csrw mepc, t0;   csrr t2, mepc;   SIGD(t2)
  LI(t0, 0x0000000080001006); csrw mepc, t0;  csrr t2, mepc;   SIGD(t2)
  LI(t0, 0xa5a5a5a55a5a5a5a); csrw mtval, t0; csrr t2, mtval;  SIGD(t2)
  LI(t0, 0x800000000000000b); csrw mcause, t0; csrr t2, mcause; SIGD(t2)
  LI(t0, 0x8000000000000007); csrw mcause, t0; csrr t2, mcause; SIGD(t2)
  li    t0, 2;               csrw mcause, t0; csrr t2, mcause; SIGD(t2)
  li    t0, 11;              csrw mcause, t0; csrr t2, mcause; SIGD(t2)

  // mie: writable bits; mip: read-only for software here
  li    t0, -1;  csrrw t1, mie, t0; SIGD(t1)
  csrr  t2, mie; SIGD(t2)
  csrw  mie, zero
  csrr  t2, mip; SIGD(t2)
  li    t0, -1;  csrrw t1, mip, t0; SIGD(t1)
  csrr  t2, mip; SIGD(t2)

  // mstatus: only MIE/MPIE writable, MPP = M (mie = 0, so MIE is harmless).
  // The reset value is not compared: Sail resets MPP to 0, which is not a
  // legal value for an M-only hart.
  csrr  s0, mstatus
  li    t0, -1;  csrw mstatus, t0; csrr t2, mstatus; SIGD(t2)
  csrw  mstatus, zero;             csrr t2, mstatus; SIGD(t2)
  csrsi mstatus, 8;                csrr t2, mstatus; SIGD(t2)
  csrw  mstatus, s0

  // misa (WARL, writes ignored), ID registers
  csrr  t2, misa;      SIGD(t2)
  csrw  misa, zero
  csrr  t2, misa;      SIGD(t2)
  csrr  t2, mvendorid; SIGD(t2)
  csrr  t2, marchid;   SIGD(t2)
  csrr  t2, mimpid;    SIGD(t2)
  csrr  t2, mhartid;   SIGD(t2)
  csrr  t2, mconfigptr; SIGD(t2)
  csrrs  t2, mhartid, x0;  SIGD(t2)
  csrrsi t2, mvendorid, 0; SIGD(t2)
  csrrci t2, marchid, 0;   SIGD(t2)

  // minstret: counts retired instructions; an explicit write wins over
  // the increment of the writing instruction
  csrr  t0, minstret
  nop
  nop
  nop
  csrr  t1, minstret
  sub   t2, t1, t0;   SIGD(t2)
  csrr  t0, instret
  csrr  t1, minstret
  sub   t2, t1, t0;   SIGD(t2)
  li    t0, 100
  csrw  minstret, t0
  csrr  t2, minstret; SIGD(t2)
  csrr  t2, instret;  SIGD(t2)

  // hpm counters/events: present, read-only zero (privileged spec)
  li    t0, -1
  csrrw t1, mhpmcounter3, t0;  SIGD(t1)
  csrr  t2, mhpmcounter3;      SIGD(t2)
  csrrw t1, mhpmcounter31, t0; SIGD(t1)
  csrrw t1, mhpmevent3, t0;    SIGD(t1)
  csrr  t2, mhpmevent3;        SIGD(t2)
  csrrw t1, mhpmevent31, t0;   SIGD(t1)

  // mcountinhibit: CY and IR writable, stop mcycle / minstret. Bits 3..31
  // (hpm counters, read-only zero) are WARL: Sail keeps them writable, the
  // DUT reads 0 -> only bits 2..0 are compared.
  li    t0, -1
  csrrw t1, mcountinhibit, t0; SIGD(t1)
  csrr  t2, mcountinhibit;     andi t2, t2, 7; SIGD(t2)
  csrr  t0, minstret
  nop
  nop
  csrr  t1, minstret
  sub   t2, t1, t0;            SIGD(t2)
  csrr  t0, mcycle
  nop
  csrr  t1, mcycle
  sub   t2, t1, t0;            SIGD(t2)
  csrci mcountinhibit, 1
  csrr  t2, mcountinhibit;     andi t2, t2, 7; SIGD(t2)
  csrr  t0, mcycle
  nop
  csrr  t1, mcycle
  sltu  t2, t0, t1;            SIGD(t2)
  csrw  mcountinhibit, zero
  csrr  t0, minstret
  nop
  csrr  t1, minstret
  sub   t2, t1, t0;            SIGD(t2)

  // mcycle: the count depends on the core (CPI), so only check that it
  // runs, that a write takes effect and that cycle mirrors it
  csrw  mcycle, zero
  csrr  t0, mcycle
  sltiu t2, t0, 64;  SIGD(t2)
  csrr  t1, mcycle
  sltu  t2, t0, t1;  SIGD(t2)
  csrr  t0, mcycle
  csrr  t1, cycle
  sub   t2, t1, t0
  sltiu t2, t2, 16;  SIGD(t2)
  sltu  t2, t0, t1;  SIGD(t2)
#endif
RVTEST_CODE_END
RVMODEL_HALT
RVTEST_DATA_BEGIN
.align 4
RVTEST_DATA_END
RVMODEL_DATA_BEGIN
SAILTEST_SIG_AREA(100)
RVMODEL_DATA_END
