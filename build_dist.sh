#!/usr/bin/env bash
# Build a self-contained dist/ folder that can be copied to another machine
# and installed there with dist/install.sh (no flatpak-builder or SDK needed
# on the target).
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DIST_DIR="$REPO_DIR/dist"
APP_ID="at.it_debug.timetracker"
MANIFEST="$REPO_DIR/flatpak/$APP_ID.json"
FLATHUB_REPO="https://flathub.org/repo/flathub.flatpakrepo"

# Single source of truth for the runtime version: the manifest.
RUNTIME_VERSION="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["runtime-version"])' "$MANIFEST")"

flatpak remote-add --user --if-not-exists flathub "$FLATHUB_REPO"
flatpak install --user -y flathub "org.gnome.Platform//$RUNTIME_VERSION" "org.gnome.Sdk//$RUNTIME_VERSION"

# Build into a local OSTree repo, then export a single-file bundle from it.
# --runtime-repo lets the target machine fetch the runtime from Flathub.
flatpak-builder --force-clean --repo="$REPO_DIR/flatpak/repo" \
    "$REPO_DIR/flatpak/build-dir" "$MANIFEST"

rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR/systemd"

flatpak build-bundle --runtime-repo="$FLATHUB_REPO" \
    "$REPO_DIR/flatpak/repo" "$DIST_DIR/$APP_ID.flatpak" "$APP_ID" master

# Host-side scripts (run unsandboxed, outside the Flatpak).
install -m755 "$REPO_DIR/tray.py" "$REPO_DIR/markers.py" "$DIST_DIR/"
install -m644 "$REPO_DIR/pause.py" "$REPO_DIR/LICENSE" "$DIST_DIR/"
install -m644 "$REPO_DIR"/systemd/* "$DIST_DIR/systemd/"

sed "s|__RUNTIME_VERSION__|$RUNTIME_VERSION|" "$REPO_DIR/dist_install.sh" > "$DIST_DIR/install.sh"
chmod 755 "$DIST_DIR/install.sh"

echo "Built $DIST_DIR:"
ls -l "$DIST_DIR"
echo
echo "Copy the folder to the target machine and run ./install.sh there."
