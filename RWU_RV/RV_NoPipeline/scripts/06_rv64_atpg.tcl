#===============================================================================
# 06_rv64_atpg.tcl
#
# Modus script: stuck-at ATPG of cc_chip_top (X-FAB XH018) through the TAP.
# The only scan access is JTAG instruction SCANTEST: one chain TDI -> TDO,
# core clock = TCK gated in Capture-DR/Shift-DR (DFT-01, 09_DokuATPG).
#
# Variables, set by scripts/atpg/atpg.sh before sourcing:
#   NETLIST   netlist with the supply pins of the pad cells tied
#             (cc_chip_top_atpg.v, written by atpg.sh from the routed netlist)
#   TECHLIB   Verilog cell models, comma separated (VLOG_MODELS)
#   ATPG_DIR  scripts/atpg: atpg.assign, FULLSCAN_TAP, tap_capture.seq
#
# Steps (workdir mdl/ in the run directory build_atpg/):
#   1. build_model              logic model from netlist + cell models
#   2. build_testmode           testmode FULLSCAN_TAP (1149.1, SCANTEST,
#                               TG state Capture-DR), scan protocol via TAP
#   3. verify_test_structures   chain traced TDI -> TDO, clocks, X sources
#   4. build_faultmodel         stuck-at faults
#   5. create_logic_tests       only with the user test sequence tap_capture
#   6. commit_tests             keep the tests
#   7. report_fault_statistics  coverage, total and per block (3 levels)
#   8. write_vectors            Verilog test bench (simulation) and STIL
#
# No scan chain test (create_scanchain_tests): Modus deselects it for a
# Capture-DR testmode (TTC-044). The chain itself is checked by step 3, by
# the vector simulation (atpg.sh -s) and by the gate-level test 'scan'.
#
# Usage: scripts/atpg/atpg.sh (see its --help)
#===============================================================================

set TESTMODE FULLSCAN_TAP
set WORKDIR  mdl

# 1. Logic model
build_model -workdir $WORKDIR -designsource $NETLIST -techlib $TECHLIB \
  -designtop cc_chip_top -allowmissingmodules yes

# 2. Testmode
build_testmode -workdir $WORKDIR -testmode $TESTMODE \
  -modedef $TESTMODE -modedefpath $ATPG_DIR -assignfile $ATPG_DIR/atpg.assign
report_test_structures -workdir $WORKDIR -testmode $TESTMODE -reportscanchain all

# 3. Test structure check
verify_test_structures -workdir $WORKDIR -testmode $TESTMODE

# 4. Faults
build_faultmodel -workdir $WORKDIR

# 5./6. Stuck-at tests. The automatic sequences pulse TCK more than once per
# test, which the Capture-DR protocol cannot apply (TTC-043): only
# tap_capture is allowed.
create_logic_tests -workdir $WORKDIR -testmode $TESTMODE -experiment logic \
  -sequencefile $ATPG_DIR/tap_capture.seq -testsequence tap_capture
commit_tests -workdir $WORKDIR -testmode $TESTMODE -inexperiment logic

# 7. Coverage
report_fault_statistics -workdir $WORKDIR -testmode $TESTMODE
report_fault_statistics -workdir $WORKDIR -testmode $TESTMODE -hierstart top -hierend 3

# 8. Vectors. The scan preconditioning of a Capture-DR testmode forces the
# TAP state flip-flops to Shift-DR inside Modus' simulation; write_vectors
# drops this Force. On the chip the capture pulse (TMS = 0) leaves the TAP
# in Shift-DR anyway; atpg.sh -s simulates the vectors without it.
# Timing = TCK assumption of the STA (scan modes, 06): 10 MHz. TMS/TDI
# change at 0 ns, TDO is strobed at 40 ns, TCK rises at 50 ns and falls at
# 95 ns. The default of the dummy tester rule (TCK high for 8 ns only) let
# the chain's last bit, shifted through the gated core clock, arrive at the
# falling-edge TDO flip-flop together with the falling TCK edge: hold
# violations in the SDF simulation (2026-12-01).
set VEC_TIMING [list \
  -scanperiod 100 -scanpioffset 0 -scanstrobeoffset 40 \
  -scanpioffsetlist tck_i=50 -scanpulsewidth 45 \
  -testperiod 100 -testpioffset 0 -teststrobeoffset 40 \
  -testpioffsetlist tck_i=50 -testpulsewidth 45]
write_vectors -workdir $WORKDIR -testmode $TESTMODE -language verilog {*}$VEC_TIMING
write_vectors -workdir $WORKDIR -testmode $TESTMODE -language stil    {*}$VEC_TIMING
report_sequences -workdir $WORKDIR -testmode $TESTMODE
