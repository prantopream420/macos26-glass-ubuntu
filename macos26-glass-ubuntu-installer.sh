#!/usr/bin/env bash
# macOS 26 / Tahoe-inspired glass desktop for Ubuntu GNOME.
#
# This script changes only the current user's desktop by default.  It saves a
# time-stamped snapshot and creates an undo script before changing anything.
# Run it from a graphical GNOME session, never with sudo:
#   bash macos26-glass-ubuntu-installer.sh
#
# Optional: add --with-login-screen to theme GDM too.  GDM theming is more
# fragile across GNOME updates, so it is deliberately opt-in.

set -Eeuo pipefail

readonly THEME_NAME="MacOS26Glass"
readonly DOCK_UUID="dash-to-dock@micxgx.gmail.com"
readonly BLUR_UUID="blur-my-shell@aunetx"
readonly USER_THEME_UUID="user-theme@gnome-shell-extensions.gcampax.github.com"
readonly BACKUP_ROOT="${HOME}/.local/share/macos26-glass-backups"
readonly THEMES_DIR="${HOME}/.themes"
readonly ICONS_DIR="${HOME}/.local/share/icons"
readonly EXTENSIONS_DIR="${HOME}/.local/share/gnome-shell/extensions"
readonly WALLPAPER_DIR="${HOME}/.local/share/backgrounds/${THEME_NAME}"

WITH_LOGIN_SCREEN=false
ASSUME_YES=false
SKIP_SYSTEM_PACKAGES=false

usage() {
  cat <<'EOF'
Usage: macos26-glass-ubuntu-installer.sh [options]

Options:
  --with-login-screen  Also theme the GDM login screen (requires sudo; opt-in).
  --skip-system-packages  Do not use sudo/apt; require dependencies to exist.
  --yes                Do not ask for the initial confirmation.
  --help               Show this help.

The default applies the Tahoe/glass style to the current GNOME user only and
creates a reversible backup.  It does not change your data or install macOS.
EOF
}

while (($#)); do
  case "$1" in
    --with-login-screen) WITH_LOGIN_SCREEN=true ;;
    --skip-system-packages) SKIP_SYSTEM_PACKAGES=true ;;
    --yes) ASSUME_YES=true ;;
    --help|-h) usage; exit 0 ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

if ((EUID == 0)); then
  printf 'Run this script as your regular desktop user, not as root.\n' >&2
  exit 1
fi

if ! command -v gnome-shell >/dev/null || ! gnome-shell --version | grep -q 'GNOME Shell'; then
  printf 'This installer supports Ubuntu GNOME only.  GNOME Shell was not detected.\n' >&2
  exit 1
fi

if [[ "${XDG_CURRENT_DESKTOP:-}" != *GNOME* && "${DESKTOP_SESSION:-}" != *ubuntu* ]]; then
  printf 'Start this from an Ubuntu GNOME desktop session.\n' >&2
  exit 1
fi

shell_major="$(gnome-shell --version | awk '{print $3}' | cut -d. -f1)"
if [[ ! "$shell_major" =~ ^[0-9]+$ ]]; then
  printf 'Could not determine the GNOME Shell version.\n' >&2
  exit 1
fi

if [[ "$ASSUME_YES" != true ]]; then
  cat <<EOF
This will install and enable the MacTahoe GTK/icon/cursor theme, a floating
bottom dock, and blur effects for this GNOME user.  It also installs a few
Ubuntu packages and downloads the current GNOME ${shell_major}-compatible
extensions.  Your existing appearance is saved first and an undo script is
created.

EOF
  read -r -p 'Continue? [y/N] ' answer
  [[ "$answer" =~ ^[Yy]$ ]] || { printf 'No changes made.\n'; exit 0; }
fi

