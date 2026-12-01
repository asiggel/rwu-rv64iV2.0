#!/bin/bash
#===============================================================================
# atpg.sh -- stuck-at ATPG of RV_NoPipeline (cc_chip_top, X-FAB XH018) with
#            Cadence Modus, scan through the TAP (JTAG SCANTEST)
#
# Usage:
#   ./scripts/atpg/atpg.sh [options]
#
# Options:
#   -s, --sim       simulate the vectors with Xcelium on the netlist
#                   (zero delay); compares TDO and the outputs per test
#   -d, --sdf       with -s: annotate the Tempus scan SDF and run the timing
#                   checks (max delays, slow corner)
#   -m, --min       with -d: min delays (fast corner, hold)
#   -o, --sim-only  only the simulation, on the vectors of the last run
#   -c, --clean     delete build_atpg/ before starting
#   -h, --help      show this help
#
# Steps:
#   1. netlist: build_innovus/cc_chip_top_routed.v; the supply pins of the
#      pad cells are not connected in it (Modus would tie them to X, the
#      pad models then give X): written as cc_chip_top_atpg.v with the
#      supplies tied to 1/0 (pin names from $XFAB_PATHS)
#   2. Modus runs ../06_rv64_atpg.tcl: model, testmode FULLSCAN_TAP, test
#      structures, faults, stuck-at tests, coverage, vectors (Verilog, STIL)
#   3. evaluate: chain length, test count, coverage, severe warnings
#   4. -s: Xcelium runs the Verilog vectors, 0 miscompares expected
#
# Input files without X-FAB data (scripts/atpg/): atpg.assign (test function
# pins), FULLSCAN_TAP (testmode definition), tap_capture.seq (the capture
# sequence). Results in build_atpg/ (never in git: netlist, model, vectors
# hold X-FAB cell names); reports also in syn/report_atpg/.
#
# Before running:
#   XFAB_PATHS = local X-FAB path file (NDA): VLOG_MODELS, PG_PINS_*,
#                PAD_IN, PAD_IN_ST, PAD_OUT, PAD_BIDIR
#   ./scripts/innovus/innovus_post.sh -b (routed netlist), for -d also
#   ./scripts/sta/sta.sh -b (cc_chip_top_sta_scan.sdf)
#
# Exit code: 0 = tests written (and simulated without miscompare), 1 = tool
#            error / severe warning / miscompare, 2 = usage / environment
#===============================================================================

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TCL_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
BUILD_ROOT="${BUILD_ROOT:-$PROJECT_ROOT/build_atpg}"
INNOVUS_ROOT="${INNOVUS_ROOT:-$PROJECT_ROOT/build_innovus}"
STA_ROOT="${STA_ROOT:-$PROJECT_ROOT/build_sta}"
DESIGN_TOP=cc_chip_top
TESTMODE=FULLSCAN_TAP

SIM=0
SDF=0
MTM=MAXIMUM
SIM_ONLY=0
CLEAN=0

usage() { sed -n '2,/^#====/p' "$0" | sed 's/^# \{0,1\}//; /^====/d'; }

while [ $# -gt 0 ]; do
  case "$1" in
    -s|--sim)      SIM=1 ;;
    -d|--sdf)      SDF=1 ;;
    -m|--min)      MTM=MINIMUM ;;
    -o|--sim-only) SIM=1; SIM_ONLY=1 ;;
    -c|--clean)    CLEAN=1 ;;
    -h|--help)     usage; exit 0 ;;
    *)             echo "ERROR: unknown option $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

if [ "$SDF" -eq 1 ] && [ "$SIM" -eq 0 ]; then
  echo "ERROR: --sdf needs --sim" >&2; exit 2
fi
if [ "$MTM" = "MINIMUM" ] && [ "$SDF" -eq 0 ]; then
  echo "ERROR: --min needs --sdf" >&2; exit 2
fi
if [ -z "${XFAB_PATHS:-}" ] || [ ! -r "$XFAB_PATHS" ]; then
  echo "ERROR: XFAB_PATHS must point to the local X-FAB path file" >&2
  echo "       (template: $TCL_DIR/xh018_paths_template.tcl)" >&2
  exit 2
fi
for t in tclsh $([ "$SIM_ONLY" -eq 0 ] && echo modus) $([ "$SIM" -eq 1 ] && echo xrun); do
  if ! command -v "$t" >/dev/null 2>&1; then
    echo "ERROR: '$t' not in PATH (Cadence environment loaded?)" >&2; exit 2
  fi
done
xfab_var() {
  printf 'source {%s}\nif {[info exists %s]} {puts [join $%s "\\n"]}\n' \
    "$XFAB_PATHS" "$1" "$1" | tclsh
}

