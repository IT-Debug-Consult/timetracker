# timetracker

Captures a desktop screenshot every 7.5 minutes for manual time-tracking review.

- `screenshot.py` — captures one screenshot via the XDG Desktop Portal (GNOME's
  direct Shell D-Bus screenshot API is locked down since GNOME 50) and saves it
  to `~/.local/share/timetracker/screenshots/YYYY-MM-DD/HH-MM-SS_HOSTNAME.png`. Skips
  capture while the screen is locked or while paused (see below). Two capture
  methods, selected with `--method`:
  - `screenshot` (default) — the Screenshot portal, which on GNOME always
    flashes the screen and plays a shutter sound.
  - `screencast` — silent. Opens a ScreenCast portal session, pulls one frame
    per monitor off the PipeWire stream, stitches them together and closes the
    session again. The only visible trace is GNOME's screen-sharing indicator
    in the top bar for a moment.
- `pause.py` — shared pause-state module (`~/.local/share/timetracker/pause.json`).
  A pause expires either when its duration elapses or at the next boot,
  whichever comes first.
- `markers.py` — a small user daemon that reacts to session events the timer
  can't capture. It writes synthetic 640x480 frames into the same screenshot
  folder for a `suspend` (from logind's `PrepareForSleep` on the system bus,
  guarded by a `delay` sleep inhibitor so it lands on disk before the machine
  goes down) and a `screen locked` (from `org.gnome.ScreenSaver`'s
  `ActiveChanged` on the session bus) — without these a suspend or lock is just
  an unexplained gap. On **unlock** it instead triggers one real capture right
  away (`systemctl --user start timetracker-screenshot.service`) so returning
  to the desk is sampled immediately rather than up to 7.5 min later. Markers
  are skipped while paused; a suspend usually locks first, so expect a
  lock+suspend pair a moment apart. Runs unsandboxed (local file write +
  `systemctl` + `login1` / `ScreenSaver` D-Bus only).
- `tray.py` — a system tray icon (top panel) with a menu to pause capture for
  15/30/60/120 minutes or resume immediately. Requires the "AppIndicator and
  KStatusNotifierItem Support" GNOME Shell extension to be visible. Ubuntu ships 
  the extension preinstalled under the name "Ubuntu AppIndicators". On other 
  distributions such as Fedora or Debian with stock GNOME, you would have 
  to install the extension yourself from extensions.gnome.org. `tray.py` runs
  unsandboxed (it only needs local D-Bus/pause-state access, no portal calls).
- `flatpak/` — a Flatpak manifest (`at.it_debug.timetracker`) that packages
  `screenshot.py` + `pause.py` so the portal grants are scoped to this
  app specifically (see "Sandboxing" below).
- `systemd/` — a user-level systemd timer that runs the Flatpak every 7.5
  minutes, a `timetracker-markers.service` unit that keeps `markers.py`
  running, plus the tray icon's autostart `.desktop` entry.
- `install.sh` — installs the GNOME Flatpak runtime/SDK, builds and installs
  the Flatpak, enables the timer and the marker service, and launches the
  tray icon.

## Setup

Only tested on Ubuntu 26.04 (GNOME 50, Wayland session). Other distributions
or releases may work but are untested.

```
./install.sh
```

Requires `flatpak` and `flatpak-builder` packages. You can install with apt:

```
apt install flatpak  flatpak-builder
```

`screenshot.py` needs no further Python packages: it runs inside the Flatpak,
and the GNOME runtime already provides its bindings (GLib, GTK 4, GStreamer,
GdkPixbuf). `markers.py` and `tray.py` run directly on the host and use only
the Python standard library plus these system packages (no `pip` needed):

- `python3-gi` — GObject bindings (GLib/Gio), used by both
- `python3-cairo` — draws the marker frames in `markers.py`
- `gir1.2-gtk-3.0` and `gir1.2-ayatanaappindicator3-0.1` — the tray icon and
  its menu in `tray.py`

```
apt install python3-gi python3-cairo gir1.2-gtk-3.0 gir1.2-ayatanaappindicator3-0.1
```

### Installing on another machine

`./build_dist.sh` builds the Flatpak into a single-file bundle and assembles
a self-contained `dist/` folder: the bundle, the host scripts (`tray.py`,
`markers.py`, `pause.py`), the `systemd/` files and an `install.sh` (generated
from `dist_install.sh`). Copy `dist/` to the target machine and run:

```
./install.sh
```

It installs any missing apt packages (`flatpak`, `python3-gi`,
`python3-cairo`, `gir1.2-gtk-3.0`, `gir1.2-ayatanaappindicator3-0.1`) via
`sudo apt-get`, adds Flathub, installs the `org.gnome.Platform` runtime and
the bundle, copies the host scripts to `~/.local/lib/timetracker/`, and
enables the timer, the marker service and the tray autostart. The target
needs neither `flatpak-builder` nor the SDK, and the `dist/` folder can be
deleted afterwards. Re-run `./build_dist.sh` after any code change.

