#!/bin/bash
#===============================================================================
# power.sh -- static power, IR drop and power-grid EM of RV_NoPipeline
#             (cc_chip_top, X-FAB XH018) with Cadence Voltus
#
# Usage:
#   ./scripts/power/power.sh [options]
#
# Options:
#   -v, --view V      analysis view for power and rails (default av_typ;
#                     av_fast = highest current: fast cells, -40 C)
#   -a, --activity A  default toggle rate of inputs and flip-flops (0.2)
#   -g, --gui         keep the Voltus GUI open after the analysis
#   -c, --clean       delete build_power/ before starting
#   -h, --help        show this help
#
# Steps:
#   1. inputs: build_innovus/cc_chip_top_routed.v and .def (written by the
#      post-route step), SPEF of the view's RC corner from build_quantus/
#   2. Voltus runs ../07_rv64_power.tcl: tech power-grid library, static
#      power, static rail analysis of VDD and GND with sources at the pads
#   3. evaluate: total power, worst static drop per net against 5 % of VDD
#      (90 mV), disconnected instances outside the pad ring, EM
#
# Run ./scripts/quantus/quantus_rcx.sh first. All results go to build_power/
# (never in git: reports hold X-FAB cell names).
#
# Before running:
#   XFAB_PATHS = local X-FAB path file (NDA): LEF_FILES, LIBS_*, QRC_*,
#                PG_PINS_VDD/_GND, PAD_VDD, PAD_GND
#
# Exit code: 0 = drop below the limit and the core grid connected, 1 = limit
#            exceeded / open / tool error, 2 = usage / environment error
#===============================================================================

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TCL_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
BUILD_ROOT="${BUILD_ROOT:-$PROJECT_ROOT/build_power}"
INNOVUS_ROOT="${INNOVUS_ROOT:-$PROJECT_ROOT/build_innovus}"
QUANTUS_ROOT="${QUANTUS_ROOT:-$PROJECT_ROOT/build_quantus}"
DESIGN_TOP=cc_chip_top

VIEW="av_typ"
ACTIVITY="0.2"
GUI=0
CLEAN=0

usage() { sed -n '2,/^#====/p' "$0" | sed 's/^# \{0,1\}//; /^====/d'; }

while [ $# -gt 0 ]; do
  case "$1" in
    -v|--view)     shift; VIEW="${1:?--view needs an analysis view}" ;;
    -a|--activity) shift; ACTIVITY="${1:?--activity needs a number}" ;;
    -g|--gui)      GUI=1 ;;
    -c|--clean)    CLEAN=1 ;;
    -h|--help)     usage; exit 0 ;;
    *)             echo "ERROR: unknown option $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

case "$VIEW" in
  av_slow) RC=rc_max ;; av_typ) RC=rc_typ ;; av_fast) RC=rc_min ;;
  *) echo "ERROR: view '$VIEW' not supported (av_slow | av_typ | av_fast)" >&2; exit 2 ;;
esac
if [ -z "${XFAB_PATHS:-}" ] || [ ! -r "$XFAB_PATHS" ]; then
  echo "ERROR: XFAB_PATHS must point to the local X-FAB path file" >&2
  echo "       (template: $TCL_DIR/xh018_paths_template.tcl)" >&2
  exit 2
fi
if ! command -v voltus >/dev/null 2>&1; then
  echo "ERROR: 'voltus' not in PATH (Cadence environment loaded?)" >&2; exit 2
fi

NETLIST="$INNOVUS_ROOT/${DESIGN_TOP}_routed.v"
DEF="$INNOVUS_ROOT/${DESIGN_TOP}_routed.def"
SPEF="$QUANTUS_ROOT/${DESIGN_TOP}_$RC.spef"
for f in "$NETLIST" "$DEF"; do
  [ -s "$f" ] || { echo "ERROR: $f not found -- run ./scripts/quantus/quantus_rcx.sh (writes it from the DB)" >&2; exit 2; }
done
[ -s "$SPEF" ] || { echo "ERROR: $SPEF not found -- run ./scripts/quantus/quantus_rcx.sh first" >&2; exit 2; }

[ "$CLEAN" -eq 1 ] && rm -rf "$BUILD_ROOT"
mkdir -p "$BUILD_ROOT"
cd "$BUILD_ROOT" || exit 2
source "$SCRIPT_DIR/../common/reports.sh"
publish_reports_on_exit power "$BUILD_ROOT" power.log power/power.rpt 'rail/*/results' \
  'rail/*/Reports/*.rpt' 'rail/*/Reports/*/*.disconnected_inst.asc' 'pads_*.pp'
