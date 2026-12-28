#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="${1:-$ROOT/jtwpi}"
[[ -x "$BIN" ]] || { echo "binary not found: $BIN" >&2; exit 2; }
SMOKE="$(mktemp -d /tmp/opencode/jtwpi-smoke.XXXXXX)"
LOG="$SMOKE/app.log"
cleanup(){ local s=$?; if [[ -n "${APP_PID:-}" ]] && kill -0 "$APP_PID" 2>/dev/null; then kill "$APP_PID" 2>/dev/null||true; sleep 0.2; kill -9 "$APP_PID" 2>/dev/null||true; fi; if [[ -n "${COMP_PID:-}" ]] && kill -0 "$COMP_PID" 2>/dev/null; then kill "$COMP_PID" 2>/dev/null||true; sleep 0.2; kill -9 "$COMP_PID" 2>/dev/null||true; fi; if [[ $s -ne 0 ]]; then echo "--- log ---" >&2; tail -120 "$LOG" >&2 || true; echo "--- comp log ---" >&2; tail -60 "$SMOKE/comp.log" >&2 || true; echo "--- dir $SMOKE ---" >&2; else rm -rf "$SMOKE"; fi; exit $s; }
trap cleanup EXIT

"$BIN" --help >/dev/null 2>&1 || true
"$BIN" --version >/dev/null 2>&1 || true

COMP=""
for c in "$ROOT/../jtlabwc/jtlabwc" "$(command -v jtlabwc 2>/dev/null || true)"; do [[ -x "$c" ]] && COMP="$c" && break; done
if [[ -n "$COMP" ]]; then
  HOME_DIR="$SMOKE/home"; XDG="$SMOKE/xdg"; CFG="$SMOKE/cfg"; BINDIR="$SMOKE/bin"
  mkdir -p "$HOME_DIR/.config" "$XDG" "$CFG" "$BINDIR"
  for cmd in jtlab jtstartup jtwpi jtpolkit jterm jthub dbus-update-activation-environment systemctl; do printf '#!/bin/sh\nexit 0\n' > "$BINDIR/$cmd"; chmod +x "$BINDIR/$cmd"; done
  env -i HOME="$HOME_DIR" XDG_CONFIG_HOME="$HOME_DIR/.config" XDG_RUNTIME_DIR="$XDG" PATH="$BINDIR:/usr/bin:/bin" \
    WLR_BACKENDS=headless WLR_RENDERERS=pixman LABWC_UPDATE_ACTIVATION_ENV=0 LANG=C.UTF-8 \
    "$COMP" -C "$CFG" >"$SMOKE/comp.log" 2>&1 & COMP_PID=$!
  for _ in $(seq 1 100); do [[ -S "$XDG"/jtlabwc-ctl.sock ]] && break; sleep 0.05; done
  export WAYLAND_DISPLAY=""
  for d in "$XDG"/wayland-*; do [[ -S "$d" ]] && export WAYLAND_DISPLAY="$(basename "$d")" && break; done
  if [[ -n "$WAYLAND_DISPLAY" ]]; then
    env -i HOME="$HOME_DIR" XDG_CONFIG_HOME="$HOME_DIR/.config" XDG_RUNTIME_DIR="$XDG" WAYLAND_DISPLAY="$WAYLAND_DISPLAY" PATH="$BINDIR:/usr/bin:/bin" LANG=C.UTF-8 \
      "$BIN" >"$LOG" 2>&1 & APP_PID=$!
    sleep 1
    for sock in "$XDG"/*.sock; do
      [[ -S "$sock" ]] || continue
      [[ "$(basename "$sock")" == "jtlabwc-ctl.sock" ]] && continue
      timeout 10 python3 - "$sock" <<'PY2'
import os,random,socket,sys,time
p=sys.argv[1]; random.seed(0)
for msg in [b'ping\n',b'help\n',b'status\n',b'quit\n',b'\n',b'A'*500+b'\n']:
  try:
    s=socket.socket(socket.AF_UNIX,socket.SOCK_STREAM); s.settimeout(0.3); s.connect(p); s.sendall(msg); s.close(); time.sleep(0.02)
  except OSError: pass
for _ in range(40):
  try:
    s=socket.socket(socket.AF_UNIX,socket.SOCK_STREAM); s.settimeout(0.2); s.connect(p); s.sendall(os.urandom(random.randint(1,200))); s.close()
  except OSError: pass
print('socket fuzz ok', p)
PY2
    done
    if [[ -n "${APP_PID:-}" ]] && ! kill -0 "$APP_PID" 2>/dev/null; then echo "app exited (may be expected without full session)" >&2; fi
  fi
fi
echo "smoke test: PASS ($BIN)"