required_packages=(
  curl dconf-cli gnome-shell-extension-manager gnome-shell-extension-user-theme
  gnome-tweaks libglib2.0-dev-bin libxml2-utils sassc unzip
)
if [[ "$SKIP_SYSTEM_PACKAGES" == true ]]; then
  missing_packages=()
  for package in "${required_packages[@]}"; do
    if [[ "$(dpkg-query -W -f='${db:Status-Status}' "$package" 2>/dev/null || true)" != installed ]]; then
      missing_packages+=("$package")
    fi
  done
  if ((${#missing_packages[@]})); then
    printf 'Missing required packages: %s\n' "${missing_packages[*]}" >&2
    printf 'Run without --skip-system-packages so Ubuntu can install them.\n' >&2
    exit 1
  fi
  printf 'Required packages are already installed; skipping sudo and apt.\n'
else
  printf 'Requesting permission to install the required Ubuntu packages...\n'
  sudo -v
  printf 'Installing required packages...\n'
  sudo apt-get update
  sudo apt-get install --yes "${required_packages[@]}"
fi

timestamp="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="${BACKUP_ROOT}/${timestamp}"
UNDO_SCRIPT="${BACKUP_DIR}/undo-macos26-glass.sh"
mkdir -p "$BACKUP_DIR" "$THEMES_DIR" "$ICONS_DIR" "$EXTENSIONS_DIR" "$(dirname "$WALLPAPER_DIR")"

work_parent="${XDG_RUNTIME_DIR:-/tmp}"
WORK_DIR="$(mktemp -d "${work_parent}/macos26-glass.XXXXXX")"
trap 'rm -rf -- "$WORK_DIR"' EXIT

note() { printf '\n==> %s\n' "$*"; }
warn() { printf '\nWarning: %s\n' "$*" >&2; }

# Move rather than delete any same-named prior assets.  This makes the
# installer safe to run again and keeps every displaced file in the snapshot.
stash_prefixed_paths() {
  local source_dir="$1" backup_name="$2" prefix="$3"
  local destination="${BACKUP_DIR}/${backup_name}"
  [[ -d "$source_dir" ]] || return 0
  mkdir -p "$destination"
  while IFS= read -r -d '' path; do
    mv -- "$path" "$destination/"
  done < <(find "$source_dir" -mindepth 1 -maxdepth 1 -name "${prefix}*" -print0)
}

stash_exact_path() {
  local source="$1" backup_name="$2"
  [[ -e "$source" || -L "$source" ]] || return 0
  mkdir -p "${BACKUP_DIR}/${backup_name}"
  mv -- "$source" "${BACKUP_DIR}/${backup_name}/$(basename "$source")"
}

write_undo_header() {
  cat >"$UNDO_SCRIPT" <<EOF
#!/usr/bin/env bash
# Restores the snapshot made by macos26-glass-ubuntu-installer.sh.
# It preserves the currently installed MacOS26Glass files under this backup
# directory instead of deleting them.
set -Eeuo pipefail

readonly BACKUP_DIR='${BACKUP_DIR}'
readonly THEME_NAME='${THEME_NAME}'
readonly THEMES_DIR='${THEMES_DIR}'
readonly ICONS_DIR='${ICONS_DIR}'
readonly EXTENSIONS_DIR='${EXTENSIONS_DIR}'
readonly WALLPAPER_PARENT='$(dirname "$WALLPAPER_DIR")'

preserve_current_prefixed() {
  local source_dir="\$1" prefix="\$2" label="\$3"
  local destination="\${BACKUP_DIR}/undo-preserved/\${label}"
  [[ -d "\$source_dir" ]] || return 0
  mkdir -p "\$destination"
  while IFS= read -r -d '' path; do
    mv -- "\$path" "\$destination/"
  done < <(find "\$source_dir" -mindepth 1 -maxdepth 1 -name "\${prefix}*" -print0)
}

restore_children() {
  local saved_dir="\$1" destination="\$2"
  [[ -d "\$saved_dir" ]] || return 0
  mkdir -p "\$destination"
  while IFS= read -r -d '' path; do
    mv -- "\$path" "\$destination/"
  done < <(find "\$saved_dir" -mindepth 1 -maxdepth 1 -print0)
}

preserve_current_prefixed "\$THEMES_DIR" "\$THEME_NAME" themes
preserve_current_prefixed "\$ICONS_DIR" "\$THEME_NAME" icons
preserve_current_prefixed "\$WALLPAPER_PARENT" "\$THEME_NAME" wallpapers
restore_children "\${BACKUP_DIR}/preexisting-themes" "\$THEMES_DIR"
restore_children "\${BACKUP_DIR}/preexisting-icons" "\$ICONS_DIR"
restore_children "\${BACKUP_DIR}/preexisting-wallpapers" "\$WALLPAPER_PARENT"

for uuid in '${DOCK_UUID}' '${BLUR_UUID}'; do
  current="\${EXTENSIONS_DIR}/\${uuid}"
  saved="\${BACKUP_DIR}/preexisting-extensions/\${uuid}"
  if [[ -e "\$current" ]]; then
    mkdir -p "\${BACKUP_DIR}/undo-preserved/extensions"
    mv -- "\$current" "\${BACKUP_DIR}/undo-preserved/extensions/\${uuid}"
  fi
  if [[ -e "\$saved" ]]; then
    mkdir -p "\$EXTENSIONS_DIR"
    mv -- "\$saved" "\$current"
  fi
done

if [[ -e "\${HOME}/.config/gtk-4.0" ]]; then
  mkdir -p "\${BACKUP_DIR}/undo-preserved"
  mv -- "\${HOME}/.config/gtk-4.0" "\${BACKUP_DIR}/undo-preserved/gtk-4.0"
fi
if [[ -e "\${BACKUP_DIR}/preexisting-gtk-4.0/gtk-4.0" ]]; then
  mkdir -p "\${HOME}/.config"
  mv -- "\${BACKUP_DIR}/preexisting-gtk-4.0/gtk-4.0" "\${HOME}/.config/gtk-4.0"
fi

EOF
}

record_gsetting() {
  local schema="$1" key="$2" value
  value="$(gsettings get "$schema" "$key")"
  printf 'gsettings set %q %q %s\n' "$schema" "$key" "$value" >>"$UNDO_SCRIPT"
}

record_dconf_path() {
  local path="$1" name="$2"
  mkdir -p "${BACKUP_DIR}/dconf"
  dconf dump "$path" >"${BACKUP_DIR}/dconf/${name}.dconf" || true
  cat >>"$UNDO_SCRIPT" <<EOF
dconf reset -f '${path}' || true
if [[ -s "\${BACKUP_DIR}/dconf/${name}.dconf" ]]; then
  dconf load '${path}' < "\${BACKUP_DIR}/dconf/${name}.dconf"
fi
EOF
}

note 'Saving your current appearance and extension settings'
write_undo_header
record_gsetting org.gnome.desktop.interface gtk-theme
record_gsetting org.gnome.desktop.interface icon-theme
record_gsetting org.gnome.desktop.interface cursor-theme
record_gsetting org.gnome.desktop.interface cursor-size
record_gsetting org.gnome.desktop.interface color-scheme
record_gsetting org.gnome.desktop.wm.preferences button-layout
record_gsetting org.gnome.desktop.background picture-uri
record_gsetting org.gnome.desktop.background picture-uri-dark
record_gsetting org.gnome.desktop.background picture-options
record_gsetting org.gnome.shell enabled-extensions
record_gsetting org.gnome.shell.extensions.user-theme name
record_dconf_path /org/gnome/shell/extensions/dash-to-dock/ dash-to-dock
record_dconf_path /org/gnome/shell/extensions/blur-my-shell/ blur-my-shell

if command -v flatpak >/dev/null; then
  mkdir -p "${BACKUP_DIR}/flatpak"
  flatpak override --user --show >"${BACKUP_DIR}/flatpak/overrides-before.txt" || true
  for config_dir in gtk-3.0 gtk-4.0; do
    if ! grep -Fq "xdg-config/${config_dir}" "${BACKUP_DIR}/flatpak/overrides-before.txt"; then
      printf '%s\n' "$config_dir" >>"${BACKUP_DIR}/flatpak/added-filesystem-overrides.txt"
    fi
  done
  cat >>"$UNDO_SCRIPT" <<'EOF'
if command -v flatpak >/dev/null && [[ -f "${BACKUP_DIR}/flatpak/added-filesystem-overrides.txt" ]]; then
  while IFS= read -r config_dir; do
    flatpak override --user --nofilesystem="xdg-config/${config_dir}" || true
  done < "${BACKUP_DIR}/flatpak/added-filesystem-overrides.txt"
fi
EOF
fi

stash_prefixed_paths "$THEMES_DIR" preexisting-themes "$THEME_NAME"
stash_prefixed_paths "$ICONS_DIR" preexisting-icons "$THEME_NAME"
stash_prefixed_paths "$(dirname "$WALLPAPER_DIR")" preexisting-wallpapers "$THEME_NAME"
stash_exact_path "${EXTENSIONS_DIR}/${DOCK_UUID}" preexisting-extensions
stash_exact_path "${EXTENSIONS_DIR}/${BLUR_UUID}" preexisting-extensions
stash_exact_path "${HOME}/.config/gtk-4.0" preexisting-gtk-4.0
chmod 700 "$UNDO_SCRIPT"

download_source() {
  local repository="$1"
  local archive="$WORK_DIR/${repository}.tar.gz"
  curl --fail --location --retry 3 --retry-delay 2 \
    "https://github.com/vinceliuice/${repository}/archive/refs/heads/master.tar.gz" \
    --output "$archive"
  tar -xzf "$archive" -C "$WORK_DIR"
  find "$WORK_DIR" -mindepth 1 -maxdepth 1 -type d -name "${repository}-*" -print -quit
}

install_ego_extension() {
  local uuid="$1" safe_uuid tag zip target
  safe_uuid="${uuid//@/_}"
  tag="$(python3 - "$uuid" "$shell_major" <<'PY'
import json
import sys
from urllib.parse import quote
from urllib.request import urlopen

uuid, shell_major = sys.argv[1:]
url = 'https://extensions.gnome.org/extension-info/?uuid=' + quote(uuid, safe='')
with urlopen(url, timeout=30) as response:
    info = json.load(response)
version = info.get('shell_version_map', {}).get(shell_major)
if not version:
    raise SystemExit(f'No {shell_major}-compatible release is published for {uuid}')
print(version['pk'])
PY
)" || { warn "Could not find a GNOME ${shell_major}-compatible ${uuid} release."; return 1; }

  zip="${WORK_DIR}/${safe_uuid}.zip"
  target="${EXTENSIONS_DIR}/${uuid}"
  curl --fail --location --retry 3 --retry-delay 2 \
    "https://extensions.gnome.org/download-extension/${uuid}.shell-extension.zip?version_tag=${tag}" \
    --output "$zip"
  mkdir -p "$target"
  unzip -q "$zip" -d "$target"
  # Some Extensions website archives ship the XML schema but not its compiled
  # cache.  Compile it here so gsettings can configure the extension now.
  if compgen -G "${target}/schemas/*.gschema.xml" >/dev/null; then
    glib-compile-schemas "${target}/schemas"
  fi
}

note 'Downloading the MacTahoe GTK and icon sources'
GTK_SOURCE="$(download_source MacTahoe-gtk-theme)"
ICON_SOURCE="$(download_source MacTahoe-icon-theme)"
[[ -n "$GTK_SOURCE" && -n "$ICON_SOURCE" ]] || { printf 'Theme download failed.\n' >&2; exit 1; }

note 'Installing the macOS 26-style GTK, GNOME Shell, libadwaita, icon, and cursor themes'
bash "${GTK_SOURCE}/install.sh" \
  -d "$THEMES_DIR" -n "$THEME_NAME" -c dark -o normal -t default \
  -b -l --shell -p 60 -i simple --round
bash "${ICON_SOURCE}/install.sh" -d "$ICONS_DIR" -n "$THEME_NAME" -t default

GTK_THEME="${THEME_NAME}-Dark"
if [[ ! -d "${THEMES_DIR}/${GTK_THEME}" ]]; then
  GTK_THEME="$(find "$THEMES_DIR" -mindepth 1 -maxdepth 1 -type d -name "${THEME_NAME}*Dark*" -printf '%f\n' | head -n 1)"
fi
[[ -n "$GTK_THEME" && -d "${THEMES_DIR}/${GTK_THEME}" ]] || { printf 'GTK theme installation did not produce a usable theme.\n' >&2; exit 1; }

mkdir -p "$WALLPAPER_DIR"
cp "${GTK_SOURCE}/wallpaper/MacTahoe-day.jpeg" "${WALLPAPER_DIR}/MacTahoe-day.jpeg"
cp "${GTK_SOURCE}/wallpaper/MacTahoe-night.jpeg" "${WALLPAPER_DIR}/MacTahoe-night.jpeg"

note 'Downloading GNOME Shell extensions compatible with this GNOME release'
install_ego_extension "$DOCK_UUID"
install_ego_extension "$BLUR_UUID"

note 'Configuring the floating dock and liquid-glass blur'
gnome-extensions disable ubuntu-dock@ubuntu.com 2>/dev/null || true
gnome-extensions enable "$USER_THEME_UUID" 2>/dev/null || warn 'User Themes will be enabled after you next log in.'
gnome-extensions enable "$DOCK_UUID" 2>/dev/null || warn 'Dash to Dock will be enabled after you next log in.'
gnome-extensions enable "$BLUR_UUID" 2>/dev/null || warn 'Blur my Shell will be enabled after you next log in.'

# A freshly copied extension is not always visible to the current Wayland
# Shell process.  Persist it in the enabled list as well, so it is reliably
# loaded on the required next login.
ensure_extension_enabled() {
  local uuid="$1" enabled
  enabled="$(gsettings get org.gnome.shell enabled-extensions)"
  [[ "$enabled" == *"'$uuid'"* ]] && return 0
  if [[ "$enabled" == '[]' ]]; then
    enabled="['$uuid']"
  else
    enabled="${enabled%]}, '$uuid']"
  fi
  gsettings set org.gnome.shell enabled-extensions "$enabled"
}
ensure_extension_enabled "$USER_THEME_UUID"
ensure_extension_enabled "$DOCK_UUID"
ensure_extension_enabled "$BLUR_UUID"

extension_gsetting() {
  local uuid="$1" schema="$2" key="$3" value="$4"
  local schema_dir="${EXTENSIONS_DIR}/${uuid}/schemas"
  gsettings --schemadir "$schema_dir" set "$schema" "$key" "$value"
}

# A bottom, compact, auto-hiding dock resembles macOS more closely than the
# stock Ubuntu side dock.  The theme's own helper matches its dock CSS to the
# installed Dash to Dock version.
extension_gsetting "$DOCK_UUID" org.gnome.shell.extensions.dash-to-dock dock-position "'BOTTOM'"
extension_gsetting "$DOCK_UUID" org.gnome.shell.extensions.dash-to-dock dock-fixed false
extension_gsetting "$DOCK_UUID" org.gnome.shell.extensions.dash-to-dock autohide true
extension_gsetting "$DOCK_UUID" org.gnome.shell.extensions.dash-to-dock intellihide true
extension_gsetting "$DOCK_UUID" org.gnome.shell.extensions.dash-to-dock extend-height false
extension_gsetting "$DOCK_UUID" org.gnome.shell.extensions.dash-to-dock height-fraction 0.75
extension_gsetting "$DOCK_UUID" org.gnome.shell.extensions.dash-to-dock dash-max-icon-size 56
extension_gsetting "$DOCK_UUID" org.gnome.shell.extensions.dash-to-dock show-show-apps-button false
extension_gsetting "$DOCK_UUID" org.gnome.shell.extensions.dash-to-dock apply-custom-theme false

extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.panel blur true
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.panel customize true
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.panel sigma 70
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.panel brightness 0.62
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.panel color "(0.035, 0.045, 0.075, 0.42)"
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.panel noise-amount 0.025
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.panel static-blur false
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.dash-to-dock blur true
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.dash-to-dock customize true
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.dash-to-dock sigma 70
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.dash-to-dock brightness 0.66
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.dash-to-dock color "(0.035, 0.045, 0.075, 0.38)"
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.dash-to-dock noise-amount 0.025
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.dash-to-dock corner-radius 24
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.dash-to-dock static-blur false
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.overview customize true
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.overview sigma 65
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.overview brightness 0.58
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.overview color "(0.035, 0.045, 0.075, 0.45)"
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.appfolder customize true
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.appfolder sigma 80
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.appfolder brightness 0.42
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.appfolder color "(0.035, 0.045, 0.075, 0.48)"
# Dynamic per-window blur: focused windows remain fully opaque/readable while
# unfocused windows are softened to make overlaps and shell overlays legible.
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.applications blur true
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.applications enable-all true
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.applications static-blur false
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.applications customize true
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.applications sigma 55
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.applications brightness 0.78
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.applications color "(0.025, 0.035, 0.06, 0.22)"
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.applications opacity 175
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.applications dynamic-opacity true
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.applications corner-radius 18
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.applications blur-on-overview true
extension_gsetting "$BLUR_UUID" org.gnome.shell.extensions.blur-my-shell.applications noise-amount 0.018

bash "${GTK_SOURCE}/tweaks.sh" --dash-to-dock || warn 'The theme could not patch Dash to Dock CSS; the dock itself is still installed.'

note 'Applying the visual settings'
gsettings set org.gnome.desktop.interface gtk-theme "$GTK_THEME"
gsettings set org.gnome.desktop.interface icon-theme "$THEME_NAME"
gsettings set org.gnome.desktop.interface cursor-theme "$THEME_NAME"
gsettings set org.gnome.desktop.interface cursor-size 24
gsettings set org.gnome.desktop.interface color-scheme prefer-dark
gsettings set org.gnome.desktop.wm.preferences button-layout 'close,minimize,maximize:'
gsettings set org.gnome.desktop.background picture-uri "file://${WALLPAPER_DIR}/MacTahoe-day.jpeg"
gsettings set org.gnome.desktop.background picture-uri-dark "file://${WALLPAPER_DIR}/MacTahoe-night.jpeg"
gsettings set org.gnome.desktop.background picture-options zoom
gsettings set org.gnome.shell.extensions.user-theme name "$GTK_THEME"

if command -v flatpak >/dev/null; then
  note 'Giving this user’s Flatpak apps read-only access to the GTK theme configuration'
  flatpak override --user --filesystem=xdg-config/gtk-3.0:ro --filesystem=xdg-config/gtk-4.0:ro || warn 'Flatpak theme access was not configured.'
fi

if [[ "$WITH_LOGIN_SCREEN" == true ]]; then
  note 'Applying the optional GDM login-screen theme'
  cp -a "$GTK_SOURCE" "${BACKUP_DIR}/gdm-theme-source"
  if sudo bash "${GTK_SOURCE}/tweaks.sh" --gdm -c dark -t default; then
    cat >>"$UNDO_SCRIPT" <<'EOF'
if [[ -d "${BACKUP_DIR}/gdm-theme-source" ]]; then
  printf '\nReverting the optional GDM login-screen theme...\n'
  sudo bash "${BACKUP_DIR}/gdm-theme-source/tweaks.sh" -g -r || \
    printf 'GDM could not be reverted automatically; see the theme source saved in this backup.\n' >&2
fi
EOF
  else
    warn 'The login-screen theme could not be applied. Your desktop theme is still complete.'
  fi
fi

cat >>"$UNDO_SCRIPT" <<'EOF'
printf '\nRestored the saved desktop settings.  Log out and back in to fully reload GNOME Shell.\n'
EOF

cat >"${BACKUP_DIR}/README.txt" <<EOF
macOS 26 glass desktop backup
Created: $(date --iso-8601=seconds)
GNOME Shell: $(gnome-shell --version)

Undo this desktop transformation with:
  bash "${UNDO_SCRIPT}"

The undo action restores the settings captured before this installation and
preserves the current MacOS26Glass theme files under undo-preserved/.
Log out and log in again after undoing or applying this theme.
EOF

printf '\nDone.  Log out and log back in now to fully reload GNOME Shell.\n'
printf 'Undo script: %s\n' "$UNDO_SCRIPT"
if [[ "$WITH_LOGIN_SCREEN" != true ]]; then
  printf 'Tip: rerun with --with-login-screen later if you also want a themed login screen.\n'
fi
