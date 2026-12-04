// csr-impl-01.S -- CSR where RV_NoPipeline knowingly differs from Sail
// (KNOWN_DEVIATIONS in run_sailtest.py; the test fails while it differs):
//   time  Zicntr requires it (shadow of the CLINT mtime). Variant A has no
//         CLINT, the DUT raises an illegal-instruction exception (Sail
//         reads mtime). Documented in the spec (Test and Debug, known
//         differences); software uses cycle instead.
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
  RVTEST_CASE(1,"//check ISA:=regex(.*64.*); check ISA:=regex(.*I.*Zicsr.*); def rvtest_mtrap_routine=True; def TEST_CASE_1=True",csr_impl)
  LA(x31, sig_res)
#define TRY(...) li t2, 0x5a; __VA_ARGS__; nop; SIGD(t2)
  TRY(csrr   t2, time)
#endif
RVTEST_CODE_END
RVMODEL_HALT
RVTEST_DATA_BEGIN
.align 4
RVTEST_DATA_END
RVMODEL_DATA_BEGIN
SAILTEST_SIG_AREA(16)
RVMODEL_DATA_END
