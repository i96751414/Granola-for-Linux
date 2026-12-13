#!/usr/bin/env bash
# Granola launcher, installed next to the Linux Electron runtime by
# granola-linux.sh. Arguments (such as granola:// sign-in URLs) pass through.
#
# --ozone-platform-hint=auto
#   Run natively on Wayland when available, otherwise X11.
#
# --disable-features=WebRtcAllowInputVolumeAdjustment
#   System audio. On Linux Granola asks Electron for a loopback source, which
#   Chromium serves from the default output's PulseAudio/PipeWire monitor. That
#   works, but Granola leaves auto gain control on for this stream (it only
#   turns it off for the mic), and Chromium's AGC then turns the monitor's
#   *source volume* down: 100% -> 8% within one recording. That volume sticks,
#   so every later recording of the other side of a call is near silent. On
#   macOS and Windows a loopback has no OS volume, so this only bites on Linux.
#   This switch stops Chromium from changing OS input volumes at all. The mic is
#   unaffected because Granola already disables AGC for it. If the volume was
#   already lowered: pactl set-source-volume @DEFAULT_MONITOR@ 100%
#
# The Electron binary is installed as "granola", not "electron": with the
# default name Electron tells the app it is unpackaged, and Granola then runs
# as a development build.
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec "$DIR/granola" --ozone-platform-hint=auto \
  --disable-features=WebRtcAllowInputVolumeAdjustment "$@"
