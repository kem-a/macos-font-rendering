# macOS-like Font Rendering on GNOME (Wayland, HiDPI)

Make Linux/GNOME text render as close to macOS as reasonably possible.

**Reference machine**

| | |
| --- | --- |
| Desktop | GNOME 50, Wayland |
| Panel | 4K laptop, 3072 × 1920 px, 330 × 220 mm, **~236 dpi** |
| Scaling | 2048 × 1280 logical @ **1.5** fractional |
| UI font | SF Pro Text / SF Pro Display / SF Mono |

## How macOS renders (the target)

1. **Grayscale antialiasing** — Apple dropped subpixel (RGB) AA in Mojave. On HiDPI it adds nothing, and under Wayland fractional scaling subpixel order is unreliable and causes color fringing.
2. **No/minimal hinting** — Quartz mostly ignores font hint tables and trusts the outline. At 236 dpi grid-fitting is irrelevant.
3. **Heavier "font smoothing"** — Apple applies gamma-corrected stem darkening so text looks slightly bolder. FreeType does not do this by default; we add it.
4. **The actual SF font** — SF Pro (UI) and SF Mono (code).

## What gets changed

| Layer | Setting | Value | Reason |
| --- | --- | --- | --- |
| GNOME (GTK apps) | `font-antialiasing` | `grayscale` | macOS-style AA; no Wayland fringing |
| GNOME | `font-hinting` | `slight` | Matches lucidglyph's tuned darkening; ≈ none at 236 dpi |
| GNOME | `font-name` / `document-font-name` | `SF Pro Text 11` | macOS UI font |
| GNOME | `titlebar-font` | `SF Pro Display Semibold 11` | macOS title weight |
| GNOME | `monospace-font-name` | `SF Mono 11` | macOS code font |
| Session | `FREETYPE_PROPERTIES` | stem-darkening params | Apple-like weight, session-wide |
| fontconfig | grayscale + slight | for Qt/Chromium/Electron | apps that ignore gsettings |
| lucidglyph | gamma stem darkening | per-user install | the smoothing FreeType lacks |
| lucidglyph | embolden fallback | **removed** | doubled up on the darkening; too bold at small sizes (e.g. web text in Epiphany) |
| lucidglyph | `FREETYPE_PROPERTIES` in `~/.zprofile` | **left out** | one source for the value: environment.d (step 3) |

## Quick start

```bash
./setup.sh install          # snapshot, then apply
./setup.sh status           # what is applied right now
./setup.sh remove           # undo install (see below)
./setup.sh reset            # back to stock defaults, ignoring snapshots
./setup.sh save [LABEL]     # snapshot the current state, apply nothing
./setup.sh list             # list snapshots
./setup.sh restore [ID|N]   # restore a snapshot; asks which one if not given
./setup.sh delete ID|N      # delete a snapshot
```

`remove`, `reset` and `restore` show the planned changes and ask before acting;
`delete` asks too. Add `-y` to skip the question (needed when not run from a
terminal).
Running the script without a command only prints this help.

Then **log out and back in** (or reboot). The FreeType environment variable only
loads into GUI apps at session start. The systemd user manager, which hands that
variable to GNOME, can keep running across a logout, so the script also runs
`systemctl --user daemon-reload` after each change.

### Snapshots and revert

Snapshots live in `~/.local/state/macos-font-rendering/snapshots/`, one folder
each. A snapshot holds:

- seven GNOME keys: the six that `install` sets, plus `font-rgba-order`. A key at
  its default is recorded as unset;
- `~/.config/environment.d/freetype.conf` and `~/.config/fontconfig/fonts.conf`,
  if they exist;
- lucidglyph's per-user install: its `conf.d` rules, its files in
  `~/.local/share/lucidglyph/` and its block in `~/.zprofile`, `~/.bash_profile`
  or `~/.profile`. Only that block is managed; the rest of the profile file is
  left as it is.

