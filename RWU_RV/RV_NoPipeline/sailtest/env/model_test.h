// model_test.h -- riscv-arch-test target macros for RV_NoPipeline (Variant A)
//
// Harvard: code in the I-Mem from 0x0, data, signature and tohost in the
// D-Mem window from 0x200000 (link.ld). The tests are larger than the chip
// memories (up to 1.2 MB code), so the DUT is built with the simulation
// define ARCHTEST_MEM (as_pack.sv: I-Mem 2 MiB, D-Mem window 4 MiB); the
// CPU is unchanged. The reference model (Sail) sees one flat memory with
// the same addresses.
//
// Every test is compiled twice: for the DUT and with -DSAILTEST_SAIL for
// Sail. Only the interrupt macros differ (DUT: ICU0 registers, Sail: its
// simple interrupt generator); they are padded to a fixed length, so both
// ELF files have the same addresses and the signatures can be compared.
//
// Halt: a store to tohost. The testbench (tb_rv64i_sailtest.sv) watches the
// data bus for it and dumps the signature; Sail stops on the same store.
#ifndef _COMPLIANCE_MODEL_H
#define _COMPLIANCE_MODEL_H

#define RVMODEL_DATA_SECTION                                            \
        .pushsection .tohost,"aw",@progbits;                            \
        .align 8; .global tohost; tohost: .dword 0;                     \
        .align 8; .global fromhost; fromhost: .dword 0;                 \
        .popsection;                                                    \
        .align 8; .global begin_regstate; begin_regstate:               \
        .word 128;                                                      \
        .align 8; .global end_regstate; end_regstate:                   \
        .word 4;

#define RVMODEL_HALT                                                    \
  li x1, 1;                                                             \
1:                                                                      \
  sw x1, tohost, t2;                                                    \
  j 1b;

#define RVMODEL_DATA_BEGIN                                              \
  RVMODEL_DATA_SECTION                                                  \
  .align 4;                                                             \
  .global begin_signature; begin_signature:

#define RVMODEL_DATA_END                                                \
  .align 4;                                                             \
  .global end_signature; end_signature:

#define RVMODEL_IO_INIT
#define RVMODEL_IO_WRITE_STR(_R, _STR)
#define RVMODEL_IO_CHECK()
#define RVMODEL_IO_ASSERT_GPR_EQ(_S, _R, _I)
#define RVMODEL_IO_ASSERT_SFPR_EQ(_F, _R, _I)
#define RVMODEL_IO_ASSERT_DFPR_EQ(_D, _R, _I)

// ---- Interrupts --------------------------------------------------------
// No CLINT in Variant A: software and timer interrupts cannot be raised.
// The machine external interrupt is raised and cleared by software:
//   DUT : ICU0 (0x1_0000_0800) ISR / ICR; RVMODEL_BOOT sets IMSC[0] (GPIO0
//         source, used as software-forced source) and CTRL.GIE
//   Sail: simple interrupt generator at SAIL_SIG_BASE, register platform
// SET and CLR wait until mip.MEIP shows the new state: on the DUT the
// interrupt reaches mip through the ICU and a 2-FF synchronizer, on Sail at
// once. Raise only with mstatus.MIE = 0 or mie.MEIE = 0, otherwise the trap
// PC would depend on that latency. The macros clobber x7 and x9 (T2/T4 of
// arch_test.h, saved by its trap handler; T1/T3 must survive
// RVMODEL_CLR_MEXT_INT).
#define UART0_BASE      0x100000600
#define ICU0_BASE       0x100000800
#define SAIL_SIG_BASE   0x500000
#define SAIL_SIG_MEI    0x800
#define SAIL_CLINT_BASE 0x600000
#define SAILTEST_BLK    128

// Pads a target-dependent block to _N bytes: a jump over the padding, then
// .org (branches are variable-size fragments in GAS, so the size is only
// known after relaxation; .org fails if the block is too long).
#define SAILTEST_BLOCK_BEGIN  .option push; .option norvc; .option norelax; 801:
#define SAILTEST_BLOCK_END(_N)                                          \
  j 803f;                                                               \
  .org 801b + (_N);                                                     \
803:                                                                    \
  .option pop

// Same, but the last instruction _LAST sits at the fixed address
// block + _N - 4, so the trap PC (mepc) is the same on DUT and Sail.
#define SAILTEST_BLOCK_END_LAST(_N, _LAST)                              \
  j 804f;                                                               \
  .org 801b + (_N) - 4;                                                 \
804:                                                                    \
  _LAST;                                                                \
  .option pop

#define SAILTEST_WAIT_MEIP(_VAL)                                        \
802:                                                                    \
  csrr x7, mip;                                                         \
  srli x7, x7, 11;                                                      \
  andi x7, x7, 1;                                                       \
  .if (_VAL);                                                           \
  beqz x7, 802b;                                                        \
  .else;                                                                \
  bnez x7, 802b;                                                        \
  .endif

// SAILTEST_WFI_IRQ: mstatus.MIE := 1 and wait in WFI until an interrupt
// arrives that was NOT pending when WFI started (needs mie.MEIE = 1 and
// mstatus.MIE = 0 before). The trap is taken with mepc = end of the block.
//   DUT : UART0 sends two bytes (CLKDIV = 1, 160 cycles per byte); the
//         TX FIFO runs empty while the CPU sits in WFI -> tx_ready -> ICU0
//         source 1 -> MEIP wakes WFI, the interrupt is taken after it.
//   Sail: cannot model a delayed source; MEI is raised first and the trap
//         follows the csrsi that sets mstatus.MIE at the same address.

