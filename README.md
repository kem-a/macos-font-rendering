# macOS-like Font Rendering on GNOME (Wayland, HiDPI)

Make Linux/GNOME text render as close to macOS as reasonably possible.

## How macOS renders (the target)

1. **Grayscale antialiasing** — Apple dropped subpixel (RGB) AA in Mojave. On HiDPI it adds nothing, and under Wayland fractional scaling subpixel order is unreliable and causes color fringing.
2. **No/minimal hinting** — Quartz mostly ignores font hint tables and trusts the outline. At 236 dpi grid-fitting is irrelevant.
3. **Heavier "font smoothing"** — Apple applies gamma-corrected stem darkening so text looks slightly bolder. FreeType does not do this by default; we add it.
4. **The SF font, optional.** `install` keeps your fonts (Adwaita Sans on GNOME)
   unless you pass `--font`. Apple's SF fonts have to be extracted from Apple's
   packages, under a restrictive license: see [SF-FONTS.md](SF-FONTS.md).

## What gets changed

| Layer | Setting | Value | Reason |
| --- | --- | --- | --- |
| GNOME (GTK apps) | `font-antialiasing` | `grayscale` | macOS-style AA; no Wayland fringing |
| GNOME | `font-hinting` | `slight` | darkening only runs with hinting on; ≈ none at 236 dpi |
| GNOME | `font-name` / `document-font-name` | `FAMILY 11`, only with `--font` | UI font of your choice |
| GNOME | `titlebar-font` | `FAMILY Bold 11`, only with `--font` | matches GNOME's bold titlebar default |
| Session | `FREETYPE_PROPERTIES` in `~/.config/environment.d/freetype.conf` | stem-darkening params, including a CFF curve | Apple-like weight, session-wide; the CFF curve also darkens CFF fonts such as SF Pro Text at HiDPI |
| fontconfig | grayscale + slight in `~/.config/fontconfig/fonts.conf` | for Qt/Chromium/Electron/Firefox; installed fonts only with `--web-font=off` | apps that ignore gsettings |
| lucidglyph | gamma stem darkening | per-user install, checked against a pinned SHA-256 | the smoothing FreeType lacks |
| lucidglyph | embolden fallback | **removed** | doubled up on the darkening; too bold at small sizes (e.g. web text in Epiphany) |
| lucidglyph | `FREETYPE_PROPERTIES` in `~/.zprofile` | **left out** | one source for the value: environment.d |

## Usage

```bash
./setup COMMAND [OPTIONS]
```

- `install` saves a snapshot, then applies the settings above. Fonts stay as
  they are unless `--font` is given.
  - `--font=FAMILY` sets the UI and document fonts to `FAMILY 11` and the
    titlebar to `FAMILY Bold 11`. The family must be installed.
  - `--web-font=off` keeps Firefox from darkening web fonts; installed fonts keep
    their darkening (see Notes).
- `status` shows what is applied right now and what `remove` would do.
- `remove` undoes `install`: it restores the snapshot taken before it, or stock
  defaults if there is none.
- `reset` returns to stock defaults, ignoring snapshots.
- `save [LABEL]` saves a snapshot of the current state and changes nothing.
- `list` lists snapshots.
- `restore [ID|N]` restores a snapshot by ID or list number, and asks which one
  if none is given.
- `delete ID|N` deletes a snapshot.

`install`, `remove`, `reset` and `restore` save a snapshot first, so every change
can be undone with `restore`. Snapshots are kept in
`~/.local/state/macos-font-rendering/snapshots/`.

`remove`, `reset` and `restore` show the planned changes and ask before acting;
`delete` asks too. `-y` or `--yes` skips the question; it is needed when not run
from a terminal. `-h` or `--help` prints the help, as does running the script
without a command. `-V` or `--version` prints the version.

```bash
./setup install                                   # keep your fonts
./setup install --font='SF Pro' --web-font=off    # SF Pro, no darkening of web fonts
./setup status
./setup remove
```

Then **log out and back in** (or reboot). The FreeType environment variable only
loads into GUI apps at session start. The systemd user manager, which hands that
variable to GNOME, can keep running across a logout, so the script also runs
`systemctl --user daemon-reload` after each change.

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
  `--web-font=off` avoids it in Firefox by not darkening web fonts at all.
  Epiphany (WebKitGTK) darkens web fonts regardless of these settings.
- Apple SF fonts are not redistributed here; see [SF-FONTS.md](SF-FONTS.md).

## Debug

<details>
<summary>Verify, revert and tests</summary>

### Verify

```bash
./setup status   # checks everything below and flags mismatches
gsettings get org.gnome.desktop.interface font-antialiasing   # 'grayscale'
gsettings get org.gnome.desktop.interface font-hinting        # 'slight'
fc-match -v sans-serif | grep -E 'antialias|hinting|hintstyle|rgba|embolden'
# expect: antialias True, hinting True, hintstyle 1 (slight), rgba 5 (none), embolden False
printenv FREETYPE_PROPERTIES   # after re-login
```

### Revert

```bash
./setup remove
```

This restores the snapshot taken before install, or stock defaults if there is
none. `./setup reset` always goes to stock defaults. Log out and back in
afterwards.

Manual revert to stock defaults:

```bash
gsettings reset org.gnome.desktop.interface font-antialiasing
gsettings reset org.gnome.desktop.interface font-hinting
gsettings reset org.gnome.desktop.interface font-rgba-order
gsettings reset org.gnome.desktop.interface font-name
gsettings reset org.gnome.desktop.interface document-font-name
gsettings reset org.gnome.desktop.interface monospace-font-name
gsettings reset org.gnome.desktop.wm.preferences titlebar-font
~/.local/share/lucidglyph/uninstaller.sh
rm -f ~/.config/environment.d/freetype.conf
rm -f ~/.config/fontconfig/fonts.conf
```

### Tests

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

</details>

## Reference machine

| Desktop | GNOME 50, Wayland |
| --- | --- |
| Panel | 4K laptop, 3072 × 1920 px, 330 × 220 mm, **~236 dpi** |
| Scaling | 2048 × 1280 logical @ **1.5** fractional |
| UI font | Adwaita Sans (GNOME default); SF Pro optional via `--font` |