The first run downloads the `org.gnome.Platform`/`org.gnome.Sdk`
runtime (//50) from Flathub if not already present — a few hundred MB.

The very first capture needs a one-time consent, separately for each method.

With `screencast` it is a screen-sharing dialog: select all monitors and click
Share. The portal answers with a restore token, which `screenshot.py` keeps in
`~/.local/share/timetracker/screencast-token` and renews on every capture
(tokens are single-use), so the grant persists across reboots — every later
capture runs fully headless, no dialog, in about a second.

Note that the `screencast` grant covers exactly the monitors selected in the
dialog, identified by vendor/model/serial (not by connector) — it is not a
grant for "all screens". Left alone, xdg-desktop-portal-gnome 50 keeps using
the grant when a monitor is added (the new one is silently missing from the
captures) and re-prompts on every capture when a granted one is missing.

So `screenshot.py` records the enabled monitors (from
`org.gnome.Mutter.DisplayConfig`, again without connectors) in
`~/.local/share/timetracker/screencast-screens` whenever it stores a token.
If the next capture finds a different set — monitor added, removed, swapped,
disabled — it deletes the token first, so the dialog comes back once: select
all monitors and click Share. If it is ignored, that capture fails after about
two minutes and the next one asks again. Moving the same monitors to different
ports changes nothing. The `screenshot` method has none of this; it always
captures whatever is connected.

With `screenshot` GNOME refuses to show the consent dialog for a
window-less/headless caller ("only the focused app is allowed to show a system
access dialog"), so `screenshot.py` briefly opens a focused 1x1 window just
for that first request, to give the dialog something to attach to. Click Allow
when it appears. From then on the grant is stored on disk
(`~/.local/share/flatpak/db/screenshot`) and persists across reboots.

The timer unit runs the `screencast` method. To switch it to `screenshot`,
remove the switch from `ExecStart` in
`systemd/timetracker-screenshot.service` and re-run `./install.sh`:

```
ExecStart=/usr/bin/flatpak run at.it_debug.timetracker
```

## Sandboxing

`screenshot.py` runs as a proper Flatpak app (`at.it_debug.timetracker`)
instead of a plain unsandboxed script. This matters because of how
`xdg-desktop-portal` identifies callers: a plain unsandboxed process has no
identity the portal can distinguish, so *any* unsandboxed program on the
machine ends up sharing one generic `''` grant in the permission store — not
scoped to this script at all. Packaging it as a real Flatpak gives it its own
distinct identity, confined filesystem access (only `xdg-data/timetracker`
and `xdg-pictures`, read-only `/usr`+`/etc`, nothing else), and no network
access (`--unshare-net` is implicit — network isn't in `finish-args`).

A lighter-weight alternative — faking a `/.flatpak-info` file inside a manual
`bubblewrap` sandbox, without a real Flatpak build — was tried first and
rejected: this version of `xdg-desktop-portal` cross-checks a `bwrapinfo.json`
that only the real `flatpak run` launcher produces, specifically to prevent
that kind of identity spoofing.

To reset the `screencast` grant (brings back the one-time dialog on the next
capture), delete the restore token:

```bash
rm ~/.local/share/timetracker/screencast-token
```

To inspect or reset the `screenshot` grant directly (GNOME Settings → Apps has
a per-app "Screenshots" switch for this, but it only lists apps with a desktop
entry, and this Flatpak installs none):

```bash
# view current grants
gdbus call --session --dest org.freedesktop.impl.portal.PermissionStore \
  --object-path /org/freedesktop/impl/portal/PermissionStore \
  --method org.freedesktop.impl.portal.PermissionStore.Lookup "screenshot" "screenshot"

# revoke this app's grant (brings back the one-time window dialog on next capture)
gdbus call --session --dest org.freedesktop.impl.portal.PermissionStore \
  --object-path /org/freedesktop/impl/portal/PermissionStore \
  --method org.freedesktop.impl.portal.PermissionStore.DeletePermission "screenshot" "screenshot" "at.it_debug.timetracker"
```

To rebuild after editing `screenshot.py` or `pause.py`, just re-run
`./install.sh` — it rebuilds and reinstalls the Flatpak each time.

## Hardcoded versions

Versions pinned in the project, to revisit when moving to a newer GNOME or
distribution release:

| What | Version | Where |
|---|---|---|
| GNOME Flatpak runtime and SDK (`org.gnome.Platform`, `org.gnome.Sdk`) | `50` | `flatpak/at.it_debug.timetracker.json` (`runtime-version`), `install.sh` (`//50`) — must match |
| `Gio` bindings API | `2.0` | `screenshot.py`, `markers.py` |
| `GdkPixbuf` bindings API | `2.0` | `screenshot.py` |
| `Gst` (GStreamer) bindings API | `1.0` | `screenshot.py` |
| `Gtk` and `GdkWayland` bindings API (consent window) | `4.0` | `screenshot.py` |
| `Gtk` bindings API (tray menu) | `3.0` | `tray.py` |
| `AyatanaAppIndicator3` bindings API | `0.1` | `tray.py` |

The bindings entries are the API versions passed to `gi.require_version()`,
not package versions. Nothing else is pinned: the host scripts use the
system's `python3`, and the apt packages are installed at whatever version the
distribution ships.

## Usage

```
systemctl --user status timetracker-screenshot.timer   # check schedule
journalctl --user -u timetracker-screenshot.service     # view logs
systemctl --user stop timetracker-screenshot.timer      # stop entirely
journalctl --user -u timetracker-markers.service         # suspend / lock marker logs
```

To pause temporarily, use the tray icon menu instead of stopping the timer —
it resumes itself automatically after the chosen duration or at next boot.

Screenshots accumulate under `~/.local/share/timetracker/screenshots/` with no
automatic cleanup — delete old dated folders manually as needed.

## License

BSD 2-Clause, see [LICENSE](LICENSE).
