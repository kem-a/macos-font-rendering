#!/usr/bin/env bash
# One test case. Started by run.sh inside a sandbox; do not run it directly.
set -uo pipefail
T="$(cd "$(dirname "$0")" && pwd)"
SETUP="$(cd "$T/.." && pwd)/setup"
S="$SETUP"
OLD="${MFR_OLD:-}"
STATE="$HOME/.local/state/macos-font-rendering/snapshots"
PASS=0; FAIL=0
check() { local d="$1"; shift; if "$@"; then echo "  PASS $d"; PASS=$((PASS+1)); else echo "  FAIL $d"; FAIL=$((FAIL+1)); fi; }
eq() { [ "$1" = "$2" ] || { echo "     got [$1] want [$2]"; return 1; }; }
fp() { (cd "$HOME" && find . \( -path ./.local/state -o -path ./.cache -o -path ./.config/dconf \) -prune -o -type f -print | sort | while read -r f; do echo "$f $(sha256sum < "$f" | cut -c1-16)"; done; dconf dump /); }
nsnaps() { find "$STATE" -mindepth 1 -maxdepth 1 -type d ! -name '.tmp*' 2>/dev/null | wc -l; }
run() { echo "  \$ setup $*"; bash "$S" "$@" > "$HOME/../out.txt" 2>&1; local rc=$?; sed 's/^/     | /' "$HOME/../out.txt" | sed 's/\x1b\[[0-9;]*m//g'; return $rc; }
key() { dconf read "/org/gnome/desktop/interface/$1"; }
lgfiles() { find "$HOME/.config/fontconfig/conf.d" -name '*lucidglyph*' 2>/dev/null | wc -l; }

