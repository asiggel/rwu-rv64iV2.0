#!/bin/bash
#===============================================================================
# layout_png.sh -- picture (PNG) of the RV_NoPipeline layout (cc_chip_top)
#                  from an Innovus checkpoint, without opening a window
#
# Usage:
#   ./scripts/innovus/layout_png.sh [options]
#
# Options:
#   -s, --stage STAGE  checkpoint to show (default final):
#                        fp       floorplan, pad ring, SRAM macros, power grid
#                        place    standard cells placed
#                        cts      clock tree built
#                        route    all wires routed
#                        postopt  after post-route optimization
#                        final    fillers, metal fill (= GDS content)
#   -a, --area "X1 Y1 X2 Y2"
#                      section in um, layout coordinates (default: the whole
#                      die with a 20 um margin, "-20 -20 2620 2620")
#   -w, --width N      picture width in pixels (default 3000, max. 20000);
#                      the height follows the aspect ratio of the area
#   -o, --out FILE     output file (default
#                      build_innovus/cc_chip_top_<stage>.png)
#   -h, --help         show this help
#
# Examples:
#   ./scripts/innovus/layout_png.sh
#   ./scripts/innovus/layout_png.sh -s place -w 2000
#   ./scripts/innovus/layout_png.sh -a "2300 400 2600 1000" -o pads_right.png
#
# gui_dump_picture needs the Innovus GUI. The script starts Innovus on a
# virtual X display (xvfb-run), so no window opens; only if xvfb-run is
# missing it uses $DISPLAY (ssh -X) and the window shows up briefly.
# The picture shows the Innovus database: seal ring and logo are added later
# by scripts/tapeout/tapeout.sh and are not in it.
#
# Run ./scripts/innovus/innovus_pnr.sh (and innovus_post.sh for postopt and
# final) first. The checkpoints are read only, nothing is changed.
#
# Exit code: 0 = picture written, 1 = Innovus error / no picture,
#            2 = usage / environment error
#===============================================================================

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
INNOVUS_ROOT="${INNOVUS_ROOT:-$PROJECT_ROOT/build_innovus}"
DESIGN_TOP=cc_chip_top

STAGE="final"
AREA="-20 -20 2620 2620"
WIDTH=3000
OUT=""

usage() { sed -n '2,/^#====/p' "$0" | sed 's/^# \{0,1\}//; /^====/d'; }

checkpoint() {
  case "$1" in
    fp)      echo "${DESIGN_TOP}_fp.db" ;;
    place)   echo "${DESIGN_TOP}_placed.db" ;;
    cts)     echo "${DESIGN_TOP}_cts.db" ;;
    route)   echo "${DESIGN_TOP}_routed.db" ;;
    postopt) echo "${DESIGN_TOP}_postopt.db" ;;
    final)   echo "${DESIGN_TOP}_final.db" ;;
    *)       return 1 ;;
  esac
}

while [ $# -gt 0 ]; do
  case "$1" in
    -s|--stage) shift; STAGE="${1:?--stage needs a stage}" ;;
    -a|--area)  shift; AREA="${1:?--area needs \"X1 Y1 X2 Y2\"}" ;;
    -w|--width) shift; WIDTH="${1:?--width needs a number}" ;;
    -o|--out)   shift; OUT="${1:?--out needs a file name}" ;;
    -h|--help)  usage; exit 0 ;;
    *)          echo "ERROR: unknown option $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

if ! DB_NAME="$(checkpoint "$STAGE")"; then
  echo "ERROR: unknown stage '$STAGE' (fp | place | cts | route | postopt | final)" >&2
  exit 2
fi
DB="$INNOVUS_ROOT/$DB_NAME"
if [ ! -e "$DB" ]; then
  echo "ERROR: $DB not found -- run the Innovus flow up to '$STAGE' first" >&2
  exit 2
fi

read -r X1 Y1 X2 Y2 EXTRA <<< "$AREA"
num='^-?[0-9]+([.][0-9]+)?$'
for v in "${X1:-}" "${Y1:-}" "${X2:-}" "${Y2:-}"; do
  if ! [[ "$v" =~ $num ]]; then
    echo "ERROR: --area needs four numbers \"X1 Y1 X2 Y2\" in um, got '$AREA'" >&2
    exit 2
  fi
