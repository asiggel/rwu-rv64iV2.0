#!/bin/bash
#===============================================================================
# lec.sh -- formal equivalence check of RV_NoPipeline (cc_chip_top, X-FAB
#           XH018) with Cadence Conformal LEC
#
# Usage:
#   ./scripts/lec/lec.sh [options]
#
# Options:
#   -m, --mode M    rtl2syn  RTL <-> Genus netlist (build_genus/)
#                   syn2pnr  Genus netlist <-> Innovus netlist (build_innovus/)
#                   all      both, one after the other (default)
#   -g, --genus     rtl2syn with the dofile Genus wrote (write_do_lec,
#                   build_genus/cc_chip_top_rtl2syn_genus.do) instead of
#                   ../04_rv64_lec.tcl -- cross-check; runs a patched copy
#                   (_patched.do): Genus holds rst_i in reset there
#   -i, --gui       Conformal GUI stays open after the run (one mode only),
#                   e.g. to debug a non-equivalent point in the schematic
#   -c, --clean     delete build_lec/ before starting
#   -h, --help      show this help
#
# Steps per mode:
#   1. inputs: Genus netlist (and for -g the Genus dofile; missing ->
#      written from cc_chip_top_syn.db), for syn2pnr the routed netlist
#      (missing -> ./scripts/quantus/quantus_rcx.sh writes it, or run
#      02b_rv64_export.tcl yourself)
#   2. Conformal runs ../04_rv64_lec.tcl with LEC_MODE (Tcl mode)
#   3. evaluate: equivalent / non-equivalent / abort points, unmapped
#      points, reports in build_lec/
#
# Before running:
#   XFAB_PATHS = local X-FAB path file (NDA): Liberty files, cell names for
#                the RTL defines
#
# Results in build_lec/ (never in git: logs and reports hold X-FAB names).
#
# Exit code: 0 = equivalent, 1 = non-equivalent / abort / tool error,
#            2 = usage / environment error
#===============================================================================

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TCL_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
BUILD_ROOT="${BUILD_ROOT:-$PROJECT_ROOT/build_lec}"
GENUS_ROOT="${GENUS_ROOT:-$PROJECT_ROOT/build_genus}"
INNOVUS_ROOT="${INNOVUS_ROOT:-$PROJECT_ROOT/build_innovus}"
DESIGN_TOP=cc_chip_top

LEC_MODE="all"
GENUS_DO=0
GUI=0
CLEAN=0

usage() { sed -n '2,/^#====/p' "$0" | sed 's/^# \{0,1\}//; /^====/d'; }

while [ $# -gt 0 ]; do
  case "$1" in
    -m|--mode)  shift; LEC_MODE="${1:?--mode needs rtl2syn, syn2pnr or all}" ;;
    -g|--genus) GENUS_DO=1 ;;
    -i|--gui)   GUI=1 ;;
    -c|--clean) CLEAN=1 ;;
    -h|--help)  usage; exit 0 ;;
    *)          echo "ERROR: unknown option $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

case "$LEC_MODE" in
  rtl2syn|syn2pnr) MODES="$LEC_MODE" ;;
  all)             MODES="rtl2syn syn2pnr" ;;
  *) echo "ERROR: unknown mode '$LEC_MODE' (rtl2syn | syn2pnr | all)" >&2; exit 2 ;;
esac
if [ "$GUI" -eq 1 ] && [ "$LEC_MODE" = "all" ]; then
  echo "ERROR: --gui needs one mode (-m rtl2syn or -m syn2pnr)" >&2; exit 2
fi
if [ "$GENUS_DO" -eq 1 ] && [ "$LEC_MODE" = "syn2pnr" ]; then
  echo "ERROR: --genus only applies to rtl2syn" >&2; exit 2
fi
if ! command -v lec >/dev/null 2>&1; then
  echo "ERROR: 'lec' not in PATH (Cadence Conformal environment loaded?)" >&2
  exit 2
fi
if [ -z "${XFAB_PATHS:-}" ] || [ ! -r "$XFAB_PATHS" ]; then
  echo "ERROR: XFAB_PATHS must point to the local X-FAB path file" >&2
  echo "       (template: $TCL_DIR/xh018_paths_template.tcl)" >&2
  exit 2