#define SAILTEST_SET_MIE  csrsi mstatus, 8

#ifdef SAILTEST_SAIL

// Sail needs a CLINT for Zicntr (time); mtimecmp = all ones keeps MTIP 0.
#define RVMODEL_BOOT                                                    \
  SAILTEST_BLOCK_BEGIN                                                  \
  li   x7, SAIL_CLINT_BASE + 0x4000;                                    \
  li   x9, -1;                                                          \
  sd   x9, 0(x7);                                                       \
  SAILTEST_BLOCK_END(SAILTEST_BLK)

#define RVMODEL_SET_MEXT_INT                                            \
  SAILTEST_BLOCK_BEGIN                                                  \
  li   x7, SAIL_SIG_BASE + 4;                                           \
  li   x9, 0x80000000 | SAIL_SIG_MEI;                                   \
  sw   x9, 0(x7);                                                       \
  SAILTEST_WAIT_MEIP(1);                                                \
  SAILTEST_BLOCK_END(SAILTEST_BLK)

#define RVMODEL_CLR_MEXT_INT                                            \
  SAILTEST_BLOCK_BEGIN                                                  \
  li   x7, SAIL_SIG_BASE + 4;                                           \
  li   x9, SAIL_SIG_MEI;                                                \
  sw   x9, 0(x7);                                                       \
  SAILTEST_WAIT_MEIP(0);                                                \
  SAILTEST_BLOCK_END(SAILTEST_BLK)

#define SAILTEST_WFI_IRQ                                                \
  SAILTEST_BLOCK_BEGIN                                                  \
  li   x7, SAIL_SIG_BASE + 4;                                           \
  li   x9, 0x80000000 | SAIL_SIG_MEI;                                   \
  sw   x9, 0(x7);                                                       \
  SAILTEST_WAIT_MEIP(1);                                                \
  SAILTEST_BLOCK_END_LAST(SAILTEST_BLK, SAILTEST_SET_MIE)

#else   // DUT

#define RVMODEL_BOOT                                                    \
  SAILTEST_BLOCK_BEGIN                                                  \
  li   x7, ICU0_BASE;                                                   \
  li   x9, 1;                                                           \
  sd   x9, 0x10(x7);    /* IMSC */                                      \
  sd   x9, 0x40(x7);    /* CTRL.GIE */                                  \
  SAILTEST_BLOCK_END(SAILTEST_BLK)

#define RVMODEL_SET_MEXT_INT                                            \
  SAILTEST_BLOCK_BEGIN                                                  \
  li   x7, ICU0_BASE;                                                   \
  li   x9, 1;                                                           \
  sd   x9, 0x28(x7);    /* ISR */                                       \
  SAILTEST_WAIT_MEIP(1);                                                \
  SAILTEST_BLOCK_END(SAILTEST_BLK)

#define RVMODEL_CLR_MEXT_INT                                            \
  SAILTEST_BLOCK_BEGIN                                                  \
  li   x7, UART0_BASE;                                                  \
  li   x9, 0x7f;                                                        \
  sd   x9, 0x58(x7);    /* UART ICR */                                  \
  addi x7, x7, ICU0_BASE - UART0_BASE;                                  \
  li   x9, 0xff;                                                        \
  sd   x9, 0x20(x7);    /* ICU ICR */                                   \
  SAILTEST_WAIT_MEIP(0);                                                \
  SAILTEST_BLOCK_END(SAILTEST_BLK)

#define SAILTEST_WFI_IRQ                                                \
  SAILTEST_BLOCK_BEGIN                                                  \
  li   x7, UART0_BASE;                                                  \
  li   x9, 1;                                                           \
  sd   x9, 0x38(x7);    /* RXTHRES = 1: tx_ready = TX FIFO empty */     \
  sd   x9, 0x10(x7);    /* CLKDIV = 1 */                                \
  li   x9, 0x55;                                                        \
  sd   x9, 0x28(x7);    /* byte 1 goes to the shifter at once */        \
  sd   x9, 0x28(x7);    /* byte 2 waits until byte 1 is sent */         \
  li   x9, 0x7f;                                                        \
  sd   x9, 0x58(x7);    /* ICR: drop the tx_ready of byte 1 */          \
  li   x9, 2;                                                           \
  sd   x9, 0x48(x7);    /* IMSC = tx_ready */                           \
  addi x7, x7, ICU0_BASE - UART0_BASE;                                  \
  li   x9, 0xff;                                                        \
  sd   x9, 0x20(x7);    /* ICU ICR */                                   \
  li   x9, 3;                                                           \
  sd   x9, 0x10(x7);    /* ICU IMSC: GPIO0, UART0 */                    \
  csrsi mstatus, 8;                                                     \
  SAILTEST_BLOCK_END_LAST(SAILTEST_BLK, wfi)

#endif

#define RVMODEL_SET_MSW_INT
#define RVMODEL_CLR_MSW_INT
#define RVMODEL_CLR_MTIMER_INT

#endif // _COMPLIANCE_MODEL_H
