#!/usr/bin/env bash
#
# macOS-like font rendering for GNOME (Wayland / HiDPI).
#
# Target reference machine:
#   GNOME 50 Wayland, 4K laptop panel 3072x1920, ~236 dpi, 1.5 fractional scale.
#
# Usage: ./setup.sh COMMAND [-y]
#   install          Save a snapshot, then apply the tweaks.
#   remove           Undo install: restore the newest snapshot taken before an
#                    install, or stock defaults if there is none.
#   reset            Return to stock defaults, ignoring snapshots.
#   save [LABEL]     Save a snapshot of the current state.
#   list             List snapshots.
#   restore [ID|N]   Restore a snapshot (asks which one if not given).
#   delete ID|N      Delete a snapshot.
#   status           Show what is applied right now.
#
#   -y, --yes        Do not ask for confirmation.
#
# install, remove, reset and restore save a snapshot first, so every change
# can be undone with 'restore'. Log out and back in after a change.
#
set -Eeuo pipefail

# --- Config -----------------------------------------------------------------
LUCIDGLYPH_VERSION="0.16.1"
LUCIDGLYPH_SHA256="ab85a5db294051e67b672329383e005d19acb08ef6d819e17847d0916940811a"
LUCIDGLYPH_URL="https://github.com/maximilionus/lucidglyph/archive/refs/tags/v${LUCIDGLYPH_VERSION}.tar.gz"
# lucidglyph modules left out: its embolden rule, and its FREETYPE_PROPERTIES
# (set here instead, in environment.d, so there is one source of the value).
LG_BLACKLIST=("fontconfig/20-lucidglyph-embolden.conf" "environment/lucidglyph-freetype-properties.conf")
FREETYPE_PROPERTIES_VALUE='autofitter:no-stem-darkening=0 autofitter:darkening-parameters=500,400,1000,400,2500,400,4000,0 cff:no-stem-darkening=0 cff:darkening-parameters=500,400,1000,400,2500,400,4000,0 type1:no-stem-darkening=0 t1cid:no-stem-darkening=0'
SF_FONTS=("SF Pro Text" "SF Pro Display" "SF Mono")

# Paths relative to $HOME that snapshots cover.
ENV_REL=".config/environment.d/freetype.conf"
FONTS_REL=".config/fontconfig/fonts.conf"
CONFD_REL=".config/fontconfig/conf.d"
LG_SHARE_REL=".local/share/lucidglyph"
PROFILES=(.zprofile .bash_profile .profile)   # where lucidglyph --user writes
LG_START='^### START OF LUCIDGLYPH .* CONTENT ###$'
LG_END='^### END OF LUCIDGLYPH .* CONTENT ###$'

STATE="${XDG_STATE_HOME:-$HOME/.local/state}/macos-font-rendering"
SNAPS="$STATE/snapshots"
ID_RE='^[0-9]{8}-[0-9]{6}(-[0-9]+)?$'

# GNOME keys covered by snapshots, in display order.
KEYS=(font-antialiasing font-hinting font-rgba-order font-name document-font-name monospace-font-name titlebar-font)
declare -A DCONF_PATH=(
  [font-antialiasing]=/org/gnome/desktop/interface/font-antialiasing
  [font-hinting]=/org/gnome/desktop/interface/font-hinting
  [font-rgba-order]=/org/gnome/desktop/interface/font-rgba-order
  [font-name]=/org/gnome/desktop/interface/font-name
  [document-font-name]=/org/gnome/desktop/interface/document-font-name
  [monospace-font-name]=/org/gnome/desktop/interface/monospace-font-name
  [titlebar-font]=/org/gnome/desktop/wm/preferences/titlebar-font
)
# Values install writes. font-rgba-order is tracked but not set.
declare -A DCONF_TARGET=(
  [font-antialiasing]="'grayscale'"
  [font-hinting]="'slight'"
  [font-name]="'SF Pro Text 11'"
  [document-font-name]="'SF Pro Text 11'"
  [monospace-font-name]="'SF Mono 11'"
  [titlebar-font]="'SF Pro Display Semibold 11'"
)

