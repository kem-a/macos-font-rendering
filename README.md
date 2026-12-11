# macOS-like Font Rendering on GNOME (Wayland, HiDPI)

Make text on GNOME look as close to macOS as possible.

## How macOS renders

1. **Grayscale antialiasing**. Apple dropped subpixel (RGB) antialiasing in Mojave.
   It adds nothing on a HiDPI screen, and with Wayland fractional scaling the
   subpixel order is unreliable and causes color fringes.
2. Little or **no hinting**. Quartz mostly ignores font hints and trusts the
   outline. At 236 dpi grid fitting does not matter.
3. Heavier **font smoothing**. Apple darkens stems with gamma correction, so text
   looks a bit bolder. FreeType does not do this by default. The script adds it
   with [lucidglyph](https://github.com/maximilionus/lucidglyph) and a
   `FREETYPE_PROPERTIES` setting.
4. The SF font is optional. `install` keeps your fonts (Adwaita Sans on GNOME)
   unless you pass `--font`. Apple's SF fonts must be extracted from Apple's
   packages and have a restrictive license. See [SF-FONTS.md](SF-FONTS.md).

## CLI

```bash
./setup COMMAND [OPTIONS]
```

- `install` saves a snapshot and applies the settings. Your fonts stay as they
  are unless you pass `--font`.
  - `--font=FAMILY` sets the UI and document fonts to `FAMILY 11` and the
    titlebar to `FAMILY Bold 11`. The font must be installed.
  - `--web-font=off` stops Firefox from darkening web fonts. Installed fonts
    are still darkened (see Notes).
- `status` shows what is applied now and what `remove` would do.
- `remove` undoes `install`. It restores the snapshot taken before it, or stock
  defaults if there is none.
- `reset` goes back to stock defaults and ignores snapshots.
- `save [LABEL]` saves a snapshot of the current state and changes nothing.
- `list` lists snapshots.
- `restore [ID|N]` restores a snapshot by ID or list number. Without one it
  asks which.
- `delete ID|N` deletes a snapshot.

`install`, `remove`, `reset` and `restore` save a snapshot first, so you can
always go back with `restore`. Snapshots are kept in
`~/.local/state/macos-font-rendering/snapshots/`.

`remove`, `reset` and `restore` show what they will change and ask first.
`delete` asks too. `-y` or `--yes` skips the question. You need it when the
script does not run in a terminal. `-h` or `--help` prints the help, and so does
running the script with no command. `-V` or `--version` prints the version.

```bash
./setup install                                   # keep your fonts
./setup install --font='SF Pro' --web-font=off    # SF Pro, no darkening of web fonts
./setup status
./setup remove
```

Then log out and back in, or reboot. GUI apps only pick up the FreeType variable
at session start. The systemd user manager, which passes that variable to GNOME,
can keep running after a logout. So the script also runs
`systemctl --user daemon-reload` after each change.

## Notes

- macOS uses no hinting at all. This setup uses `slight`, because lucidglyph's
  darkening is tuned for it and FreeType only darkens stems when its autohinter
  runs. With `none` there is no darkening at all. If you still want `none`, set
  `font-hinting` to `'none'` and change `hintslight` to `hintnone` in
  `fonts.conf`. Change both. If GNOME uses `none` and fontconfig uses
  `hintslight`, Epiphany renders light text while Firefox, which follows
  fontconfig, renders it darkened.
- Split web fonts darken unevenly. Google Fonts and Fontsource split a font into
  one file per script (`latin`, `latin-ext`, ...) and the browser picks them by
  `unicode-range`. The autohinter darkens the `latin` file but not `latin-ext`,
  most likely because `latin-ext` lacks the basic letters it measures. Accented
  letters such as ā, ē and ő then look lighter than the text around them. The
  site's CSS is not the cause. `--web-font=off` avoids it in Firefox by not
  darkening web fonts at all. Epiphany (WebKitGTK) darkens web fonts whatever
  these settings say.
- Apple SF fonts are not included here. See [SF-FONTS.md](SF-FONTS.md).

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

Log out and back in afterwards.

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

Each test runs in a throwaway sandbox with a fake `HOME`, its own runtime
directory and a private D-Bus session with its own dconf. Your real settings are
never touched, and a test will not start if it can see them. The tests need
`dbus-run-session`, `dconf`, `gsettings`, `python3`, `git` and network access,
because the install tests download lucidglyph. The sandbox has no systemd user
session, so the `daemon-reload` step is not tested.

</details>

## Reference machine

- Desktop: GNOME 50, Wayland
- Panel: 4K laptop, 3072x1920 px, 330x220 mm, about 236 dpi
- Scaling: 2048x1280 logical, 1.5 fractional scale
- UI font: Adwaita Sans (GNOME default), SF Pro optional with `--font`