rm -rf power rail pgv_tech

# ------------------------------------------------------------------------
# 1. Voltus
# ------------------------------------------------------------------------
{
  printf 'set NETLIST %s\nset DEF %s\nset SPEF %s\n' "$NETLIST" "$DEF" "$SPEF"
  printf 'set POWER_VIEW %s\nset RC_CORNER %s\nset ACTIVITY %s\n' "$VIEW" "$RC" "$ACTIVITY"
  printf 'source %s\n' "$TCL_DIR/07_rv64_power.tcl"
  [ "$GUI" -eq 0 ] && printf 'exit\n'
} > run_power.tcl

echo "=== [power] Voltus: view $VIEW ($RC), activity $ACTIVITY, in $BUILD_ROOT"
if [ "$GUI" -eq 1 ]; then
  voltus -stylus -files run_power.tcl -log power -overwrite
else
  voltus -stylus -no_gui -files run_power.tcl -log power -overwrite < /dev/null > /dev/null 2>&1
fi
LOG="$BUILD_ROOT/power.log"

# ------------------------------------------------------------------------
# 2. Evaluate
# ------------------------------------------------------------------------
echo "=== [power] result"
RC_EXIT=0
if grep -qE '^\*\*ERROR' "$LOG" 2>/dev/null; then
  grep -E '^\*\*ERROR' "$LOG" | sort | uniq -c | head -10
  RC_EXIT=1
fi

tot="$(grep -m1 -E '^Total Power:' power/power.rpt 2>/dev/null | awk '{print $NF}')"
echo "  total power: ${tot:-?} mW (power/power.rpt)"
grep -E '^Total (Internal|Switching|Leakage) Power:' power/power.rpt 2>/dev/null | sed 's/^/    /'

LIMIT_MV=90
VDD_NOM=1.8
# Pad ring instances: IO fillers, corners, pads. Their rails connect by
# abutment (pins on the cell edges), which the tech views do not model, so
# the rail analysis reports them disconnected. Any other disconnected
# instance is a real open in the core grid.
PADRING='^(FE_FILLER_[NSEW]_|IOCORNER_|pad_)|\.pad'
for net in VDD GND; do
  res="$(ls -d rail/${net}_*/ 2>/dev/null | head -1)"
  if [ -z "$res" ] || [ ! -f "$res/results" ]; then
    echo "  $net: no rail results (rail/${net}_*/results)"; RC_EXIT=1; continue
  fi
  # "Minimum, Average, Maximum IR Drop: <min>V, <avg>V, <max>V" holds the
  # node voltages: VDD drop = nominal - minimum, GND bounce = maximum
  vals="$(grep -m1 'Minimum, Average, Maximum IR Drop' "$res/results" | sed 's/.*: *//; s/V//g; s/,/ /g')"
  if [ -z "$vals" ]; then
    echo "  $net: IR drop line not found, see ${res}results"; RC_EXIT=1; continue
  fi
  if [ "$net" = "VDD" ]; then
    mv="$(echo "$vals" | awk -v n="$VDD_NOM" '{printf "%.2f", (n-$1)*1000}')"
  else
    mv="$(echo "$vals" | awk '{printf "%.2f", $3*1000}')"
  fi
  ok="$(awk -v m="$mv" -v l="$LIMIT_MV" 'BEGIN {print (m<=l)?1:0}')"
  echo "  $net: worst static drop $mv mV (limit $LIMIT_MV mV)"
  [ "$ok" = "1" ] || RC_EXIT=1
  dis="$res/Reports/$net/$net.disconnected_inst.asc"
  if [ -f "$dis" ]; then
    nall="$(grep -vc '^#' "$dis")"
    core="$(grep -v '^#' "$dis" | awk '{print $1}' | grep -vE "$PADRING")"
    ncore="$(printf '%s' "$core" | grep -c .)"
    echo "  $net: $nall disconnected instance(s), $ncore outside the pad ring"
    if [ "$ncore" != "0" ]; then
      printf '%s\n' "$core" | head -5 | sed 's/^/      /'
      RC_EXIT=1
    fi
  fi
done
if grep -q 'VOLTUS_RAIL-1241' "$LOG" 2>/dev/null; then
  echo "  EM: not checked -- no EM rules in the QRC tech file (VOLTUS_RAIL-1241)"
fi
echo "--- log: $LOG"

if [ $RC_EXIT -eq 0 ]; then
  echo "PASS  power / IR drop of $DESIGN_TOP ($VIEW)"
else
  echo "FAIL  power / IR drop of $DESIGN_TOP ($VIEW)"
fi
exit $RC_EXIT
