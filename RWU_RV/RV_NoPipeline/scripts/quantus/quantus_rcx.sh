#!/bin/bash
#===============================================================================
# quantus_rcx.sh -- RC extraction of RV_NoPipeline (cc_chip_top, X-FAB
#                   XH018) with Cadence Quantus, after place & route
#
# Usage:
#   ./scripts/quantus/quantus_rcx.sh [options]
#
# Options:
#   -i, --innovus   extract from inside Innovus (Quantus engine, effort
#                   signoff, ../03a_rv64_rcx_innovus.tcl) instead of the
#                   standalone Quantus run (default, ../03a_rv64_quantus.tcl)
#   -c, --clean     delete build_quantus/ before starting
#   -h, --help      show this help
#
# Steps:
#   1. hand-off from Innovus (02d_rv64_postroute.tcl):
#      build_innovus/cc_chip_top_routed.v and .def of the final layout.
#      Missing or older than cc_chip_top_final.db: written now from the DB.
#   2. extraction, one SPEF per RC corner of xh018_mmmc.tcl:
#        cc_chip_top_rc_max.spef   slow corner, 125 C  (setup)
#        cc_chip_top_rc_typ.spef   typ corner,   25 C
#        cc_chip_top_rc_min.spef   fast corner, -40 C  (hold)
#   3. evaluate: errors in the log, SPEF files present, number of nets
#
# Run scripts/innovus/innovus_post.sh -b first. Results go to build_quantus/
# (never in git: CCL, lib.defs and SPEF hold X-FAB paths and cell names).
# Next step: ./scripts/sta/sta.sh -b
#
# Before running:
#   XFAB_PATHS = local X-FAB path file (NDA): LEF_FILES, QRC_MAX/_TYP/_MIN,
#                optionally QRC_LAYERMAP (template:
#                scripts/xh018_paths_template.tcl)
#
# Exit code: 0 = all three SPEF written, 1 = tool error / SPEF missing,
#            2 = usage / environment error
#===============================================================================

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TCL_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
BUILD_ROOT="${BUILD_ROOT:-$PROJECT_ROOT/build_quantus}"
INNOVUS_ROOT="${INNOVUS_ROOT:-$PROJECT_ROOT/build_innovus}"
DESIGN_TOP=cc_chip_top
CORNERS="rc_max rc_typ rc_min"

ENGINE="quantus"
CLEAN=0

usage() { sed -n '2,/^#====/p' "$0" | sed 's/^# \{0,1\}//; /^====/d'; }

while [ $# -gt 0 ]; do
  case "$1" in
    -i|--innovus) ENGINE="innovus" ;;
    -c|--clean)   CLEAN=1 ;;
    -h|--help)    usage; exit 0 ;;
    *)            echo "ERROR: unknown option $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

if [ -z "${XFAB_PATHS:-}" ] || [ ! -r "$XFAB_PATHS" ]; then
  echo "ERROR: XFAB_PATHS must point to the local X-FAB path file" >&2
  echo "       (template: $TCL_DIR/xh018_paths_template.tcl)" >&2
  exit 2
fi
for tool in innovus $( [ "$ENGINE" = "quantus" ] && echo quantus tclsh ); do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "ERROR: '$tool' not in PATH (Cadence environment loaded?)" >&2
    exit 2
  fi
done

ROUTED_DB="$INNOVUS_ROOT/${DESIGN_TOP}_final.db"
ROUTED_V="$INNOVUS_ROOT/${DESIGN_TOP}_routed.v"
ROUTED_DEF="$INNOVUS_ROOT/${DESIGN_TOP}_routed.def"
if [ ! -e "$ROUTED_DB" ]; then
  echo "ERROR: $ROUTED_DB not found -- run ./scripts/innovus/innovus_post.sh -b first" >&2
  exit 2
fi

# ------------------------------------------------------------------------
# 1. Hand-off from Innovus
# ------------------------------------------------------------------------
echo "=== [quantus] 1/3 hand-off from $INNOVUS_ROOT"
if [ ! -s "$ROUTED_V" ] || [ ! -s "$ROUTED_DEF" ] || [ "$ROUTED_DB" -nt "$ROUTED_DEF" ]; then
  echo "    writing ${DESIGN_TOP}_routed.v / .def from ${DESIGN_TOP}_final.db"
  ( cd "$INNOVUS_ROOT" || exit 2
    printf 'read_db %s\nsource %s\nexit\n' "$(basename "$ROUTED_DB")" \
      "$TCL_DIR/02b_rv64_export.tcl" > export.tcl
    innovus -batch -files export.tcl -log export -overwrite < /dev/null > /dev/null 2>&1 )
  if [ ! -s "$ROUTED_V" ] || [ ! -s "$ROUTED_DEF" ]; then
    echo "ERROR: export failed, see $INNOVUS_ROOT/export.log" >&2
    exit 1
  fi
fi
echo "    netlist $ROUTED_V"
echo "    DEF     $ROUTED_DEF"

