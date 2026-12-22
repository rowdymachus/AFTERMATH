#!/usr/bin/env bash
# The networked scene in a REAL window with REAL key and mouse events (virtual X screen,
# software OpenGL). No scripted input: W/E and the mouse go through the X server.
# Usage: tests/window_input.sh <godot binary> [screenshot dir]
# Needs xvfb-run, python3 with python-xlib and mss; otherwise UNVERIFIED (exit 2).
# This is a Linux virtual screen, NOT the owner's PC and not a human play test.
set -u
GODOT="$1"; SHOTS="${2:-}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [ -z "${WINDOW_INPUT_INNER:-}" ]; then
  command -v xvfb-run >/dev/null && python3 -W ignore -c "import Xlib, mss" 2>/dev/null || { echo "WINDOW INPUT: UNVERIFIED (xvfb-run / python-xlib / mss missing)"; exit 2; }
  WINDOW_INPUT_INNER=1 exec timeout 90 xvfb-run -a -s "-screen 0 960x540x24" bash "$0" "$@"
fi
T="$(mktemp -d)"; export HOME="$T/home" XDG_DATA_HOME="$T/data" LIBGL_ALWAYS_SOFTWARE=1; unset AFTERMATH_STOP_MODE
fail=0
ok()  { echo "  PASS $1"; }
bad() { echo "  FAIL $1"; fail=1; }
L="$T/log"
"$GODOT" --path "$ROOT" --rendering-driver opengl3 --audio-driver Dummy --resolution 960x540 --position 0,0 -- \
  --client --play-local --port-base $((26600 + RANDOM % 300)) --idle-stop-seconds 3 > "$L" 2>&1 & C=$!
for i in $(seq 1 200); do grep -q "welcomed as" "$L" && break; sleep 0.1; done; sleep 2
python3 -W ignore - "${SHOTS:-$T}" <<'P'
import sys, time, mss, mss.tools
from Xlib import display, X, XK
from Xlib.ext import xtest
out = sys.argv[1]; d = display.Display(); r = d.screen().root
def key(c, t):
    kc = d.keysym_to_keycode(XK.string_to_keysym(c))
    xtest.fake_input(d, X.KeyPress, kc); d.sync(); time.sleep(t); xtest.fake_input(d, X.KeyRelease, kc); d.sync(); time.sleep(.5)
def shot(n):
    with mss.mss() as s:
        i = s.grab({"left": 0, "top": 0, "width": 960, "height": 540}); mss.tools.to_png(i.rgb, i.size, output=out + "/" + n + ".png")
def turn(x, y):
    n = abs(x) // 3 + 1          # small steps: X pointer acceleration starts above 4 px
    for i in range(n):
        xtest.fake_input(d, X.MotionNotify, detail=1, x=round(x*(i+1)/n)-round(x*i/n), y=round(y*(i+1)/n)-round(y*i/n)); d.sync(); time.sleep(.012)
    time.sleep(.3)
r.warp_pointer(480, 270)
for w in r.query_tree().children:
    w.set_input_focus(X.RevertToParent, X.CurrentTime)
d.sync(); time.sleep(.3)
shot("1_spawn")
xtest.fake_input(d, X.ButtonPress, 1); xtest.fake_input(d, X.ButtonRelease, 1); d.sync(); time.sleep(.5)
turn(500, 100)          # 0.0025 rad per pixel: ~72 degrees right, to the rack
key("w", 1.2); shot("2_rack"); key("e", .05); time.sleep(.8)
turn(1400, -40)         # ~200 degrees on, to the oak
key("w", 2.4); shot("3_oak"); key("e", .05); time.sleep(.8); shot("4_chopped")
P
grep -q "take_tool by player: ok=true" "$L" && ok "mouse look + W + E: walked to the rack and took the axe" || bad "axe: $(grep 'take_tool' "$L")"
grep -q "harvest by player: ok=true .*wood=2" "$L" && ok "mouse look + W + E: walked to the oak and chopped it" || bad "oak: $(grep 'harvest' "$L")"
grep -q "ERROR" "$L" && bad "errors in the log: $(grep -m2 ERROR "$L")" || ok "no errors in the log"
S=$(grep -o "started server pid [0-9]*" "$L" | awk '{print $4}')
kill -9 $C; wait $C 2>/dev/null
for i in $(seq 1 150); do kill -0 "$S" 2>/dev/null || break; sleep 0.1; done
kill -0 "$S" 2>/dev/null && bad "server still running" || ok "client gone: its server stopped by itself when idle"
rm -rf "$T"
if [ $fail -eq 0 ]; then echo "WINDOW INPUT: PASS"; else echo "WINDOW INPUT: FAIL"; fi
exit $fail
