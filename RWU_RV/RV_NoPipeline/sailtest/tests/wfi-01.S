// wfi-01.S -- WFI against Sail.
//  1. Interrupt pending and enabled in mie, mstatus.MIE = 0: WFI returns at
//     once, no trap, execution continues after WFI.
//  2. Same with the interrupt cleared again: mcause is unchanged.
//  3. mstatus.MIE = 1, an interrupt arrives while the hart waits in WFI:
//     WFI retires, the trap is taken with mepc = address after WFI and
//     mret continues there (SAILTEST_WFI_IRQ, model_test.h).
// WFI with nothing that can wake it would stall forever (allowed by the
// spec, not tested).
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
  RVTEST_CASE(1,"//check ISA:=regex(.*64.*); check ISA:=regex(.*I.*Zicsr.*); def rvtest_mtrap_routine=True; def TEST_CASE_1=True",wfi)
  LA(x31, sig_res)
  csrci mstatus, 8
  li    t0, 0x800
  csrw  mie, t0
  li    t0, 3
  csrw  mcause, t0

  // 1. pending + enabled in mie, MIE = 0
  RVMODEL_SET_MEXT_INT
  csrr  t2, mip;     SIGD(t2)
  wfi
  SIGDI(0x111)
  csrr  t2, mcause;  SIGD(t2)
  csrr  t2, mstatus; SIGD(t2)
  RVMODEL_CLR_MEXT_INT
  csrr  t2, mip;     SIGD(t2)

  // 3. wake-up by an interrupt during WFI, trap after WFI
  li    s0, 0x333
  SAILTEST_WFI_IRQ
wfi_ret:
  SIGD(s0)
  csrr  t2, mstatus; SIGD(t2)
  csrr  t2, mcause;  SIGD(t2)
  csrr  t2, mepc
  LA(t1, wfi_ret)
  sub   t2, t2, t1;  SIGD(t2)
  csrci mstatus, 8
  csrw  mie, zero
  csrr  t2, mip;     SIGD(t2)
#endif
RVTEST_CODE_END
RVMODEL_HALT
RVTEST_DATA_BEGIN
.align 4
RVTEST_DATA_END
RVMODEL_DATA_BEGIN
SAILTEST_SIG_AREA(32)
RVMODEL_DATA_END
