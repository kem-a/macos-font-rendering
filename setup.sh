#!/usr/bin/env bash
#
# macOS-like font rendering for GNOME (Wayland / HiDPI).
#
# Target reference machine:
#   GNOME 50 Wayland, 4K laptop panel 3072x1920, ~236 dpi, 1.6 fractional scale.
#
# Usage:
#   ./setup.sh [install]   Snapshot current state, then apply the tweaks.
#   ./setup.sh save        Snapshot current state only — apply nothing.
#   ./setup.sh remove      Restore the exact state captured at install time.
#   ./setup.sh status      Show whether a snapshot exists and what it holds.
#
# 'install' takes a 1:1 snapshot the FIRST time it runs (re-running keeps the
# original snapshot). 'remove' reverts everything back to that snapshot.
# Log out / back in after either command.
#
set -euo pipefail

# --- Config -----------------------------------------------------------------
LUCIDGLYPH_VERSION="0.15.0"
FREETYPE_PROPERTIES_VALUE='autofitter:no-stem-darkening=0 autofitter:darkening-parameters=500,500,1000,500,2500,500,4000,0 cff:no-stem-darkening=0 type1:no-stem-darkening=0 t1cid:no-stem-darkening=0'
UI_FONT="SF Pro Text 11"
DOC_FONT="SF Pro Text 11"
TITLE_FONT="SF Pro Display Semibold 11"
MONO_FONT="SF Mono 11"

ENV_FILE="$HOME/.config/environment.d/freetype.conf"
FONTS_FILE="$HOME/.config/fontconfig/fonts.conf"
EMBOLDEN_FILE="$HOME/.config/fontconfig/conf.d/20-lucidglyph-embolden.conf"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/macos-font-rendering"

# GNOME keys we touch: name -> dconf path
declare -A DCONF_KEYS=(
  [font-antialiasing]=/org/gnome/desktop/interface/font-antialiasing
  [font-hinting]=/org/gnome/desktop/interface/font-hinting
  [font-name]=/org/gnome/desktop/interface/font-name
  [document-font-name]=/org/gnome/desktop/interface/document-font-name
  [monospace-font-name]=/org/gnome/desktop/interface/monospace-font-name
  [titlebar-font]=/org/gnome/desktop/wm/preferences/titlebar-font
)

# --- Pretty output ----------------------------------------------------------
info() { printf '\033[1;34m::\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m ✓\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m ! \033[0m%s\n' "$*"; }
die()  { printf '\033[1;31m ✗\033[0m %s\n' "$*" >&2; exit 1; }

lucid_installed() { compgen -G "$HOME/.config/fontconfig/conf.d/*lucidglyph*" >/dev/null 2>&1; }

# Download + extract the pinned lucidglyph into a temp dir; echo the dir.
fetch_lucidglyph() {
  local dir; dir="$(mktemp -d)"
  curl -fsSL "https://github.com/maximilionus/lucidglyph/archive/refs/tags/v${LUCIDGLYPH_VERSION}.tar.gz" \
    -o "$dir/lg.tar.gz"
  mkdir -p "$dir/lg"
  tar -xzf "$dir/lg.tar.gz" -C "$dir/lg" --strip-components=1
  echo "$dir/lg"
}

# ===========================================================================
# SNAPSHOT
# ===========================================================================
save_state() {
  if [ -f "$STATE/meta" ]; then
    info "Snapshot already exists at $STATE — keeping the original (not overwriting)"
    return 0
  fi
  info "Saving current settings to $STATE"
  mkdir -p "$STATE/dconf" "$STATE/files"

  # GNOME keys (empty file == key was unset / at default)
  if command -v dconf >/dev/null 2>&1; then
    for name in "${!DCONF_KEYS[@]}"; do
      dconf read "${DCONF_KEYS[$name]}" > "$STATE/dconf/$name" || true
    done
  else
    warn "dconf not found — GNOME settings will not be snapshotted"
  fi

  # Config files (record whether each existed, and back up the contents)
  local env_existed=no fonts_existed=no embolden_existed=no lucid_was=no
  if [ -f "$ENV_FILE" ];      then cp "$ENV_FILE"      "$STATE/files/freetype.conf";               env_existed=yes;      fi
  if [ -f "$FONTS_FILE" ];    then cp "$FONTS_FILE"    "$STATE/files/fonts.conf";                   fonts_existed=yes;    fi
  if [ -f "$EMBOLDEN_FILE" ]; then cp "$EMBOLDEN_FILE" "$STATE/files/20-lucidglyph-embolden.conf"; embolden_existed=yes; fi
  lucid_installed && lucid_was=yes

  cat > "$STATE/meta" <<EOF
ENV_EXISTED=$env_existed
FONTS_EXISTED=$fonts_existed
EMBOLDEN_EXISTED=$embolden_existed
LUCIDGLYPH_WAS_INSTALLED=$lucid_was
VERSION=$LUCIDGLYPH_VERSION
SAVED_AT="$(date -Is)"
EOF
  ok "snapshot saved (env_existed=$env_existed, fonts_existed=$fonts_existed, embolden_existed=$embolden_existed, lucidglyph_was_installed=$lucid_was)"
}

