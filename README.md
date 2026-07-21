# macOS-like Font Rendering on GNOME (Wayland, HiDPI)

Make Linux/GNOME text render as close to macOS as reasonably possible.

**Reference machine**

| | |
|---|---|
| Desktop | GNOME 50, Wayland |
| Panel | 4K laptop, 3072 × 1920 px, 330 × 220 mm, **~236 dpi** |
| Scaling | 1920 × 1200 logical @ **1.6** fractional |
| UI font | SF Pro Text / SF Pro Display / SF Mono |

## How macOS renders (the target)

1. **Grayscale antialiasing** — Apple dropped subpixel (RGB) AA in Mojave. On HiDPI it adds nothing, and under Wayland fractional scaling subpixel order is unreliable and causes color fringing.
2. **No/minimal hinting** — Quartz mostly ignores font hint tables and trusts the outline. At 236 dpi grid-fitting is irrelevant.
3. **Heavier "font smoothing"** — Apple applies gamma-corrected stem darkening so text looks slightly bolder. FreeType does not do this by default; we add it.
4. **The actual SF font** — SF Pro (UI) and SF Mono (code).

## What gets changed

| Layer | Setting | Value | Reason |
|---|---|---|---|
| GNOME (GTK apps) | `font-antialiasing` | `grayscale` | macOS-style AA; no Wayland fringing |
| GNOME | `font-hinting` | `slight` | Matches lucidglyph's tuned darkening; ≈ none at 236 dpi |
| GNOME | `font-name` / `document-font-name` | `SF Pro Text 11` | macOS UI font |
| GNOME | `titlebar-font` | `SF Pro Display Semibold 11` | macOS title weight |
| GNOME | `monospace-font-name` | `SF Mono 11` | macOS code font |
| Session | `FREETYPE_PROPERTIES` | stem-darkening params | Apple-like weight, session-wide |
| fontconfig | grayscale + slight | for Qt/Chromium/Electron | apps that ignore gsettings |
| lucidglyph | gamma stem darkening | per-user install | the smoothing FreeType lacks |
| lucidglyph | embolden fallback | **removed** | doubled up on the darkening; too bold at small sizes (e.g. web text in Epiphany) |

## Quick start

```bash
./setup.sh install   # snapshot current state, then apply
./setup.sh save      # snapshot current state only, apply nothing
./setup.sh remove    # restore the snapshot 1:1
./setup.sh status    # show the saved snapshot
```

`save` captures the same 1:1 snapshot `install` takes, without changing anything —
handy to record your current state before tweaking by hand. It keeps an existing
snapshot rather than overwriting it, exactly like `install`.

Then **log out and back in** (or reboot). The FreeType environment variable only
loads into GUI apps at session start.

### Backup & 1:1 revert

`install` takes a snapshot **before** touching anything, into
`~/.local/state/macos-font-rendering/`:

- the six GNOME keys (via `dconf`; a key that was unset is recorded as unset);
- your previous `environment.d/freetype.conf` and `fontconfig/fonts.conf`
  (contents *and* whether they existed at all);
- lucidglyph's `20-lucidglyph-embolden.conf`, if it was already there (we delete it
  on install, so it is restored on revert when lucidglyph predated us);
- whether lucidglyph was already installed.

Re-running `install` keeps the **original** snapshot (it is not overwritten).
`remove` puts every one of those back exactly:

- GNOME keys → written back, or reset to default if they were unset before;
- config files → restored, or deleted if they did not exist before;
- lucidglyph → uninstalled **only if we installed it** (left alone if it predated us);
- finally the snapshot directory is deleted.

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
FREETYPE_PROPERTIES="autofitter:no-stem-darkening=0 autofitter:darkening-parameters=500,500,1000,500,2500,500,4000,0 cff:no-stem-darkening=0 type1:no-stem-darkening=0 t1cid:no-stem-darkening=0"
```

### 4. Fontconfig (Qt / Chromium / Electron)

These apps ignore gsettings, so the same choices go in
`~/.config/fontconfig/fonts.conf` (backed up first as `fonts.conf.bak`):

- `antialias` = true
- `hinting` = true, `hintstyle` = `hintslight`
- `rgba` = `none` (grayscale — **not** `rgb`, which forces subpixel)

The user's main `fonts.conf` is included last by fontconfig, so it wins over any
`conf.d` rule — that is why the values live here.

### 5. lucidglyph (the macOS "smoothing")

Adds gamma-corrected stem darkening — the part a plain env var cannot do.
Installed per-user (no sudo):

```bash
curl -fsSL https://github.com/maximilionus/lucidglyph/archive/refs/tags/v0.15.0.tar.gz | tar xz
cd lucidglyph-0.15.0
./lucidglyph.sh --user install
```

It writes rules into `~/.config/fontconfig/conf.d/` and appends the same
`FREETYPE_PROPERTIES` to `~/.zprofile`. We also keep it in `environment.d` (step 3)
because `~/.zprofile` alone does not reliably reach Wayland GUI apps.

### 6. Remove lucidglyph's embolden fallback

lucidglyph also drops `20-lucidglyph-embolden.conf`, which force-embolds **every**
glyph under 14px as a stem-darkening stand-in for small sizes. Layered on top of
the gamma darkening (step 3) it doubles up — text goes too bold, most visibly in
WebKitGTK apps like **Epiphany**, where web body text sits below that threshold.
macOS uses gamma darkening only, no emboldening, so we delete it:

```bash
rm -f ~/.config/fontconfig/conf.d/20-lucidglyph-embolden.conf
fc-cache -f
```

A per-user reinstall of lucidglyph regenerates the file, so re-delete it after any
lucidglyph upgrade (or re-run `./setup.sh install`).

## Verify

```bash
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

This restores the snapshot from install time (see **Backup & 1:1 revert** above),
then log out and back in.

<details>
<summary>Manual revert (if you never ran <code>install</code>)</summary>

```bash
gsettings reset org.gnome.desktop.interface font-antialiasing
gsettings reset org.gnome.desktop.interface font-hinting
gsettings reset org.gnome.desktop.interface font-name
gsettings reset org.gnome.desktop.interface document-font-name
gsettings reset org.gnome.desktop.interface monospace-font-name
gsettings reset org.gnome.desktop.wm.preferences titlebar-font
./lucidglyph.sh --user remove         # from the extracted lucidglyph folder
rm -f ~/.config/environment.d/freetype.conf
rm -f ~/.config/fontconfig/fonts.conf
```
</details>

## Notes

- **`slight` vs `none` hinting.** Pure macOS uses none; lucidglyph's darkening is
  tuned for `slight`, so we follow it. At 236 dpi the difference is invisible. To
  force none, set `font-hinting 'none'` and change `hintslight` → `hintnone` in
  `fonts.conf`.
- Apple SF fonts are not redistributed here — install them yourself.
