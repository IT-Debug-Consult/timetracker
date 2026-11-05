#!/usr/bin/env bash
# Installer shipped in dist/ by build_dist.sh. Installs the prebuilt Flatpak
# bundle plus the host-side tray/marker scripts and systemd units.
set -euo pipefail

DIST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_ID="at.it_debug.timetracker"
RUNTIME_VERSION="__RUNTIME_VERSION__"
FLATHUB_REPO="https://flathub.org/repo/flathub.flatpakrepo"
LIB_DIR="$HOME/.local/lib/timetracker"
UNIT_DIR="$HOME/.config/systemd/user"
AUTOSTART_DIR="$HOME/.config/autostart"
TRAY_PATH="$LIB_DIR/tray.py"
MARKERS_PATH="$LIB_DIR/markers.py"

# --- Debian/Ubuntu package dependencies ---
DEB_PACKAGES=(flatpak python3-gi python3-cairo gir1.2-gtk-3.0 gir1.2-ayatanaappindicator3-0.1)
if command -v dpkg-query > /dev/null; then
    missing=()
    for pkg in "${DEB_PACKAGES[@]}"; do
        if ! dpkg-query -W -f='${Status}' "$pkg" 2> /dev/null | grep -q "install ok installed"; then
            missing+=("$pkg")
        fi
    done
    if [ ${#missing[@]} -gt 0 ]; then
        echo "Installing missing packages: ${missing[*]}"
        sudo apt-get update
        sudo apt-get install -y "${missing[@]}"
    else
        echo "All required packages already installed."
    fi
else
    echo "Warning: not a Debian-based system, make sure these (or equivalents) are installed:" >&2
    echo "  ${DEB_PACKAGES[*]}" >&2
fi

# --- Flatpak app (screenshot capturer) ---
flatpak remote-add --user --if-not-exists flathub "$FLATHUB_REPO"
flatpak install --user -y --noninteractive flathub "org.gnome.Platform//$RUNTIME_VERSION"
flatpak install --user -y --noninteractive --reinstall "$DIST_DIR/$APP_ID.flatpak"

# --- Host-side scripts ---
mkdir -p "$LIB_DIR" "$UNIT_DIR" "$AUTOSTART_DIR"
install -m755 "$DIST_DIR/tray.py" "$DIST_DIR/markers.py" "$LIB_DIR/"
install -m644 "$DIST_DIR/pause.py" "$LIB_DIR/"

# --- systemd units and tray autostart ---
cp "$DIST_DIR/systemd/timetracker-screenshot.service" "$UNIT_DIR/"
cp "$DIST_DIR/systemd/timetracker-screenshot.timer" "$UNIT_DIR/"
sed "s|__SCRIPT_PATH__|$MARKERS_PATH|" "$DIST_DIR/systemd/timetracker-markers.service" \
    > "$UNIT_DIR/timetracker-markers.service"
sed "s|__SCRIPT_PATH__|$TRAY_PATH|" "$DIST_DIR/systemd/timetracker-tray.desktop" \
    > "$AUTOSTART_DIR/timetracker-tray.desktop"

systemctl --user daemon-reload
systemctl --user enable --now timetracker-screenshot.timer
systemctl --user enable timetracker-markers.service
systemctl --user restart timetracker-markers.service

# Start the tray icon now too, so it's usable without a re-login.
if ! pgrep -f "python3 $TRAY_PATH" > /dev/null; then
    nohup python3 "$TRAY_PATH" > /dev/null 2>&1 &
    disown
fi

echo
echo "Installed. Screenshots every 7.5 minutes -> ~/.local/share/timetracker/screenshots/"
echo "Scripts installed to $LIB_DIR (this folder can be deleted now)."
echo "Check status:  systemctl --user status timetracker-screenshot.timer"
echo "View logs:     journalctl --user -u timetracker-screenshot.service"
