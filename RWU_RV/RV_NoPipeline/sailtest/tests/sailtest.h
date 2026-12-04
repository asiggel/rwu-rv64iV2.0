// sailtest.h -- helpers for the own tests in sailtest/tests
// SIGD(r): append the 64-bit register r to the test signature (x31 = pointer).
#ifndef _SAILTEST_H
#define _SAILTEST_H
#define SIGD(_R)   sd _R, 0(x31); addi x31, x31, 8
#define SIGDI(_V)  li x30, _V; SIGD(x30)

// Signature area: sig_res (own values, _N dwords), then the trap signature
// of the arch_test.h handler (cause, epc offset, tval, ... per trap).
#define SAILTEST_SIG_AREA(_N)                                           \
rvtest_sig_begin:                                                       \
sig_begin_canary:                                                       \
  CANARY;                                                               \
sig_res:                                                                \
  .fill 2*(_N), 4, 0xdeadbeef;                                          \
mtrap_sigptr:                                                           \
  .fill 512, 4, 0xdeadbeef;                                            \
sig_end_canary:                                                         \
  CANARY;                                                               \
rvtest_sig_end:
#endif