# Isolation guard: abort before any write unless HOME is the sandbox and
# dconf is the sandbox's empty one.
if [ -z "${MFR_SANDBOX:-}" ] || [[ "$HOME" != "$MFR_SANDBOX"/* ]] ||
   [ -n "$(dconf read /org/gnome/desktop/interface/font-name)" ]; then
  echo "NOT ISOLATED, aborting"; exit 99
fi

case "$1" in
clean-install-remove)
  START="$(fp)"
  run install -y; check "install exits 0" [ $? -eq 0 ]
  check "font-hinting set" eq "$(key font-hinting)" "'slight'"
  check "fonts untouched without --font" eq "$(key font-name)|$(key document-font-name)|$(dconf read /org/gnome/desktop/wm/preferences/titlebar-font)" "||"
  check "web fonts darkened by default" eq "$(grep -c '<match target="pattern">' "$HOME/.config/fontconfig/fonts.conf")" 0
  check "fontconfig accepts fonts.conf" eq "$(fc-match sans-serif 2>&1 >/dev/null | grep -c 'Fontconfig error')" 0
  check "rgba-order untouched" eq "$(key font-rgba-order)" ""
  check "freetype.conf written" grep -q 'no-stem-darkening=0' "$HOME/.config/environment.d/freetype.conf"
  check "fonts.conf written" grep -q hintslight "$HOME/.config/fontconfig/fonts.conf"
  check "5 lucidglyph rules" eq "$(lgfiles)" 5
  check "no embolden rule" [ ! -e "$HOME/.config/fontconfig/conf.d/20-lucidglyph-embolden.conf" ]
  check "lucidglyph metadata" eq "$(cat "$HOME/.local/share/lucidglyph/version" 2>/dev/null)" 0.16.1
  check "blacklist recorded" grep -q embolden "$HOME/.local/share/lucidglyph/modules_blacklist"
  check "freetype module blacklisted" grep -q 'environment/lucidglyph-freetype-properties.conf' "$HOME/.local/share/lucidglyph/modules_blacklist"
  check "CFF curve in environment.d" grep -q 'cff:darkening-parameters=500,400,1000,400,2500,400,4000,0' "$HOME/.config/environment.d/freetype.conf"
  check "no FREETYPE_PROPERTIES in .zprofile" eq "$(grep -c FREETYPE_PROPERTIES "$HOME/.zprofile")" 0
  check "Qt variable still in .zprofile" grep -q 'QT_NO_SYNTHESIZED_BOLD=1' "$HOME/.zprofile"
  check "zprofile block" grep -q 'START OF LUCIDGLYPH' "$HOME/.zprofile"
  check "1 snapshot" eq "$(nsnaps)" 1
  check "snapshot is pre-install" grep -q 'state=not-installed' "$STATE"/*/meta
  run status; check "status says Installed" grep -q 'Installed' "$HOME/../out.txt"
  check "status: remove restores snapshot" grep -q 'remove would restore snapshot' "$HOME/../out.txt"
  run remove -y; check "remove exits 0" [ $? -eq 0 ]
  check "back to the start (files + dconf)" eq "$(fp)" "$START"
  check "no lucidglyph dir" [ ! -e "$HOME/.local/share/lucidglyph" ]
  check "no .zprofile" [ ! -e "$HOME/.zprofile" ]
  run status; check "status says Not installed" grep -q 'Not installed' "$HOME/../out.txt"
  run remove -y; check "second remove: nothing to do" grep -q 'Nothing to do' "$HOME/../out.txt"
  ;;

legacy-installed-no-snapshot)
  DCONF0="$(dconf dump /)"
  # Reproduce this machine: installed by the old script, tuned by hand, no state.
  echo "  (old script install)"; bash "$OLD" install < /dev/null > /dev/null 2>&1; check "old install ok" [ $? -eq 0 ]
  rm -rf "$HOME/.local/state/macos-font-rendering"
  dconf write /org/gnome/desktop/interface/font-hinting "'none'"
  dconf write /org/gnome/desktop/interface/font-rgba-order "'rgba'"
  dconf write /org/gnome/desktop/interface/font-name "'SF Pro Text Medium 11'"
  dconf write /org/gnome/desktop/interface/monospace-font-name "'SF Mono Medium 10'"
  dconf reset /org/gnome/desktop/interface/font-antialiasing
  run status; check "status says Installed" grep -q 'Installed' "$HOME/../out.txt"
  check "status flags hinting mismatch" grep -q "GNOME hinting is 'none' but fontconfig uses 'slight'" "$HOME/../out.txt"
  check "status: remove goes to defaults" grep -q 'remove would return to stock defaults' "$HOME/../out.txt"
  run remove < /dev/null; check "remove without -y refuses when not interactive" [ $? -ne 0 ]
  check "nothing changed after refusal" eq "$(key font-hinting)" "'none'"
  check "no snapshot after refusal" eq "$(nsnaps)" 0
  run remove -y; check "remove exits 0" [ $? -eq 0 ]
  check "dconf back to defaults" eq "$(dconf dump /)" "$DCONF0"
  check "no tracked files left" eq "$(find "$HOME/.config" "$HOME/.local/share" -path "$HOME/.config/dconf" -prune -o -type f -print 2>/dev/null | wc -l)" 0
  check "no .zprofile" [ ! -e "$HOME/.zprofile" ]
  check "1 undo snapshot (before-remove, installed)" eq "$(nsnaps):$(grep -h '^state=' "$STATE"/*/meta)" "1:state=installed"
  run restore 1 -y; check "restore undo snapshot exits 0" [ $? -eq 0 ]
  check "tuned hinting back" eq "$(key font-hinting)" "'none'"
  check "tuned font back" eq "$(key font-name)" "'SF Pro Text Medium 11'"
  check "lucidglyph back" eq "$(lgfiles)" 5
  check "zprofile block back" grep -q 'START OF LUCIDGLYPH' "$HOME/.zprofile"
  ;;

snapshots)
  dconf write /org/gnome/desktop/interface/font-name "'Cantarell 11'"
  run save first label; check "save 1" eq "$(nsnaps)" 1
  dconf write /org/gnome/desktop/interface/font-name "'Inter 12'"
  run save second; check "save 2" eq "$(nsnaps)" 2
  run list; check "list shows label" grep -q 'first label' "$HOME/../out.txt"
  run --version; check "--version prints the version" eq "$(cat "$HOME/../out.txt")" "macos-font-rendering v1.1.0"
  run -V; check "-V prints the version" eq "$(cat "$HOME/../out.txt")" "macos-font-rendering v1.1.0"
  run restore 1 -y; check "restore by number" eq "$(key font-name)" "'Cantarell 11'"
  check "auto snapshot before restore" eq "$(nsnaps)" 3
  ID2="$(find "$STATE" -mindepth 1 -maxdepth 1 -type d ! -name '.tmp*' -printf '%f\n' | sort | sed -n 2p)"
  run restore "$ID2" -y; check "restore by ID" eq "$(key font-name)" "'Inter 12'"
  run restore 99 -y; check "bad number refused" [ $? -ne 0 ]
  run restore ../../etc -y; check "path-like id refused" [ $? -ne 0 ]
  check "bad ids left font alone" eq "$(key font-name)" "'Inter 12'"
  N="$(nsnaps)"; run delete 1 -y; check "delete" eq "$(nsnaps)" $((N-1))
  run restore "$ID2" -y; check "restoring current state: nothing to do" grep -q 'Nothing to do' "$HOME/../out.txt"
  ;;