done
if [ -n "${EXTRA:-}" ]; then
  echo "ERROR: --area needs exactly four numbers, got '$AREA'" >&2
  exit 2
fi
if ! [[ "$WIDTH" =~ ^[0-9]+$ ]] || [ "$WIDTH" -lt 100 ] || [ "$WIDTH" -gt 20000 ]; then
  echo "ERROR: --width must be 100..20000, got '$WIDTH'" >&2
  exit 2
fi
HEIGHT="$(awk -v x1="$X1" -v y1="$Y1" -v x2="$X2" -v y2="$Y2" -v w="$WIDTH" '
  BEGIN { dx = x2 - x1; dy = y2 - y1
          if (dx <= 0 || dy <= 0) { print 0; exit }
          h = int(w * dy / dx + 0.5); print h }')"
if [ "$HEIGHT" -lt 100 ] || [ "$HEIGHT" -gt 20000 ]; then
  echo "ERROR: area '$AREA' with width $WIDTH gives height $HEIGHT (needs X2>X1, Y2>Y1, 100..20000)" >&2
  exit 2
fi

[ -z "$OUT" ] && OUT="$INNOVUS_ROOT/${DESIGN_TOP}_${STAGE}.png"
OUT_DIR="$(cd "$(dirname "$OUT")" 2>/dev/null && pwd)" || {
  echo "ERROR: directory of $OUT does not exist" >&2; exit 2; }
OUT="$OUT_DIR/$(basename "$OUT")"

if ! command -v innovus >/dev/null 2>&1; then
  echo "ERROR: 'innovus' not in PATH (Cadence environment loaded?)" >&2
  exit 2
fi
if [ -n "${DISPLAY:-}" ] && ! command -v xvfb-run >/dev/null 2>&1; then
  RUN=()
elif command -v xvfb-run >/dev/null 2>&1; then
  RUN=(xvfb-run -a -s "-screen 0 1920x1200x24")
else
  echo "ERROR: no X display and no xvfb-run -- ssh -X or install xorg-x11-server-Xvfb" >&2
  exit 2
fi

# Innovus writes logs into the current directory: run it in a temporary one
WORK="$(mktemp -d "${TMPDIR:-/tmp}/layout_png.XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
# gui_zoom fits the area into the aspect ratio of the layout window, and
# gui_dump_picture renders that whole window view (ui_view_box). So the
# view is dumped at the scale of the requested width and then cropped to
# the area with Tk. The first dump after read_db ignores the zoom (Innovus
# 26.10): a small warm-up dump comes first.
cat > "$WORK/shot.tcl" <<EOF
package require Tk
read_db $DB
gui_dump_picture warmup.png -format PNG -width 200 -height 200
gui_zoom -rect {$X1 $Y1 $X2 $Y2}
lassign [ui_view_box] vx1 vy1 vx2 vy2
set s [expr {double($WIDTH) / ($X2 - $X1)}]
set fw [expr {int(round((\$vx2 - \$vx1) * \$s))}]
set fh [expr {int(round((\$vy2 - \$vy1) * \$s))}]
if {\$fw > 20000 || \$fh > 20000} {
  puts "**ERROR: (layout_png) view \$fw x \$fh px exceeds 20000 -- smaller --width or a squarer area"
  exit 1
}
gui_dump_picture full.png -format PNG -width \$fw -height \$fh
set img [image create photo -file full.png]
set l [expr {int(round(($X1 - \$vx1) * \$s))}]
set t [expr {int(round((\$vy2 - $Y2) * \$s))}]
\$img write {$OUT} -format png -from \$l \$t [expr {\$l + $WIDTH}] [expr {\$t + $HEIGHT}]
exit
EOF

echo "=== [layout_png] $STAGE ($DB_NAME), area {$AREA} um, ${WIDTH}x${HEIGHT} px"
rm -f "$OUT"
( cd "$WORK" && "${RUN[@]}" innovus -files shot.tcl -log shot -overwrite < /dev/null > shot.out 2>&1 )

if [ -s "$OUT" ]; then
  echo "PASS  $OUT ($(du -h "$OUT" | cut -f1))"
  exit 0
fi
grep -E '^\*\*ERROR' "$WORK/shot.log" "$WORK/shot.out" 2>/dev/null | head -5
echo "FAIL  no picture written (Innovus log above)"
exit 1