fi
if [ "$GUI" -eq 1 ] && [ -z "${DISPLAY:-}" ]; then
  echo "ERROR: no X display for the GUI (ssh -X?)" >&2; exit 2
fi

SYN_NETLIST="$GENUS_ROOT/${DESIGN_TOP}_syn.v"
PNR_NETLIST="$INNOVUS_ROOT/${DESIGN_TOP}_routed.v"
if [ ! -s "$SYN_NETLIST" ]; then
  echo "ERROR: $SYN_NETLIST not found -- run ./scripts/genus/genus_syn.sh -b" >&2
  exit 2
fi
case " $MODES " in
  *" syn2pnr "*)
    if [ ! -s "$PNR_NETLIST" ]; then
      echo "ERROR: $PNR_NETLIST not found -- ./scripts/quantus/quantus_rcx.sh" >&2
      echo "       writes it from cc_chip_top_final.db (or ./scripts/innovus/innovus_post.sh -b)" >&2
      exit 2
    fi ;;
esac

[ "$CLEAN" -eq 1 ] && rm -rf "$BUILD_ROOT"
mkdir -p "$BUILD_ROOT"
source "$SCRIPT_DIR/../common/reports.sh"
publish_reports_on_exit lec "$BUILD_ROOT" 'lec_*.rpt' 'lec_*.log' 'lec_*_stdout.txt'

# Last main compare table in a log: "<class> <total>" for Equivalent,
# Non-equivalent, Abort. Conformal 26.10 prints after it a second, small
# table ("Compared points  DFF  Total", sequential merge) -- the main table
# is the one with a PO column.
lec_counts() {
  awk '/Compared points/ {main = ($0 ~ / PO /); if (main) {eq=0; ne=0; ab=0; seen=1}}
       main && /^ *Equivalent/     {eq=$NF}
       main && /^ *Non-equivalent/ {ne=$NF}
       main && /^ *Abort/          {ab=$NF}
       END {if (seen) print eq, ne, ab; else print "? ? ?"}' "$1"
}

