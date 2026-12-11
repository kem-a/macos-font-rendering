# Getting Apple's SF fonts

`setup` does not need the SF fonts. Without `--font` it keeps your current
fonts, Adwaita Sans on GNOME. This guide is for using SF Pro with
`./setup install --font='SF Pro'`.

## License first

Apple offers the fonts as a free download, but its license limits their use.
From `License.rtf` inside each package:

> you may use the Apple Font solely for creating mock-ups of user interfaces to
> be used in software products running on Apple's iOS, iPadOS, macOS, tvOS or
> watchOS operating systems

It also says the fonts are for registered Apple Developers only, and that they
may not be installed or used for mock-ups of software running on any non-Apple
operating system. Using SF Pro as a Linux desktop font is not covered by these
terms. Read the license and decide for yourself; this repository does not
include the fonts.

Free fonts close to SF: **Adwaita Sans** (GNOME's default, based on Inter) and
**Inter**.

## What Apple ships

Download page: <https://developer.apple.com/fonts/>

| Package | Size | Families |
| --- | --- | --- |
| [SF-Pro.dmg](https://devimages-cdn.apple.com/design/resources/download/SF-Pro.dmg) | 220 MB | SF Pro (variable), SF Pro Text, SF Pro Display, SF Pro Rounded |
| [SF-Compact.dmg](https://devimages-cdn.apple.com/design/resources/download/SF-Compact.dmg) | 180 MB | SF Compact families (watchOS) |
| [SF-Mono.dmg](https://devimages-cdn.apple.com/design/resources/download/SF-Mono.dmg) | 1.6 MB | SF Mono |
| [NY.dmg](https://devimages-cdn.apple.com/design/resources/download/NY.dmg) | 5.5 MB | New York (serif) |

Each `.dmg` is a disk image holding a macOS installer package (`.pkg`). The
fonts sit in a compressed archive inside that package.

## Extract

You need `7z` (package `7zip` on Fedora, Debian, Ubuntu and Arch). The example
uses SF Pro; for another package change the file name.

```bash
mkdir -p ~/sf-fonts && cd ~/sf-fonts
curl -LO https://devimages-cdn.apple.com/design/resources/download/SF-Pro.dmg

7z x SF-Pro.dmg -odmg                 # disk image -> installer package
7z x dmg/*/*.pkg -opkg                # package    -> Payload
7z x pkg/*.pkg/Payload -opayload      # Payload    -> Payload~ (cpio archive)
7z x "payload/Payload~" -ofonts       # cpio       -> fonts/Library/Fonts/
```

## Install

Per user, no `sudo`:

```bash
mkdir -p ~/.local/share/fonts/SF-Pro
cp fonts/Library/Fonts/* ~/.local/share/fonts/SF-Pro/
fc-cache -f
```

Or for all users:

```bash
sudo mkdir -p /usr/share/fonts/apple_fonts
sudo cp fonts/Library/Fonts/* /usr/share/fonts/apple_fonts/
sudo fc-cache -f
```

Check that fontconfig sees them:

```bash
fc-list : family | grep -i '^SF Pro'
```

## Use with setup

```bash
./setup install --font='SF Pro'
```

This sets the UI and document fonts to `SF Pro 11` and the titlebar to
`SF Pro Bold 11`. The monospace font stays as it is; for SF Mono set it
yourself:

```bash
gsettings set org.gnome.desktop.interface monospace-font-name 'SF Mono 11'
```

`SF Pro` or `SF Pro Text`? `SF Pro` is one variable TrueType font. GTK picks its
optical size by itself (the Text design at 11 pt, the Display design at large
sizes), like macOS does. `SF Pro Text` is the static CFF cut for small sizes; it
gets more stem darkening (+23% ink at 11 pt and 1.5x scale, against +14% for
`SF Pro`).

## Remove

```bash
rm -rf ~/.local/share/fonts/SF-Pro    # or /usr/share/fonts/apple_fonts with sudo
fc-cache -f
```

If the font was set with `--font`, run `./setup remove` or pick another font
in GNOME first, or GNOME falls back to a substitute.