ROUTED_V="$INNOVUS_ROOT/${DESIGN_TOP}_routed.v"
SDF_FILE="$STA_ROOT/${DESIGN_TOP}_sta_scan.sdf"
[ -s "$ROUTED_V" ] || { echo "ERROR: $ROUTED_V not found -- run ./scripts/innovus/innovus_post.sh -b first" >&2; exit 2; }
if [ "$SDF" -eq 1 ] && [ ! -s "$SDF_FILE" ]; then
  echo "ERROR: $SDF_FILE not found -- run ./scripts/sta/sta.sh -b first" >&2; exit 2
fi

[ "$CLEAN" -eq 1 ] && rm -rf "$BUILD_ROOT"
mkdir -p "$BUILD_ROOT"
cd "$BUILD_ROOT" || exit 2
source "$TCL_DIR/common/reports.sh"
publish_reports_on_exit atpg "$BUILD_ROOT" atpg_summary.txt modus.out \
  'mdl/testresults/logs/log_*' 'mdl/testresults/TBDseqPatt.*' \
  'sim_*/xrun.log' 'sim_*/sdf.log'

mapfile -t MODELS < <(xfab_var VLOG_MODELS)
VEC_DIR="$BUILD_ROOT/mdl/testresults/verilog"
RC=0

if [ "$SIM_ONLY" -eq 0 ]; then
  rm -rf mdl modus.out atpg_summary.txt sim_*
  # ----------------------------------------------------------------------
  # 1. Netlist with tied pad supplies
  # ----------------------------------------------------------------------
  # Same idea as pad_supply.sv of gatesim.sh, but Modus reads no "bind":
  # the supply pins are added to each pad instance of the netlist copy.
  echo "=== [atpg] 1/3 netlist ${DESIGN_TOP}_atpg.v (pad supplies tied)"
  mapfile -t PG_VDD < <(xfab_var PG_PINS_VDD; xfab_var PG_PINS_VDDO)
  mapfile -t PG_GND < <(xfab_var PG_PINS_GND)
  : > pad_ties.txt
  for v in PAD_IN PAD_IN_ST PAD_OUT PAD_BIDIR; do
    cell="$(xfab_var "$v")"
    [ -z "$cell" ] && continue
    ports="$(cat "${MODELS[@]}" | tr '\n' ' ' \
             | grep -oE "module[[:space:]]+$cell[[:space:]]*\([^)]*\)" \
             | head -1 | sed 's/.*(//; s/)//; s/,/ /g')"
    con=""
    for p in $ports; do
      if printf '%s\n' "${PG_VDD[@]}" | grep -qx "$p"; then con="$con.$p(1'b1), "
      elif printf '%s\n' "${PG_GND[@]}" | grep -qx "$p"; then con="$con.$p(1'b0), "
      fi
    done
    [ -n "$con" ] && printf '%s|%s\n' "$cell" "$con" >> pad_ties.txt
  done
  awk -F'|' 'NR == FNR { t[$1] = $2; next }
             { if (match($0, /^ *[A-Za-z0-9_]+ +[^ ]+ +\(/)) {
                 split($0, w, " "); if (w[1] in t) sub(/\(/, "(" t[w[1]])
               }
               print }' pad_ties.txt "$ROUTED_V" > "${DESIGN_TOP}_atpg.v"
  echo "    pad cell types tied: $(cut -d'|' -f1 pad_ties.txt | tr '\n' ' ')"

  # ----------------------------------------------------------------------
  # 2. Modus
  # ----------------------------------------------------------------------
  {
    printf 'set NETLIST %s\n' "$BUILD_ROOT/${DESIGN_TOP}_atpg.v"
    printf 'set TECHLIB %s\n' "$(IFS=,; echo "${MODELS[*]}")"
    printf 'set ATPG_DIR %s\n' "$SCRIPT_DIR"
    printf 'source %s\n' "$TCL_DIR/06_rv64_atpg.tcl"
    printf 'exit\n'
  } > run_atpg.tcl
  echo "=== [atpg] 2/3 Modus in $BUILD_ROOT (log: modus.out, mdl/testresults/logs/)"
  modus -batch -abort_on_error -files run_atpg.tcl < /dev/null > modus.out 2>&1

  # ----------------------------------------------------------------------
  # 3. Evaluate
  # ----------------------------------------------------------------------
  echo "=== [atpg] 3/3 result"
  if grep -qE '^ERROR \(' modus.out; then
    grep -E '^ERROR \(' modus.out | sort -u | head -5 | cut -c1-160 | sed 's/^/    /'
    RC=1
  fi
  if grep -q 'TTC-043' modus.out; then
    echo "    severe: TTC-043 (automatic test sequences used, not valid on the tester)"
    RC=1
  fi
  chain="$(grep -m1 -oE "TSV-378\): Scan chain beginning at 'pin [a-z_]+' and ending at 'pin [a-z_]+' is controllable and observable. The length of the scan chain is [0-9]+" modus.out \
           | grep -oE '[0-9]+$')"
  ntest="$(grep -E '^ Logic +[0-9]+' modus.out | tail -1 | awk '{print $2}')"
  # Coverage line with testmode and global columns (14 fields):
  # Total Static <ATCov testmode> <ATCov global> <testmode faults ...> <global faults ...>
  cov="$(awk '/^Total Static/ && NF == 14' modus.out | tail -1)"
  tm="$(echo "$cov" | awk '{print $3}')"; gl="$(echo "$cov" | awk '{print $4}')"
  echo "    scan chain TDI -> TDO: ${chain:-not traced} bit(s)"
  echo "    stuck-at tests:        ${ntest:-?}"
  if [ -n "$cov" ]; then
    echo "    coverage (ATCov):      testmode $tm %, global $gl %"
  else
    echo "    coverage: not found in modus.out"; RC=1
  fi
  [ -z "$chain" ] && RC=1
  [ -z "$ntest" ] && RC=1
  [ -s "$VEC_DIR/VER.$TESTMODE.mainsim.v" ] || { echo "    Verilog vectors missing"; RC=1; }
  {
    echo "chain $chain"; echo "tests $ntest"; echo "atcov_testmode $tm"; echo "atcov_global $gl"
  } > atpg_summary.txt
fi

# ------------------------------------------------------------------------
# 4. Vector simulation
# ------------------------------------------------------------------------
if [ "$SIM" -eq 1 ]; then
  MAIN="$VEC_DIR/VER.$TESTMODE.mainsim.v"
  DATA="$(ls "$VEC_DIR"/VER.$TESTMODE.data.logic.*.verilog 2>/dev/null | head -1)"
  if [ ! -s "$MAIN" ] || [ -z "$DATA" ]; then
    echo "ERROR: no Verilog vectors in $VEC_DIR -- run without -o first" >&2; exit 2
  fi
  # The test bench module is named <run directory>_<testmode>
  TB="$(grep -m1 -oE '^ *module +[A-Za-z0-9_]+' "$MAIN" | awk '{print $2}')"
  KIND=zero; [ "$SDF" -eq 1 ] && { [ "$MTM" = "MINIMUM" ] && KIND=sdf_min || KIND=sdf_max; }
  SIMDIR="$BUILD_ROOT/sim_$KIND"
  rm -rf "$SIMDIR"; mkdir -p "$SIMDIR"; cd "$SIMDIR" || exit 2
  SIM_ARGS=(-64bit -q -licqueue -timescale 1ns/1ps -access +r)
  if [ "$SDF" -eq 1 ]; then
    printf 'SDF_FILE    = "%s",\nSCOPE       = %s.%s_inst,\nMTM_CONTROL = "%s",\nLOG_FILE    = "sdf.log";\n' \
      "$SDF_FILE" "$TB" "$DESIGN_TOP" "$MTM" > sdf.cmd
    SIM_ARGS+=(-sdf_cmd_file sdf.cmd)
  else
    SIM_ARGS+=(-nospecify -notimingchecks)
  fi
  for d in $(xfab_var VLOG_DEFINES); do SIM_ARGS+=("+define+$d"); done
  echo "=== [atpg] simulation ($KIND) in $SIMDIR -- about 10 min zero delay, longer with SDF"
  xrun "${SIM_ARGS[@]}" "$MAIN" "$BUILD_ROOT/${DESIGN_TOP}_atpg.v" "${MODELS[@]}" \
    -top "$TB" "+TESTFILE1=$DATA" -l xrun.log > /dev/null 2>&1
  cmp="$(grep -m1 'Total Number of Compares' xrun.log | awk '{print $NF}')"
  mis="$(grep -m1 'Total Miscompares' xrun.log | awk '{print $NF}')"
  tv="$(grep -c 'Timing violation' xrun.log)"
  echo "    compares: ${cmp:-?}, miscompares: ${mis:-?}, timing check violations: $tv"
  if [ -z "$mis" ] || [ "$mis" != "0" ]; then
    grep -m3 -A1 'TVE-6[56]0' xrun.log | sed 's/^/      /'
    RC=1
  fi
  cd "$BUILD_ROOT" || exit 2
fi

echo "--- results: $BUILD_ROOT (modus.out, mdl/testresults/{verilog,stil}/)"
if [ $RC -eq 0 ]; then
  echo "PASS  ATPG of $DESIGN_TOP"
else
  echo "FAIL  ATPG of $DESIGN_TOP"
fi
exit $RC