RC=0
for mode in $MODES; do
  echo "=== [lec] $mode"
  if [ "$mode" = "rtl2syn" ] && [ "$GENUS_DO" -eq 1 ]; then
    # Genus dofile: relative paths, runs in build_genus/
    WORK="$GENUS_ROOT"
    DOFILE="${DESIGN_TOP}_rtl2syn_genus.do"
    if [ ! -s "$WORK/$DOFILE" ]; then
      echo "    $DOFILE missing: writing it from ${DESIGN_TOP}_syn.db"
      ( cd "$WORK" || exit 2
        printf 'read_db %s_syn.db\nwrite_do_lec -golden_design rtl -revised_design %s_syn.v -logfile lec_genus_rtl2syn.log > %s\nexit\n' \
          "$DESIGN_TOP" "$DESIGN_TOP" "$DOFILE" > write_do_lec.tcl
        genus -batch -files write_do_lec.tcl -log write_do_lec < /dev/null > /dev/null 2>&1 )
      if [ ! -s "$WORK/$DOFILE" ]; then
        echo "ERROR: Genus did not write $WORK/$DOFILE" >&2; RC=1; continue
      fi
    fi
    # Patched copy of the Genus dofile. 01b defines rst_i/trst_i as test
    # modes (DFT rule check: async resets controllable); write_do_lec holds
    # them at the inactive test-mode value, rst_i = 1 -- the chip stays in
    # reset and the compare only sees 11 outputs and 1 flip-flop. Instead:
    # resets free, shift enable cut and held at 0, chain end cut (the RTL has
    # the short TDI -> TDO there, the netlist the scan chain), as in
    # 04_rv64_lec.tcl.
    PATCHED="${DOFILE%.do}_patched.do"
    sed -E \
      -e 's/^(add_pin_constraints [01] \{(rst_i|trst_i)\} -(golden|revised))/# lec.sh: \1/' \
      -e 's/^# (add_primary_input \{core\/as_jtag\/sc01_shift_o\} -pin) -(golden|revised)/\1 -cut -\2/' \
      -e 's/^# (add_pin_constraints 0 \{core\/as_jtag\/sc01_shift_o\} -(golden|revised))/\1/' \
      -e 's/^(check_verification_information)/add_primary_input {core\/as_jtag\/sc01_tdo_i} -pin -cut -both\n\1/' \
      "$WORK/$DOFILE" > "$WORK/$PATCHED"
    if ! grep -q 'sc01_tdo_i' "$WORK/$PATCHED" || grep -qE '^add_pin_constraints 1 \{rst_i\}' "$WORK/$PATCHED"; then
      echo "ERROR: patching $DOFILE failed (layout of write_do_lec changed?)" >&2; RC=1; continue
    fi
    DOFILE="$PATCHED"
    LOG="$WORK/lec_genus_rtl2syn.log"
    LEC_ARGS=(-xl -dofile "$DOFILE")
  else
    WORK="$BUILD_ROOT"
    {
      echo "set LEC_MODE    $mode"
      echo "set SYN_NETLIST $SYN_NETLIST"
      echo "set PNR_NETLIST $PNR_NETLIST"
      echo "source $TCL_DIR/04_rv64_lec.tcl"
      # Tcl mode: "exit" is the Tcl command and takes a return code; the
      # dofile form "exit -force" aborted the dofile here.
      [ "$GUI" -eq 0 ] && echo "exit 0"
    } > "$WORK/run_$mode.tcl"
    LOG="$WORK/lec_$mode.log"
    LEC_ARGS=(-xl -tclmode -dofile "run_$mode.tcl")
  fi

  cd "$WORK" || exit 2
  rm -f "$LOG"
  if [ "$GUI" -eq 1 ]; then
    echo "    Conformal GUI stays open after the run; leave with 'exit'"
    lec "${LEC_ARGS[@]}"
    continue
  fi
  lec "${LEC_ARGS[@]}" -nogui < /dev/null > "lec_${mode}_stdout.txt" 2>&1

  if [ "$WORK" = "$GENUS_ROOT" ]; then
    # The Genus dofile compares in two steps (RTL -> fv_map flat, fv_map ->
    # netlist module by module); point counts of single tables say nothing.
    # Its summary lists "Compare result:" per flat compare and
    # "Hierarchical Compare Result :" per hierarchical run.
    NRES="$(grep -cE '// (Compare result|Hierarchical Compare Result) *:' "$LOG")"
    NBAD="$(grep -E '// (Compare result|Hierarchical Compare Result) *:' "$LOG" | grep -vc ': *Equivalent')"
    NMOD="$(grep -oE 'module pair\(s\) are written for hierarchical comparison: [0-9]+' "$LOG" | grep -oE '[0-9]+$' | head -1)"
    printf '    flat + hierarchical compares: %s, not equivalent: %s (hierarchical: %s module pairs)\n' \
      "$NRES" "$NBAD" "${NMOD:-?}"
    if [ "$NRES" -gt 0 ] && [ "$NBAD" -eq 0 ]; then EQ="$NRES"; NE=0; AB=0; else EQ="?"; NE="$NBAD"; AB=0; fi
  else
    read -r EQ NE AB <<< "$(lec_counts "$LOG" 2>/dev/null || echo '? ? ?')"
    printf '    equivalent %s, non-equivalent %s, abort %s\n' "$EQ" "$NE" "$AB"
  fi
  UNM="$(grep -m1 -E '^// Warning: Golden has [0-9]+ unmapped key points which will not be compared' "$LOG" | grep -oE '[0-9]+')"
  [ -n "$UNM" ] && echo "    not compared: $UNM unmapped golden key point(s), see lec_${mode}_unmapped.rpt"
  ERR=0
  if grep -qE '^// *Error|^Error|is aborted at line' "$LOG" 2>/dev/null; then
    grep -E '^// *Error|^Error|is aborted at line' "$LOG" | head -5 | sed 's/^/    /'
    ERR=1
  fi
  if [ "$ERR" -eq 1 ] || [ "$EQ" = "?" ] || [ "$EQ" = "0" ] || [ "$NE" != "0" ] || [ "$AB" != "0" ]; then
    echo "FAIL  LEC $mode (see $LOG, ${WORK}/lec_${mode}_noneq.rpt)"
    RC=1
  else
    echo "PASS  LEC $mode"
  fi
done
exit $RC