# ===========================================================================
# INSTALL
# ===========================================================================
do_install() {
  save_state

  # 1. Fonts present?
  info "Checking for the Apple SF fonts"
  local missing=0
  for f in "SF Pro Text" "SF Pro Display" "SF Mono"; do
    if fc-list | grep -qi "$f"; then ok "found: $f"
    else warn "missing: $f  (install Apple 'SF' fonts, e.g. into /usr/share/fonts/apple_fonts/)"; missing=1; fi
  done
  [ "$missing" -eq 1 ] && warn "Rendering still applies; fonts fall back until the SF fonts exist."

  # 2. GNOME interface fonts + rendering
  if command -v gsettings >/dev/null 2>&1; then
    info "Applying GNOME gsettings"
    gsettings set org.gnome.desktop.interface font-antialiasing 'grayscale'
    gsettings set org.gnome.desktop.interface font-hinting      'slight'
    gsettings set org.gnome.desktop.interface font-name          "$UI_FONT"
    gsettings set org.gnome.desktop.interface document-font-name "$DOC_FONT"
    gsettings set org.gnome.desktop.interface monospace-font-name "$MONO_FONT"
    gsettings set org.gnome.desktop.wm.preferences titlebar-font  "$TITLE_FONT"
    ok "gsettings applied"
  else
    warn "gsettings not found — skipping GNOME settings"
  fi

  # 3. FreeType stem-darkening for the whole Wayland session
  info "Writing $ENV_FILE"
  mkdir -p "$(dirname "$ENV_FILE")"
  printf 'FREETYPE_PROPERTIES="%s"\n' "$FREETYPE_PROPERTIES_VALUE" > "$ENV_FILE"
  ok "environment.d written"

  # 4. Fontconfig: grayscale + slight (Qt / Chromium / Electron)
  info "Writing $FONTS_FILE"
  mkdir -p "$(dirname "$FONTS_FILE")"
  cat > "$FONTS_FILE" <<'FONTCONF'
<?xml version='1.0'?>
<!DOCTYPE fontconfig SYSTEM 'urn:fontconfig:fonts.dtd'>
<fontconfig>
 <!-- Artificial oblique for fonts without an italic or oblique version -->
 <match target="font">
  <test name="slant">
   <const>roman</const>
  </test>
  <test compare="not_eq" name="slant" target="pattern">
   <const>roman</const>
  </test>
  <edit mode="assign" name="matrix">
   <times>
    <name>matrix</name>
    <matrix>
     <double>1</double>
     <double>0.2</double>
     <double>0</double>
     <double>1</double>
    </matrix>
   </times>
  </edit>
  <edit mode="assign" name="slant">
   <const>oblique</const>
  </edit>
  <edit mode="assign" name="embeddedbitmap">
   <bool>false</bool>
  </edit>
 </match>
 <!-- Synthetic emboldening for fonts that do not have a bold face -->
 <match target="font">
  <test compare="less_eq" name="weight">
   <const>medium</const>
  </test>
  <test compare="more_eq" name="weight" target="pattern">
   <const>bold</const>
  </test>
  <edit mode="assign" name="embolden">
   <bool>true</bool>
  </edit>
  <edit mode="assign" name="weight">
   <const>bold</const>
  </edit>
 </match>
 <!-- macOS-like rendering: grayscale AA + slight hinting -->
 <match target="font">
  <edit mode="assign" name="hinting">
   <bool>true</bool>
  </edit>
 </match>
 <match target="font">
  <edit mode="assign" name="hintstyle">
   <const>hintslight</const>
  </edit>
 </match>
 <match target="font">
  <edit mode="assign" name="rgba">
   <const>none</const>
  </edit>
 </match>
 <match target="font">
  <edit mode="assign" name="antialias">
   <bool>true</bool>
  </edit>
 </match>
</fontconfig>
FONTCONF
  ok "fonts.conf written"

  # 5. lucidglyph
  info "Installing lucidglyph ${LUCIDGLYPH_VERSION} (per-user, no sudo)"
  local lg; lg="$(fetch_lucidglyph)"
  set +o pipefail
  yes | "$lg/lucidglyph.sh" --user install
  local rc=$?
  set -o pipefail
  rm -rf "$(dirname "$lg")"
  [ "$rc" -eq 0 ] || die "lucidglyph installer exited with $rc"
  ok "lucidglyph installed"

  # 6. Drop lucidglyph's crude embolden fallback.
  # It force-embolds every glyph under 14px, stacking on top of the gamma
  # stem-darkening — too heavy at small sizes (notably web text in WebKitGTK
  # / Epiphany). macOS uses gamma darkening only, no emboldening.
  if [ -f "$EMBOLDEN_FILE" ]; then
    info "Removing lucidglyph embolden fallback ($(basename "$EMBOLDEN_FILE"))"
    rm -f "$EMBOLDEN_FILE"
    command -v fc-cache >/dev/null 2>&1 && fc-cache -f >/dev/null 2>&1 || true
    ok "embolden fallback removed"
  fi

  echo
  ok "Install complete."
  warn "Log out and back in (or reboot) so FREETYPE_PROPERTIES loads into running apps."
}

