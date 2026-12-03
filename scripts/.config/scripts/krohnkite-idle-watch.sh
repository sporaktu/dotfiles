#!/usr/bin/env bash
# Reload Krohnkite when the machine is idle, and again when you come back after
# the screens have been off.
#
# Krohnkite can go inert (still "loaded", nothing tiles, no shortcut works)
# after outputs disappear -- see krohnkite-reload.sh. Suspend is covered by
# krohnkite-resume-watch.sh; this covers the rest: screens powering off on idle
# (DPMS) and slow drift during long sessions.
#
#  - After IDLE_SECONDS with no input: reload once. Runs before Plasma turns the
#    screens off (default 10 min), so it never reloads against missing outputs.
#  - When input returns after SCREEN_OFF_SECONDS or more: wait for the outputs to
#    come back, then reload once more.
#
# Uses swayidle, which reads KWin's ext-idle-notify protocol. Apps that inhibit
# idle (games, video players) keep it from firing, so it never reloads mid-game.
#
# Run via krohnkite-idle-watch.service.

set -euo pipefail

RELOAD="$(dirname "$(readlink -f "$0")")/krohnkite-reload.sh"
IDLE_SECONDS="${KROHNKITE_IDLE_SECONDS:-300}"
SCREEN_OFF_SECONDS="${KROHNKITE_SCREEN_OFF_SECONDS:-660}"
SETTLE_SECONDS="${KROHNKITE_RESUME_SETTLE:-5}"

command -v swayidle >/dev/null || { echo "swayidle is not installed (pacman -S swayidle)" >&2; exit 1; }

exec swayidle -w \
  timeout "$IDLE_SECONDS" "echo 'krohnkite-idle-watch: idle, reloading'; '$RELOAD' -q || echo 'krohnkite-idle-watch: reload FAILED' >&2" \
  timeout "$SCREEN_OFF_SECONDS" "true" \
    resume "echo 'krohnkite-idle-watch: back after screens were off, settling'; sleep $SETTLE_SECONDS; '$RELOAD' -q || echo 'krohnkite-idle-watch: reload FAILED' >&2"
