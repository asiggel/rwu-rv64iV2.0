// irq-01.S -- machine external interrupt against Sail.
//  1. pending, MEIE = 1, MIE = 0: no trap; mip.MEIP = 1
//  2. MIE := 1 (csrsi): trap before the next instruction, mepc = next
//     instruction, mcause = 0x8...0b, MPIE/MIE handling, mret
//  3. pending, MIE = 1, MEIE = 0: no trap; csrs mie: trap after it
//  4. MIE enabled by mret (MPIE = 1): trap at the mret target
//  (steps 4 and 5 set mie.MEIE again: the arch_test.h handler clears the
//  mie bit of the interrupt it served)
//  5. vectored mtvec: the interrupt goes to base + 4*11, an exception
//     (ecall) to base
//  6. ecall while an interrupt is pending but disabled: only the exception
// Register use: x28 = handler of arch_test.h, x29 = vector entry marker.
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
  RVTEST_CASE(1,"//check ISA:=regex(.*64.*); check ISA:=regex(.*I.*Zicsr.*); def rvtest_mtrap_routine=True; def TEST_CASE_1=True",irq)
  LA(x31, sig_res)
  csrci mstatus, 8
  li    t0, 0x800
  csrw  mie, t0

  // 1.
  RVMODEL_SET_MEXT_INT
  csrr  t2, mip;      SIGD(t2)
  csrr  t2, mstatus;  SIGD(t2)
  // 2.
  csrsi mstatus, 8
irq2_ret:
  csrr  t2, mstatus;  SIGD(t2)
  csrr  t2, mcause;   SIGD(t2)
  csrr  t2, mepc
  LA(t1, irq2_ret)
  sub   t2, t2, t1;   SIGD(t2)
  csrr  t2, mip;      SIGD(t2)
  csrci mstatus, 8

  // 3.
  csrw  mie, zero
  RVMODEL_SET_MEXT_INT
  csrsi mstatus, 8
  nop
  csrr  t2, mip;      SIGD(t2)
  li    t0, 0x800
  csrs  mie, t0
irq3_ret:
  csrr  t2, mepc
  LA(t1, irq3_ret)
  sub   t2, t2, t1;   SIGD(t2)
  csrci mstatus, 8

  // 4.
  // The arch_test.h handler clears the mie bit of the interrupt it served.
  li    t0, 0x800
  csrs  mie, t0
  RVMODEL_SET_MEXT_INT
  LA(t0, irq4_tgt)
  csrw  mepc, t0
  li    t0, 0x80
  csrs  mstatus, t0
  mret
  SIGDI(0xbad)
irq4_tgt:
  // The interrupt must come before the first nop; a core that takes it
  // later records mepc = irq4_tgt + 4, + 8, ...
  nop
  nop
  nop
  nop
  csrr  t2, mepc
  LA(t1, irq4_tgt)
  sub   t2, t2, t1;   SIGD(t2)
  csrr  t2, mstatus;  SIGD(t2)
  csrci mstatus, 8

  // 5. vectored mode
  csrr  x28, mtvec
  LA(t0, vec_tbl)
  ori   t0, t0, 1
  csrw  mtvec, t0
  li    x29, 0
  ecall
  nop                 // the handler resumes at mepc + 8
  SIGD(x29)
  li    x29, 0
  li    t0, 0x800
  csrs  mie, t0
  RVMODEL_SET_MEXT_INT
  csrsi mstatus, 8
  nop
  SIGD(x29)
  csrci mstatus, 8
  csrw  mtvec, x28

  // 6.
  RVMODEL_SET_MEXT_INT
  li    x29, 0
  ecall
  nop                 // the handler resumes at mepc + 8
  csrr  t2, mcause;   SIGD(t2)
  csrr  t2, mip;      SIGD(t2)
  RVMODEL_CLR_MEXT_INT
  csrw  mie, zero
  j     irq_done

  .align 6
vec_tbl:
  .option push
  .option norvc
  .irp n,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15
  j     vec_\n
  .endr
  .option pop
  // x29 = entry number, then on to the handler of arch_test.h
  .irp n,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15
vec_\n:
  li    x29, 0x100 + \n
  jr    x28
  .endr
irq_done:
#endif
RVTEST_CODE_END
RVMODEL_HALT
RVTEST_DATA_BEGIN
.align 4
RVTEST_DATA_END
RVMODEL_DATA_BEGIN
SAILTEST_SIG_AREA(40)
RVMODEL_DATA_END