# ===========================================================================
# REMOVE / REVERT
# ===========================================================================
do_remove() {
  [ -f "$STATE/meta" ] || die "No snapshot found at $STATE — nothing to revert to."
  # shellcheck source=/dev/null
  source "$STATE/meta"
  info "Reverting to snapshot from ${SAVED_AT:-unknown}"

  # 1. GNOME keys
  if command -v dconf >/dev/null 2>&1; then
    info "Restoring GNOME settings"
    for name in "${!DCONF_KEYS[@]}"; do
      local path="${DCONF_KEYS[$name]}" f="$STATE/dconf/$name"
      if [ -s "$f" ]; then dconf write "$path" "$(cat "$f")"
      else dconf reset "$path"; fi
    done
    ok "GNOME settings restored"
  fi

  # 2. environment.d
  if [ "${ENV_EXISTED:-no}" = yes ]; then
    cp "$STATE/files/freetype.conf" "$ENV_FILE"; ok "restored $ENV_FILE"
  else
    rm -f "$ENV_FILE"; ok "removed $ENV_FILE (did not exist before)"
  fi

  # 3. fontconfig
  if [ "${FONTS_EXISTED:-no}" = yes ]; then
    cp "$STATE/files/fonts.conf" "$FONTS_FILE"; ok "restored $FONTS_FILE"
  else
    rm -f "$FONTS_FILE"; ok "removed $FONTS_FILE (did not exist before)"
  fi

  # 4. lucidglyph — only remove it if WE installed it
  if [ "${LUCIDGLYPH_WAS_INSTALLED:-no}" = yes ]; then
    info "lucidglyph was present before install — leaving it untouched"
    # We deleted its embolden fallback on install; put it back if it was there.
    if [ "${EMBOLDEN_EXISTED:-no}" = yes ] && [ -f "$STATE/files/20-lucidglyph-embolden.conf" ]; then
      cp "$STATE/files/20-lucidglyph-embolden.conf" "$EMBOLDEN_FILE"
      command -v fc-cache >/dev/null 2>&1 && fc-cache -f >/dev/null 2>&1 || true
      ok "restored embolden fallback"
    fi
  elif lucid_installed; then
    info "Removing lucidglyph (per-user)"
    local lg; lg="$(fetch_lucidglyph)"
    set +o pipefail
    yes | "$lg/lucidglyph.sh" --user remove
    local rc=$?
    set -o pipefail
    rm -rf "$(dirname "$lg")"
    [ "$rc" -eq 0 ] && ok "lucidglyph removed" || warn "lucidglyph remove exited $rc — run './lucidglyph.sh --user remove' manually"
  fi

  rm -rf "$STATE"
  echo
  ok "Revert complete — back to the captured state."
  warn "Log out and back in (or reboot) to apply."
}

# ===========================================================================
# STATUS
# ===========================================================================
do_status() {
  if [ -f "$STATE/meta" ]; then
    info "Snapshot present: $STATE"
    cat "$STATE/meta"
  else
    info "No snapshot — install has not run (or was already reverted)."
  fi
}

usage() {
  # Print the leading comment block (skip the shebang, stop at the first code line).
  awk 'NR>1 { if ($0 !~ /^#/) exit; sub(/^# ?/, ""); print }' "$0"
}

# --- Dispatch ---------------------------------------------------------------
for bin in curl tar; do command -v "$bin" >/dev/null 2>&1 || die "'$bin' is required"; done

case "${1:-install}" in
  install)                 do_install ;;
  save|snapshot)           save_state ;;
  remove|revert|uninstall) do_remove ;;
  status)                  do_status ;;
  -h|--help|help)          usage ;;
  *) usage; die "unknown command: $1" ;;
esac
