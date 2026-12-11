#!/usr/bin/env bash
# Tests for ./setup. Each test runs in a throwaway sandbox: a fake HOME, its
# own runtime dir and a private D-Bus session with its own dconf, so the real
# desktop settings are never touched. Needs network: install downloads
# lucidglyph.
#
# Usage: tests/run.sh [TEST...]
set -u
T="$(cd "$(dirname "$0")" && pwd)"
ALL=(clean-install-remove legacy-installed-no-snapshot snapshots profile-edits-survive
     checksum-fail failed-install-then-remove upgrade-from-0.15.0 font-option web-font-off interactive)
LEGACY_COMMIT=3e8030a   # setup.sh before the snapshot rework, for the legacy test

for bin in dbus-run-session dconf gsettings python3 git curl; do
  command -v "$bin" >/dev/null 2>&1 || { echo "missing: $bin"; exit 2; }
done
ROOT="$(mktemp -d "${TMPDIR:-/tmp}/mfr-tests.XXXXXX")"
git -C "$T/.." show "$LEGACY_COMMIT:setup.sh" > "$ROOT/old-setup.sh" || exit 2

rc=0
if [ $# -gt 0 ]; then TESTS=("$@"); else TESTS=("${ALL[@]}"); fi
for name in "${TESTS[@]}"; do
  SB="$ROOT/$name"
  mkdir -p "$SB/home" "$SB/run" "$SB/tmp"; chmod 700 "$SB/run"
  echo "== $name"
  # SHELL only tells lucidglyph which profile file to use (zsh: ~/.zprofile).
  # GIO_USE_VFS=local keeps gvfs (and its FUSE mount) out of the sandbox.
  if env -i PATH=/usr/bin:/bin HOME="$SB/home" XDG_RUNTIME_DIR="$SB/run" TMPDIR="$SB/tmp" \
       SHELL=/bin/zsh LANG=C.UTF-8 TERM=dumb GIO_USE_VFS=local MFR_SANDBOX="$SB" MFR_OLD="$ROOT/old-setup.sh" \
       dbus-run-session -- bash "$T/t.sh" "$name" 2> >(grep -vE 'dbus-daemon|connection to the bus' >&2)
  then rm -rf "$SB"
  else rc=1; echo "   sandbox kept for inspection: $SB"
  fi
done
if [ "$rc" -eq 0 ]; then rm -rf "$ROOT"; echo "All tests passed."; else echo "Some tests failed."; fi
exit "$rc"