[ "$CLEAN" -eq 1 ] && rm -rf "$BUILD_ROOT"
mkdir -p "$BUILD_ROOT"
cd "$BUILD_ROOT" || exit 2
source "$SCRIPT_DIR/../common/reports.sh"
publish_reports_on_exit quantus "$BUILD_ROOT" quantus.log qrc.log rcx.log '*.summary'
rm -f ./*.spef

# ------------------------------------------------------------------------
# 2. Extraction
# ------------------------------------------------------------------------
if [ "$ENGINE" = "quantus" ]; then
  echo "=== [quantus] 2/3 standalone Quantus in $BUILD_ROOT"
  tclsh "$TCL_DIR/03a_rv64_quantus.tcl" "$ROUTED_DEF" || exit 2
  LOG="$BUILD_ROOT/quantus.log"
  # Quantus asks for an unlimited stack (EXTGRMP-860); the hard limit allows it
  ulimit -s unlimited 2>/dev/null
  # Quantus 26.10 sometimes never exits after the SPEF are written: a sub-job
  # waits forever and the log repeats "QRC_UTIL-10 hanging jobs" every 5 min
  # (2026-11-30: 10 h). Once both messages are in the log the output is
  # complete, so the run is stopped. Its own session makes the kill reach
  # all sub-processes; the qrc server detaches, it is found by its cwd.
  setsid quantus -cmd quantus.ccl < /dev/null > "$LOG" 2>&1 &
  QPID=$!
  while kill -0 "$QPID" 2>/dev/null; do
    if grep -q 'EXTHPY-176' "$LOG" 2>/dev/null && grep -q 'QRC_UTIL-10' "$LOG" 2>/dev/null; then
      echo "  Quantus hangs after 'output generation completed' (QRC_UTIL-10): stopped"
      kill -TERM -- "-$QPID" 2>/dev/null
      for p in $(pgrep -u "$(id -u)" -x qrc); do
        [ "$(readlink "/proc/$p/cwd" 2>/dev/null)" = "$BUILD_ROOT" ] && kill -TERM "$p" 2>/dev/null
      done
      break
    fi
    sleep 10
  done
  wait "$QPID" 2>/dev/null
  # With several corners Quantus 26.10 appends the temperature as well:
  # cc_chip_top_rc_max_125.spef. Tempus (03b_rv64_sta.tcl) expects
  # cc_chip_top_<corner>.spef.
  for c in $CORNERS; do
    for f in ./"${DESIGN_TOP}_${c}"_*.spef; do
      [ -e "$f" ] && mv -f "$f" "${DESIGN_TOP}_$c.spef"
    done
  done
else
  echo "=== [quantus] 2/3 Quantus engine inside Innovus in $BUILD_ROOT"
  ln -sfn "$ROUTED_DB" "${DESIGN_TOP}_final.db"
  printf 'source %s\nexit\n' "$TCL_DIR/03a_rv64_rcx_innovus.tcl" > rcx.tcl
  LOG="$BUILD_ROOT/rcx.log"
  innovus -batch -files rcx.tcl -log rcx -overwrite < /dev/null > /dev/null 2>&1
fi

# ------------------------------------------------------------------------
# 3. Evaluate
# ------------------------------------------------------------------------
echo "=== [quantus] 3/3 result"
RC=0
# Quantus: "ERROR (EXTxxx-nnn)", Innovus: "**ERROR: (IMPxxx-nnn)"
if grep -qE '^\*\*ERROR|^ *ERROR \(' "$LOG" 2>/dev/null; then
  grep -E '^\*\*ERROR|^ *ERROR \(' "$LOG" | head -10
  RC=1
fi
for c in $CORNERS; do
  f="${DESIGN_TOP}_$c.spef"
  if [ -s "$f" ]; then
    printf '  %-26s %6s nets\n' "$f" "$(grep -c '^\*D_NET' "$f")"
  else
    echo "  $f missing"
    RC=1
  fi
done
if [ $RC -ne 0 ]; then
  others="$(ls ./*.spef* 2>/dev/null | tr '\n' ' ')"
  [ -n "$others" ] && echo "  SPEF files written instead: $others (rename to ${DESIGN_TOP}_<corner>.spef)"
fi
if [ "$ENGINE" = "quantus" ]; then
  # Expected: LOCKED*/POLY1 not in the QRC file (EXTGRMP-330/605), no GDS
  # (EXTGRMP-414/184: cells as LEF obstructions), SPRAM without SITE
  # (EXTGRMP-766), unrouted = pad nets on the pad pin (EXTGRMP-574).
  echo "  warnings: $(grep -oE '^WARNING \([A-Z]+-[0-9]+\)' "$LOG" | sed 's/WARNING (//; s/)//' \
                       | sort | uniq -c | awk '{printf "%s%s x%s", (NR>1?", ":""), $2, $1}')"
fi
echo "--- log: $LOG"

if [ $RC -eq 0 ]; then
  echo "PASS  RC extraction of $DESIGN_TOP ($ENGINE), next: ./scripts/sta/sta.sh -b"
else
  echo "FAIL  RC extraction of $DESIGN_TOP ($ENGINE), see $LOG"
fi
exit $RC