profile-edits-survive)
  printf 'export FOO=1\n' > "$HOME/.zprofile"
  mkdir -p "$HOME/.config/fontconfig"; printf '<fontconfig><!-- mine --></fontconfig>\n' > "$HOME/.config/fontconfig/fonts.conf"
  run install -y; check "install ok" [ $? -eq 0 ]
  check "block appended, FOO kept" eq "$(head -1 "$HOME/.zprofile")" "export FOO=1"
  printf 'alias ll="ls -l"\n' >> "$HOME/.zprofile"
  run install -y; check "re-install ok (lucidglyph reinstall path)" [ $? -eq 0 ]
  check "pre-install snapshot not duplicated by re-install" eq "$(grep -l 'state=not-installed' "$STATE"/*/meta | wc -l)" 1
  check "still one block" eq "$(grep -c 'START OF LUCIDGLYPH' "$HOME/.zprofile")" 1
  run remove -y; check "remove ok" [ $? -eq 0 ]
  check "user lines kept, block gone" eq "$(cat "$HOME/.zprofile")" $'export FOO=1\nalias ll="ls -l"'
  check "own fonts.conf restored" grep -q 'mine' "$HOME/.config/fontconfig/fonts.conf"
  ;;

checksum-fail)
  START="$(fp)"
  sed 's/^LUCIDGLYPH_SHA256=.*/LUCIDGLYPH_SHA256="0000"/' "$S" > "$HOME/../bad.sh"
  S="$HOME/../bad.sh"
  run install -y; check "install fails on checksum" [ $? -ne 0 ]
  check "says checksum" grep -q 'checksum' "$HOME/../out.txt"
  check "nothing changed, no snapshot" eq "$(fp):$(nsnaps)" "$START:0"
  ;;
failed-install-then-remove)
  START="$(fp)"
  sed 's/ install <<< / bogus <<< /' "$S" > "$HOME/../fail.sh"
  S="$HOME/../fail.sh"
  run install -y; check "broken install fails" [ $? -ne 0 ]
  run status; check "status says Partly installed" grep -q 'Partly installed' "$HOME/../out.txt"
  S="$SETUP"
  run install -y; check "real install ok" [ $? -eq 0 ]
  check "pre-install snapshots: not-installed + partial" eq "$(grep -h '^state=' "$STATE"/*/meta | sort | tr '\n' ' ')" "state=not-installed state=partial "
  run remove -y; check "remove ok" [ $? -eq 0 ]
  check "remove picked the clean snapshot: back to start" eq "$(fp)" "$START"
  ;;

upgrade-from-0.15.0)
  START="$(fp)"
  ZP="$HOME/.zprofile"; ENVF="$HOME/.config/environment.d/freetype.conf"
  echo "  (old script installs lucidglyph 0.15.0)"; bash "$OLD" install < /dev/null > /dev/null 2>&1; check "old install ok" [ $? -eq 0 ]
  check "0.15.0 installed" eq "$(cat "$HOME/.local/share/lucidglyph/version")" 0.15.0
  run install -y; check "upgrade exits 0" [ $? -eq 0 ]
  check "version 0.16.1" eq "$(cat "$HOME/.local/share/lucidglyph/version")" 0.16.1
  check "one 0.16.1 block in .zprofile" eq "$(grep -c 'START OF LUCIDGLYPH' "$ZP"):$(grep -c 'START OF LUCIDGLYPH 0.16.1' "$ZP")" "1:1"
  check "upgrade drops FREETYPE_PROPERTIES from .zprofile" eq "$(grep -c FREETYPE_PROPERTIES "$ZP")" 0
  check "new darkening in environment.d" grep -q '500,400,1000,400' "$ENVF"
  check "no old darkening left" eq "$(cat "$ZP" "$ENVF" | grep -c '500,500,1000,500')" 0
  check "no embolden rule" [ ! -e "$HOME/.config/fontconfig/conf.d/20-lucidglyph-embolden.conf" ]
  run restore 1 -y; check "restore pre-upgrade snapshot" [ $? -eq 0 ]
  check "back to 0.15.0" eq "$(cat "$HOME/.local/share/lucidglyph/version")" 0.15.0
  check "one 0.15.0 block" eq "$(grep -c 'START OF LUCIDGLYPH' "$ZP"):$(grep -c 'START OF LUCIDGLYPH 0.15.0' "$ZP")" "1:1"
  run remove -y; check "remove exits 0" [ $? -eq 0 ]
  check "no clean snapshot, so stock defaults: back to start" eq "$(fp)" "$START"
  ;;

