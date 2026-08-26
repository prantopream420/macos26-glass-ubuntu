# macOS 26 Glass for Ubuntu GNOME

An automated, reversible macOS Tahoe (macOS 26)-inspired glass desktop setup for Ubuntu GNOME. It configures the current user’s GTK/libadwaita theme, GNOME Shell theme, icons, cursor, wallpaper, floating bottom dock, and blur effects.

This is a visual theme for Linux—not macOS, a virtual machine, or a replacement operating system.

## What it changes

- MacTahoe GTK and GNOME Shell theme, including the GTK4/libadwaita configuration
- MacTahoe icons, cursor, and day/night wallpapers
- Traffic-light-style window buttons on the left
- Dash to Dock at the bottom with compact macOS-like sizing
- Blur my Shell glass effects for the panel and dock
- Current GNOME Shell-compatible releases selected automatically from extensions.gnome.org
- Optional Flatpak GTK theme access and optional GDM login-screen theming

The script backs up settings and any same-named theme/extension files before changing them. It creates an undo script under `~/.local/share/macos26-glass-backups/`.

## Requirements

- Ubuntu GNOME (tested on Ubuntu 26.04 with GNOME Shell 50 and Wayland)
- A graphical GNOME session
- Internet access for the maintained theme repositories and GNOME extensions
- `sudo` only for installing missing packages, or for the optional login-screen theme

Ubuntu 24.04 and later may work, but extension availability and GNOME Shell compatibility are checked at install time. Other desktop environments are intentionally rejected.

## Install

Clone and run it as your regular desktop user:

```bash
git clone https://github.com/prantopream420/macos26-glass-ubuntu.git
cd macos26-glass-ubuntu
chmod +x macos26-glass-ubuntu-installer.sh
./macos26-glass-ubuntu-installer.sh
```

The installer asks before making changes, requests sudo only when needed, and requires a logout/login at the end so Wayland reloads GNOME Shell.

If the dependencies are already installed and you do not want an apt/sudo step:

```bash
./macos26-glass-ubuntu-installer.sh --yes --skip-system-packages
```

To also theme the GDM login screen (this is opt-in because distro updates can replace GDM assets):

```bash
./macos26-glass-ubuntu-installer.sh --with-login-screen
```

## Undo

Use the path printed by the installer. It will look like:

```bash
bash ~/.local/share/macos26-glass-backups/YYYYMMDD-HHMMSS/undo-macos26-glass.sh
```

Then log out and back in. The undo operation preserves the installed theme files under `undo-preserved/` rather than deleting them.

## Notes and limitations

GNOME and GTK cannot reproduce every macOS behavior. Some libadwaita, Snap, Electron, and sandboxed applications may retain parts of their native styling. The optional Flatpak access is read-only and only exposes GTK configuration directories. GDM theming is separate from the running session and may need to be reapplied after a GNOME/GDM package update.

The project downloads the maintained upstream components at install time:

- [MacTahoe GTK theme](https://github.com/vinceliuice/MacTahoe-gtk-theme)
- [MacTahoe icon/cursor theme](https://github.com/vinceliuice/MacTahoe-icon-theme)
- [Dash to Dock](https://github.com/micheleg/dash-to-dock)
- [Blur my Shell](https://github.com/aunetx/blur-my-shell)

Their licenses remain with their respective authors.