`install`, `remove`, `reset` and `restore` save a snapshot automatically before
changing anything, so each step can be undone with `restore`. An automatic
snapshot identical to the previous one is not saved twice. Each snapshot records
whether the setup was installed at that moment.

Restoring makes those items match the snapshot exactly: keys are written or reset,
files are put back or deleted, and lucidglyph's block is put back or removed. No
download is needed.

`remove` restores the newest snapshot that `install` took while the setup was not
yet installed (or, failing that, while it was only partly installed). If there is
none, for example because the setup was installed by an
older version of this script, `remove` returns to stock defaults instead: GNOME
keys reset, both config files and lucidglyph's files deleted, and lucidglyph's
profile block removed (the profile file too, if nothing else is in it).
`./setup.sh status` tells you which of the two `remove` would do.

## Step-by-step (what `setup.sh` does)

### 1. Install the Apple SF fonts

Place `SF Pro`, `SF Pro Text`, `SF Pro Display` and `SF Mono` on the system,
e.g. into `/usr/share/fonts/apple_fonts/`, then:

```bash
fc-cache -f
```

The script only *checks* for these (it will not download Apple's fonts) and warns
if any are missing.

### 2. GNOME interface fonts + rendering

Read by GTK / GNOME apps:

```bash
gsettings set org.gnome.desktop.interface font-antialiasing 'grayscale'
gsettings set org.gnome.desktop.interface font-hinting      'slight'
gsettings set org.gnome.desktop.interface font-name          'SF Pro Text 11'
gsettings set org.gnome.desktop.interface document-font-name  'SF Pro Text 11'
gsettings set org.gnome.desktop.interface monospace-font-name 'SF Mono 11'
gsettings set org.gnome.desktop.wm.preferences titlebar-font  'SF Pro Display Semibold 11'
```

### 3. FreeType stem-darkening for the whole session

`~/.config/environment.d/freetype.conf` is read by the systemd user session, so it
reaches **GUI** apps (a shell profile would only cover terminals):

```ini
FREETYPE_PROPERTIES="autofitter:no-stem-darkening=0 autofitter:darkening-parameters=500,400,1000,400,2500,400,4000,0 cff:no-stem-darkening=0 cff:darkening-parameters=500,400,1000,400,2500,400,4000,0 type1:no-stem-darkening=0 t1cid:no-stem-darkening=0"
```

The `autofitter` values are lucidglyph's and cover TrueType fonts. The SF fonts
are CFF (`.otf`), which FreeType darkens with its own curve; its default fades to
zero for stems wider than about 2.3 px, which is about where SF Pro's stems are at
236 dpi. `cff:darkening-parameters` gives CFF fonts the same curve as the
autofitter. Measured on SF Pro Text at 11 pt and 1.5x scale (22 px): +7% ink
with the default curve, +22% with this one.

### 4. Fontconfig (Qt / Chromium / Electron)

These apps ignore gsettings, so the same choices go in
`~/.config/fontconfig/fonts.conf` (the old file is kept in the snapshot):

- `antialias` = true
- `hinting` = true, `hintstyle` = `hintslight`
- `rgba` = `none` (grayscale — **not** `rgb`, which forces subpixel)

The user's main `fonts.conf` is included last by fontconfig, so it wins over any
`conf.d` rule — that is why the values live here.

### 5. lucidglyph (the macOS "smoothing")

Adds gamma-corrected stem darkening — the part a plain env var cannot do.
Installed per-user (no sudo). The script checks the download against a pinned
SHA-256 before it changes anything:

```bash
curl -fsSL https://github.com/maximilionus/lucidglyph/archive/refs/tags/v0.16.1.tar.gz | tar xz
cd lucidglyph-0.16.1
./lucidglyph.sh --user --blacklist 'fontconfig/20-lucidglyph-embolden.conf' \
  --blacklist 'environment/lucidglyph-freetype-properties.conf' install
```

It writes rules into `~/.config/fontconfig/conf.d/` and a block in `~/.zprofile`
with `QT_NO_SYNTHESIZED_BOLD=1`. Its own `FREETYPE_PROPERTIES` is left out: GNOME
imports `~/.zprofile` at login, so a second copy there (without the CFF curve)
could override the value from step 3.

### 6. Remove lucidglyph's embolden fallback

lucidglyph also drops `20-lucidglyph-embolden.conf`, which force-embolds **every**
glyph under 14px as a stem-darkening stand-in for small sizes. Layered on top of
the gamma darkening (step 3) it doubles up — text goes too bold, most visibly in
WebKitGTK apps like **Epiphany**, where web body text sits below that threshold.
macOS uses gamma darkening only, no emboldening, so `install` leaves it out with
lucidglyph's `--blacklist` option (step 5). lucidglyph keeps the blacklist across
its own updates. If an older install left the file behind, `install` deletes it.

## Verify

```bash
./setup.sh status   # checks everything below and flags mismatches
gsettings get org.gnome.desktop.interface font-antialiasing   # 'grayscale'
gsettings get org.gnome.desktop.interface font-hinting        # 'slight'
fc-match -v "SF Pro Text" | grep -E 'antialias|hinting|hintstyle|rgba|embolden'
# expect: antialias True, hinting True, hintstyle 1 (slight), rgba 5 (none), embolden False
printenv FREETYPE_PROPERTIES   # after re-login
```

## Revert

```bash
./setup.sh remove
```

This restores the snapshot taken before install, or stock defaults if there is
none (see **Snapshots and revert** above). `./setup.sh reset` always goes to stock
defaults. Log out and back in afterwards.

<details>
<summary>Manual revert to stock defaults</summary>

```bash
gsettings reset org.gnome.desktop.interface font-antialiasing
gsettings reset org.gnome.desktop.interface font-hinting
gsettings reset org.gnome.desktop.interface font-rgba-order
gsettings reset org.gnome.desktop.interface font-name
gsettings reset org.gnome.desktop.interface document-font-name
gsettings reset org.gnome.desktop.interface monospace-font-name
gsettings reset org.gnome.desktop.wm.preferences titlebar-font
./lucidglyph.sh --user remove         # from the extracted lucidglyph folder
rm -f ~/.config/environment.d/freetype.conf
rm -f ~/.config/fontconfig/fonts.conf
```
</details>

## Tests

```bash
tests/run.sh                 # all tests
tests/run.sh snapshots       # one test
```

Each test runs in a throwaway sandbox: a fake `HOME`, its own runtime directory
and a private D-Bus session with its own dconf, so your real settings are never
touched. A test refuses to start if it can see your real settings. Needs
`dbus-run-session`, `dconf`, `gsettings`, `python3`, `git` and network access (the
install tests download lucidglyph). The systemd user session is not available in
the sandbox, so the `daemon-reload` step is not covered.

## Notes

- **`slight` vs `none` hinting.** Pure macOS uses none; lucidglyph's darkening is
  tuned for `slight`, so we follow it. FreeType only darkens stems when its
  autohinter runs, so `none` switches the darkening off completely. To force none
  anyway, set `font-hinting 'none'` and change `hintslight` → `hintnone` in
  `fonts.conf`. Change both: with GNOME on `none` and fontconfig on `hintslight`,
  Epiphany renders light while Firefox, which follows fontconfig, renders darkened.
- **Subset web fonts darken unevenly.** Google Fonts and Fontsource split a font
  into per-script files (`latin`, `latin-ext`, ...) chosen by `unicode-range`. The
  autohinter darkens the `latin` file but not `latin-ext`, most likely because it
  lacks the basic letters the autohinter measures. Accented letters (ā, ē, ő) then
  look lighter than the text around them. The site's CSS is not at fault.
- Apple SF fonts are not redistributed here — install them yourself.