# --- Helpers ----------------------------------------------------------------
info() { printf '\033[1;34m::\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m ✓\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m ! \033[0m%s\n' "$*"; }
die()  { printf '\033[1;31m ✗\033[0m %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

trap 'printf "\033[1;31m ✗\033[0m failed at line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR
WORK=""
cleanup() { if [ -n "$WORK" ]; then rm -rf "$WORK"; fi; }
trap cleanup EXIT

ASSUME_YES=0
confirm() {
  if [ "$ASSUME_YES" = 1 ]; then return 0; fi
  [ -t 0 ] || die "Not running interactively. Pass -y to confirm."
  local reply
  read -r -p "$1 [y/N] " reply || reply=""
  case "$reply" in
    [yY]|[yY][eE][sS]) ;;
    *) die "Cancelled. Nothing was changed." ;;
  esac
}

# Copy a file into place atomically, creating parent directories.
put_file() {
  mkdir -p "$(dirname "$2")"
  cp -p "$1" "$2.tmp.$$"
  mv -f "$2.tmp.$$" "$2"
}

schema_of() { local p; p="$(dirname "${DCONF_PATH[$1]}")"; p="${p#/}"; printf '%s' "${p//\//.}"; }

# Tracked files that exist now, relative to $HOME.
tracked_files() {
  local f
  for f in "$HOME/$ENV_REL" "$HOME/$FONTS_REL" "$HOME/$CONFD_REL"/*lucidglyph*; do
    if [ -f "$f" ]; then printf '%s\n' "${f#"$HOME"/}"; fi
  done
  if [ -d "$HOME/$LG_SHARE_REL" ]; then
    find "$HOME/$LG_SHARE_REL" -type f -printf '%P\n' | sed "s|^|$LG_SHARE_REL/|"
  fi
}

lg_block() { awk -v s="$LG_START" -v e="$LG_END" '$0 ~ s {f=1} f {print} f && $0 ~ e {f=0}' "$1"; }
lg_strip() { awk -v s="$LG_START" -v e="$LG_END" '$0 ~ s {f=1; next} f {if ($0 ~ e) f=0; next} {print}' "$1"; }
has_lg_block() { [ -f "$1" ] && grep -qE "$LG_START" "$1"; }

# The systemd user manager reads environment.d only when it starts or reloads,
# and it can outlive a logout. Drop the font variables it holds and reload, so
# the next login gets exactly what the files now say.
refresh_session_env() {
  if ! have systemctl || ! systemctl --user show-environment >/dev/null 2>&1; then return 0; fi
  systemctl --user unset-environment FREETYPE_PROPERTIES QT_NO_SYNTHESIZED_BOLD || true
  systemctl --user daemon-reload || true
}

detect_state() {
  local lg=0 env=0
  if [ -f "$HOME/$LG_SHARE_REL/version" ]; then lg=1; fi
  if [ -f "$HOME/$ENV_REL" ]; then env=1; fi
  case "$lg$env" in
    11) echo installed ;;
    00) echo not-installed ;;
    *)  echo partial ;;
  esac
}

# --- Snapshots --------------------------------------------------------------
# A snapshot is a directory:
#   meta           created, reason, state, gnome, label
#   dconf/<key>    the key's value; no file means the key was at its default
#   home/<path>    copies of the tracked files that existed
#   profile/<f>    lucidglyph's block from ~/<f>, if it had one
# An empty directory describes stock defaults.

meta_get() {
  if [ -f "$1/meta" ]; then sed -n "/^$2=/{s/^$2=//;p;q}" "$1/meta"; fi
}

snapshot_ids() {
  if [ -d "$SNAPS" ]; then
    find "$SNAPS" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | { grep -E "$ID_RE" || true; } | LC_ALL=C sort
  fi
}

# Newest snapshot with reason $1 (and state $2, if given).
find_snapshot() {
  local id hit=""
  while IFS= read -r id; do
    if [ "$(meta_get "$SNAPS/$id" reason)" = "$1" ] &&
       { [ -z "${2:-}" ] || [ "$(meta_get "$SNAPS/$id" state)" = "$2" ]; }; then
      hit="$id"
    fi
  done < <(snapshot_ids)
  printf '%s' "$hit"
}

# What remove restores: the newest snapshot install took before anything was
# installed; a partly installed one only if there is no such snapshot.
pre_install_snapshot() {
  local id
  id="$(find_snapshot before-install not-installed)"
  if [ -z "$id" ]; then id="$(find_snapshot before-install partial)"; fi
  printf '%s' "$id"
}

capture_state() {
  local dir="$1" key val rel p
  mkdir -p "$dir/dconf" "$dir/home" "$dir/profile"
  if have dconf; then
    for key in "${KEYS[@]}"; do
      val="$(dconf read "${DCONF_PATH[$key]}")"
      if [ -n "$val" ]; then printf '%s\n' "$val" > "$dir/dconf/$key"; fi
    done
  fi
  while IFS= read -r rel; do
    mkdir -p "$dir/home/$(dirname "$rel")"
    cp -p "$HOME/$rel" "$dir/home/$rel"
  done < <(tracked_files)
  for p in "${PROFILES[@]}"; do
    if has_lg_block "$HOME/$p"; then lg_block "$HOME/$p" > "$dir/profile/$p"; fi
  done
}

# Save a snapshot; sets SNAP_ID. Automatic snapshots identical to the last
# one with the same reason are not saved twice.
save_snapshot() {
  local reason="$1" label="${2:-}" tmp last id base n=1 gnome=no
  mkdir -p "$SNAPS"
  tmp="$(mktemp -d "$SNAPS/.tmp.XXXXXX")"
  capture_state "$tmp"
  last="$(find_snapshot "$reason")"
  if [ "$reason" != manual ] && [ -n "$last" ] && diff -rq -x meta "$tmp" "$SNAPS/$last" >/dev/null 2>&1; then
    rm -rf "$tmp"
    SNAP_ID="$last"
    ok "current state is already saved as snapshot $last"
    return 0
  fi
  if have dconf; then gnome=yes; fi
  {
    printf 'created=%s\n' "$(date -Is)"
    printf 'reason=%s\n' "$reason"
    printf 'state=%s\n' "$(detect_state)"
    printf 'gnome=%s\n' "$gnome"
    printf 'label=%s\n' "$(printf '%s' "$label" | tr '\n' ' ')"
  } > "$tmp/meta"
  id="$(date +%Y%m%d-%H%M%S)"; base="$id"
  while [ -e "$SNAPS/$id" ]; do n=$((n + 1)); id="$base-$n"; done
  mv "$tmp" "$SNAPS/$id"
  SNAP_ID="$id"
  ok "snapshot $id saved ($reason, $(meta_get "$SNAPS/$id" state))"
}

# Snapshot ID or list number -> RESOLVED.
resolve_id() {
  local arg="$1" ids
  mapfile -t ids < <(snapshot_ids)
  if [[ "$arg" =~ ^[0-9]+$ ]] && [ "$arg" -ge 1 ] && [ "$arg" -le "${#ids[@]}" ]; then
    RESOLVED="${ids[$((arg - 1))]}"
  elif [[ "$arg" =~ $ID_RE ]] && [ -d "$SNAPS/$arg" ]; then
    RESOLVED="$arg"
  else
    die "No snapshot '$arg'. See ./setup.sh list"
  fi
}

# --- Restore engine ---------------------------------------------------------
# apply_state DIR makes the system match the snapshot in DIR. With DRY=1 it
# only prints what would change. CHANGES counts the changes either way.
DRY=0
CHANGES=0
act() {
  local msg="$1"; shift
  CHANGES=$((CHANGES + 1))
  if [ "$DRY" = 1 ]; then printf '    %s\n' "$msg"; else "$@"; fi
}

apply_state() {
  local src="$1" key cur want rel p f new
  CHANGES=0

  # GNOME keys
  if have dconf && [ "$(meta_get "$src" gnome)" != no ]; then
    for key in "${KEYS[@]}"; do
      cur="$(dconf read "${DCONF_PATH[$key]}")"
      want=""
      if [ -f "$src/dconf/$key" ]; then want="$(cat "$src/dconf/$key")"; fi
      if [ "$cur" = "$want" ]; then continue; fi
      if [ -n "$want" ]; then
        act "GNOME $key: ${cur:-default} -> $want" dconf write "${DCONF_PATH[$key]}" "$want"
      else
        act "GNOME $key: $cur -> default" dconf reset "${DCONF_PATH[$key]}"
      fi
    done
  fi

  # Files: delete what the snapshot lacks, put back what differs.
  while IFS= read -r rel; do
    if [ ! -f "$src/home/$rel" ]; then act "delete ~/$rel" rm -f "$HOME/$rel"; fi
  done < <(tracked_files)
  if [ -d "$src/home" ]; then
    while IFS= read -r rel; do
      if cmp -s "$src/home/$rel" "$HOME/$rel"; then continue; fi
      act "restore ~/$rel" put_file "$src/home/$rel" "$HOME/$rel"
    done < <(find "$src/home" -type f -printf '%P\n')
  fi

  # lucidglyph's block in shell profiles; the rest of each file is kept.
  for p in "${PROFILES[@]}"; do
    f="$HOME/$p"
    if ! has_lg_block "$f" && [ ! -f "$src/profile/$p" ]; then continue; fi
    if has_lg_block "$f" && [ -f "$src/profile/$p" ] && cmp -s <(lg_block "$f") "$src/profile/$p"; then continue; fi
    new="$WORK/profile.$p"
    : > "$new"
    if [ -f "$f" ]; then lg_strip "$f" > "$new"; fi
    if [ -f "$src/profile/$p" ]; then
      if [ -s "$new" ] && [ -n "$(tail -c1 "$new")" ]; then echo >> "$new"; fi
      cat "$src/profile/$p" >> "$new"
    fi
    if [ -f "$f" ] && cmp -s "$new" "$f"; then continue; fi
    if [ ! -s "$new" ]; then
      act "delete ~/$p (it held only the lucidglyph block)" rm -f "$f"
    elif [ -f "$f" ]; then
      act "update the lucidglyph block in ~/$p" cp "$new" "$f"
    else
      act "create ~/$p with the lucidglyph block" cp "$new" "$f"
    fi
  done

  if [ "$DRY" != 1 ]; then
    rmdir "$HOME/$LG_SHARE_REL" "$HOME/$CONFD_REL" "$HOME/.config/fontconfig" \
      "$HOME/.config/environment.d" 2>/dev/null || true
    if have fc-cache; then fc-cache -f >/dev/null 2>&1 || true; fi
    refresh_session_env
  fi
}

# Show the plan, confirm, snapshot, apply, then check the result.
restore_to() {
  local src="$1" desc="$2" reason="$3"
  DRY=1
  info "Changes needed to reach $desc:"
  apply_state "$src"
  if [ "$CHANGES" -eq 0 ]; then ok "Already at $desc. Nothing to do."; return 0; fi
  confirm "Apply these $CHANGES changes?"
  save_snapshot "$reason"
  DRY=0
  apply_state "$src"
  DRY=1
  apply_state "$src" >/dev/null
  if [ "$CHANGES" -ne 0 ]; then
    warn "These items did not reach $desc:"
    apply_state "$src"
    die "Restore incomplete. Undo with: ./setup.sh restore $SNAP_ID"
  fi
  ok "Now at $desc."
  warn "Log out and back in so running apps pick up the change."
}

# --- Commands ---------------------------------------------------------------
# Download and verify lucidglyph into $WORK/lucidglyph.
fetch_lucidglyph() {
  local tarball="$WORK/lucidglyph.tar.gz"
  info "Downloading lucidglyph ${LUCIDGLYPH_VERSION}"
  if ! curl -fsSL --proto '=https' -o "$tarball" "$LUCIDGLYPH_URL"; then
    die "Could not download lucidglyph. Nothing was changed."
  fi
  if ! printf '%s  %s\n' "$LUCIDGLYPH_SHA256" "$tarball" | sha256sum -c --quiet - >/dev/null 2>&1; then
    die "lucidglyph download does not match its checksum. Nothing was changed."
  fi
  mkdir -p "$WORK/lucidglyph"
  tar -xzf "$tarball" -C "$WORK/lucidglyph" --strip-components=1
}

install_lucidglyph() {
  local m args=()
  for m in "${LG_BLACKLIST[@]}"; do args+=(--blacklist "$m"); done
  info "Installing lucidglyph (per-user, without its embolden rule and FREETYPE_PROPERTIES)"
  # Answers yes to its reinstall prompt.
  if ! "$WORK/lucidglyph/lucidglyph.sh" --user "${args[@]}" install <<< $'y\ny\ny\ny'; then
    die "lucidglyph installer failed. Undo with: ./setup.sh restore $SNAP_ID"
  fi
}

do_install() {
  local bin key f families missing=0
  for bin in curl tar sha256sum; do have "$bin" || die "'$bin' is required"; done
  case "$(basename "${SHELL:-}")" in
    bash|zsh|sh) ;;
    *) die "lucidglyph's per-user mode needs bash, zsh or sh as your shell (SHELL=${SHELL:-unset})" ;;
  esac

  fetch_lucidglyph
  save_snapshot before-install

  info "Checking for the Apple SF fonts"
  families="$(fc-list : family)"
  for f in "${SF_FONTS[@]}"; do
    if grep -qiF "$f" <<< "$families"; then ok "found: $f"
    else warn "missing: $f (install Apple's SF fonts, e.g. into /usr/share/fonts/apple_fonts/)"; missing=1; fi
  done
  if [ "$missing" = 1 ]; then warn "Rendering still applies; text uses fallback fonts until SF is installed."; fi

  if have dconf; then
    info "Applying GNOME font settings"
    for key in "${KEYS[@]}"; do
      if [ -n "${DCONF_TARGET[$key]:-}" ]; then dconf write "${DCONF_PATH[$key]}" "${DCONF_TARGET[$key]}"; fi
    done
    ok "GNOME settings applied"
  else
    warn "dconf not found. Skipping GNOME settings."
  fi

  info "Writing ~/$ENV_REL"
  printf 'FREETYPE_PROPERTIES="%s"\n' "$FREETYPE_PROPERTIES_VALUE" > "$WORK/freetype.conf"
  put_file "$WORK/freetype.conf" "$HOME/$ENV_REL"

  info "Writing ~/$FONTS_REL"
  cat > "$WORK/fonts.conf" <<'FONTCONF'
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
  put_file "$WORK/fonts.conf" "$HOME/$FONTS_REL"

  install_lucidglyph
  # An older install may have left the embolden rule behind.
  rm -f "$HOME/$CONFD_REL/20-lucidglyph-embolden.conf"
  if have fc-cache; then fc-cache -f >/dev/null 2>&1 || true; fi
  refresh_session_env

  echo
  ok "Install complete. Undo with: ./setup.sh remove"
  warn "Log out and back in so FREETYPE_PROPERTIES reaches running apps."
}

do_remove() {
  local id
  id="$(pre_install_snapshot)"
  if [ -n "$id" ]; then
    restore_to "$SNAPS/$id" "snapshot $id (taken before install)" before-remove
  else
    info "No snapshot from before an install exists, so remove returns to stock defaults."
    mkdir -p "$WORK/defaults"
    restore_to "$WORK/defaults" "stock defaults" before-remove
  fi
}

do_reset() {
  mkdir -p "$WORK/defaults"
  restore_to "$WORK/defaults" "stock defaults" before-reset
}

do_list() {
  local id i=0 ids
  mapfile -t ids < <(snapshot_ids)
  if [ "${#ids[@]}" -eq 0 ]; then info "No snapshots in $SNAPS"; return 0; fi
  printf '  %-3s %-18s %-14s %-15s %s\n' '#' ID STATE REASON LABEL
  for id in "${ids[@]}"; do
    i=$((i + 1))
    printf '  %-3s %-18s %-14s %-15s %s\n' "$i" "$id" "$(meta_get "$SNAPS/$id" state)" \
      "$(meta_get "$SNAPS/$id" reason)" "$(meta_get "$SNAPS/$id" label)"
  done
}

do_restore() {
  local arg="${1:-}"
  if [ -z "$arg" ]; then
    do_list
    if [ -z "$(snapshot_ids)" ]; then die "Nothing to restore."; fi
    [ -t 0 ] || die "Give a snapshot ID or number."
    read -r -p "Restore which snapshot (number or ID)? " arg || die "Cancelled. Nothing was changed."
  fi
  resolve_id "$arg"
  restore_to "$SNAPS/$RESOLVED" "snapshot $RESOLVED" before-restore
}

do_delete() {
  local id
  [ -n "${1:-}" ] || die "Usage: ./setup.sh delete ID|N"
  resolve_id "$1"; id="$RESOLVED"
  confirm "Delete snapshot $id ($(meta_get "$SNAPS/$id" reason), $(meta_get "$SNAPS/$id" state))?"
  rm -rf "${SNAPS:?}/$id"
  ok "deleted snapshot $id"
}

do_status() {
  local key cur eff tgt line st id f val fc_hint gs_hint n want
  st="$(detect_state)"
  case "$st" in
    installed)     ok "Installed" ;;
    not-installed) info "Not installed" ;;
    partial)       warn "Partly installed (lucidglyph and ~/$ENV_REL should both exist)" ;;
  esac

  if have gsettings; then
    info "GNOME font settings"
    for key in "${KEYS[@]}"; do
      cur="$(dconf read "${DCONF_PATH[$key]}" 2>/dev/null || true)"
      eff="$(gsettings get "$(schema_of "$key")" "$key" 2>/dev/null || echo '?')"
      line="$(printf '%-20s %s' "$key" "$eff")"
      if [ -z "$cur" ]; then line="$line (default)"; fi
      tgt="${DCONF_TARGET[$key]:-}"
      if [ -z "$tgt" ]; then printf '     %s\n' "$line"
      elif [ "$eff" = "$tgt" ]; then ok "  $line"
      else warn "  $line, install sets $tgt"; fi
    done
  fi

  info "Files"
  f="$HOME/$ENV_REL"
  if [ ! -f "$f" ]; then printf '     ~/%s: missing\n' "$ENV_REL"
  elif grep -qF "$FREETYPE_PROPERTIES_VALUE" "$f"; then ok "  ~/$ENV_REL"
  else warn "  ~/$ENV_REL has other content"; fi
  if [ -f "$HOME/$FONTS_REL" ]; then ok "  ~/$FONTS_REL"; else printf '     ~/%s: missing\n' "$FONTS_REL"; fi

  info "lucidglyph"
  if [ -f "$HOME/$LG_SHARE_REL/version" ]; then ok "  version $(cat "$HOME/$LG_SHARE_REL/version") (per-user)"
  else printf '     not installed per-user\n'; fi
  if [ -f "$HOME/$CONFD_REL/20-lucidglyph-embolden.conf" ]; then warn "  embolden rule present (install leaves it out)"; fi
  for f in "${PROFILES[@]}"; do
    if has_lg_block "$HOME/$f"; then ok "  block in ~/$f"; fi
  done

  info "Stem darkening (FREETYPE_PROPERTIES)"
  want=""
  if [ -f "$HOME/$ENV_REL" ]; then want="$(sed -n 's/^FREETYPE_PROPERTIES="\(.*\)"$/\1/p' "$HOME/$ENV_REL")"; fi
  if [[ "${FREETYPE_PROPERTIES:-}" == *no-stem-darkening=0* ]]; then ok "  on in this shell"
  else printf '     off in this shell\n'; fi
  if [ -n "${FREETYPE_PROPERTIES:-}" ] && [ -n "$want" ] && [ "$FREETYPE_PROPERTIES" != "$want" ]; then
    warn "  this shell has a different value than ~/$ENV_REL: open a new terminal after logging in again"
  fi
  if have systemctl; then
    val="$(systemctl --user show-environment 2>/dev/null | sed -n 's/^FREETYPE_PROPERTIES=//p')" || val=""
    val="${val#\$\'}"; val="${val%\'}"   # systemd quotes values with spaces as $'...'
    if [[ "$val" == *no-stem-darkening=0* ]]; then ok "  on for desktop apps"
    else printf '     off for desktop apps\n'; fi
    if [[ "$val" == *no-stem-darkening=0* ]] && [ ! -f "$HOME/$ENV_REL" ]; then
      warn "  left over in the running session: run 'systemctl --user daemon-reload', then log out and in"
    elif [ -z "$val" ] && [ -f "$HOME/$ENV_REL" ]; then
      warn "  not loaded yet: run 'systemctl --user daemon-reload', then log out and in"
    elif [ -n "$val" ] && [ -n "$want" ] && [ "$val" != "$want" ]; then
      warn "  desktop apps get a different value than ~/$ENV_REL: run 'systemctl --user daemon-reload', then log out and in"
    fi
  fi

  if have fc-match; then
    info "fontconfig result for SF Pro Text"
    val="$(fc-match -f 'hinting=%{hinting} hintstyle=%{hintstyle} antialias=%{antialias} rgba=%{rgba} embolden=%{embolden}' 'SF Pro Text' 2>/dev/null)" || val="?"
    printf '     %s\n' "$val"
    val="$(fc-list : family 2>/dev/null)" || val=""
    for f in "${SF_FONTS[@]}"; do
      if ! grep -qiF "$f" <<< "$val"; then warn "  font missing: $f"; fi
    done
  fi

  # Stem darkening only runs when hinting is on, so GNOME (GTK apps) and
  # fontconfig (Firefox, Qt, Chromium) should agree.
  if have gsettings && have fc-match; then
    gs_hint="$(gsettings get org.gnome.desktop.interface font-hinting 2>/dev/null | tr -d "'")" || gs_hint=""
    fc_hint="$(fc-match -f '%{hintstyle}' 'SF Pro Text' 2>/dev/null)" || fc_hint=""
    case "$fc_hint" in
      0) fc_hint=none ;; 1) fc_hint=slight ;; 2) fc_hint=medium ;; 3) fc_hint=full ;; *) fc_hint="" ;;
    esac
    if [ -n "$fc_hint" ] && [ -n "$gs_hint" ] && [ "$gs_hint" != "$fc_hint" ]; then
      warn "GNOME hinting is '$gs_hint' but fontconfig uses '$fc_hint': GTK apps and Firefox will render differently."
    fi
  fi

  info "Snapshots"
  n="$(snapshot_ids | grep -c . || true)"
  printf '     %s saved (./setup.sh list)\n' "$n"
  id="$(pre_install_snapshot)"
  if [ -n "$id" ]; then printf '     remove would restore snapshot %s\n' "$id"
  else printf '     remove would return to stock defaults (no pre-install snapshot)\n'; fi
}

usage() {
  # Print the leading comment block (skip the shebang, stop at the first code line).
  awk 'NR>1 { if ($0 !~ /^#/) exit; sub(/^# ?/, ""); print }' "$0"
}

# --- Dispatch ---------------------------------------------------------------
if [ "$(id -u)" -eq 0 ]; then die "Run this as your normal user, not root."; fi

args=()
for a in "$@"; do
  case "$a" in
    -y|--yes) ASSUME_YES=1 ;;
    -h|--help) usage; exit 0 ;;
    -*) usage; die "unknown option: $a" ;;
    *) args+=("$a") ;;
  esac
done
set -- "${args[@]}"

WORK="$(mktemp -d)"
cmd="${1:-}"
if [ $# -gt 0 ]; then shift; fi
case "$cmd" in
  install)                 do_install ;;
  remove|uninstall|revert) do_remove ;;
  reset)                   do_reset ;;
  save|snapshot)           save_snapshot manual "$*" ;;
  list)                    do_list ;;
  restore)                 do_restore "${1:-}" ;;
  delete)                  do_delete "${1:-}" ;;
  status)                  do_status ;;
  help|"")                 usage ;;
  *) usage; die "unknown command: $cmd" ;;
esac