font-option)
  START="$(fp)"
  run install -y --font='Adwaita Sans'; check "install --font exits 0" [ $? -eq 0 ]
  check "UI font" eq "$(key font-name)" "'Adwaita Sans 11'"
  check "document font" eq "$(key document-font-name)" "'Adwaita Sans 11'"
  check "titlebar font" eq "$(dconf read /org/gnome/desktop/wm/preferences/titlebar-font)" "'Adwaita Sans Bold 11'"
  check "monospace untouched" eq "$(key monospace-font-name)" ""
  run remove -y; check "remove exits 0" [ $? -eq 0 ]
  check "back to the start" eq "$(fp)" "$START"
  run install -y --font='No Such Font Xyz'; check "missing font refused" [ $? -ne 0 ]
  check "says not installed" grep -q "is not installed" "$HOME/../out.txt"
  check "nothing changed, no new snapshot" eq "$(fp):$(nsnaps)" "$START:2"
  run remove -y --font='Adwaita Sans'; check "--font refused for remove" [ $? -ne 0 ]
  run install -y --web-font=maybe; check "bad --web-font value refused" [ $? -ne 0 ]
  ;;

web-font-off)
  run install -y --web-font=off; check "install --web-font=off exits 0" [ $? -eq 0 ]
  check "4 rendering rules for installed fonts only" eq "$(grep -c '<match target="pattern">' "$HOME/.config/fontconfig/fonts.conf")" 4
  check "fontconfig accepts fonts.conf" eq "$(fc-match sans-serif 2>&1 >/dev/null | grep -c 'Fontconfig error')" 0
  check "fontconfig still hints installed fonts" eq "$(fc-match -f '%{hintstyle}' sans-serif | cut -d, -f1)" 1
  run status; check "status says web fonts not darkened" grep -q 'web fonts not darkened' "$HOME/../out.txt"
  run install -y; check "plain install switches back" eq "$(grep -c '<match target="pattern">' "$HOME/.config/fontconfig/fonts.conf")" 0
  run status; check "status no longer says it" eq "$(grep -c 'web fonts not darkened' "$HOME/../out.txt")" 0
  ;;

interactive)
  pty() { local ans="$1"; shift; python3 -I "$T/pty_drive.py" "$ans" bash "$S" "$@" > "$HOME/../out.txt" 2>&1; local rc=$?; sed 's/\x1b\[[0-9;]*m//g; s/\r//g' "$HOME/../out.txt" | sed 's/^/     | /' | tail -4; return $rc; }
  run install -y > /dev/null; N="$(nsnaps)"
  echo "  (pty) remove, answer n"; pty n remove; check "n: exits non-zero" [ $? -ne 0 ]
  check "n: says Cancelled" grep -q 'Cancelled' "$HOME/../out.txt"
  check "n: still installed, no new snapshot" eq "$(key font-hinting):$(nsnaps)" "'slight':$N"
  echo "  (pty) remove, end of input"; pty EOF remove; check "EOF: exits non-zero" [ $? -ne 0 ]
  check "EOF: says Cancelled, no trap noise" eq "$(grep -c Cancelled "$HOME/../out.txt"):$(grep -c 'failed at line' "$HOME/../out.txt")" "1:0"
  check "EOF: nothing changed" eq "$(key font-hinting):$(nsnaps)" "'slight':$N"
  echo "  (pty) remove, answer y"; pty y remove; check "y: exits 0" [ $? -eq 0 ]
  check "y: removed, one undo snapshot" eq "$(key font-hinting):$(nsnaps)" ":$((N+1))"
  echo "  (pty) restore, pick 2, answer y"; pty 2,y restore; check "pick by number exits 0" [ $? -eq 0 ]
  check "picked snapshot 2 (installed) restored" eq "$(key font-hinting)" "'slight'"
  echo "  (pty) restore, end of input at the pick"; pty EOF restore; check "EOF at pick cancels" grep -q 'Cancelled' "$HOME/../out.txt"
  ;;
esac
echo "  RESULT $1: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
