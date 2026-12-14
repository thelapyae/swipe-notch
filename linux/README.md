# Swipe Notch for Linux

Swipe Notch is a GTK3 + VTE terminal panel for AI agent CLIs. A four-finger
pull-down on the touchpad shows or hides it. Each agent keeps its own session
while hidden or switched, and `$SHELL` runs if no supported agent is
installed.

## Tested on

Ubuntu 22.04, GNOME, Wayland session via XWayland (`GDK_BACKEND=x11`). Agents
opened and used: Codex, OpenCode (detected and launches, not fully tested) and 
Gemini CLI. Detection uses executable
names; Cursor also accepts an `agent` symlink to `cursor-agent`. Other
distros and desktops are not tested.

## Quick start

```sh
git clone https://github.com/thelapyae/swipe-notch.git
cd swipe-notch/linux
./install.sh
```

The installer checks for the GTK, VTE, and libinput packages and offers the
exact `apt install` command if anything is missing. It also offers to add you
to the `input` group, then creates `~/.local/bin/swipe-notch`, an application
menu entry, and an optional login autostart entry. It never runs `sudo`
unless you answer yes (or pass `--yes`).

Log out and back in once if the installer added you to `input`, then pull down
with four fingers. If you move the checkout, run `./install.sh` again so the
launcher points at the new path.

Other modes:

```sh
./install.sh --dry-run    # print the plan, change nothing
./install.sh --yes        # answer yes to the questions
./install.sh uninstall    # remove only the files the installer created
```

## Manual install

If you prefer to do the setup yourself:

1. Install the GTK, VTE, and libinput packages:
   `sudo apt install python3-gi gir1.2-gtk-3.0 gir1.2-vte-2.91 libinput-tools`
2. Add yourself to the `input` group (see
   [Permissions and privacy](#permissions-and-privacy)), then log out and back
   in.
3. From the repository root, run
   `cd linux && /usr/bin/python3 swipe_notch_app.py`. Add `--debug` to log
   gesture results and window visibility to stderr.
4. Run tests from the repository root with
   `python3 -m unittest discover -s linux -v`.

## Permissions and privacy

The app reads gestures from `libinput debug-events`, which needs access to
`/dev/input`. Add yourself to the `input` group with
`sudo usermod -aG input $USER`, then log out and back in. It parses only swipe
lines and stores or sends nothing.
The `input` group can read all input devices, so add yourself only if you are comfortable with that.

## Use

With the panel open, pull down again to hide it. Use the agent buttons to
switch sessions. Hide with `Ctrl+Shift+W` or the Close button. Copy with
`Ctrl+Shift+C` or `Ctrl+Insert`; paste with `Ctrl+Shift+V` or `Shift+Insert`.
Esc is passed to the agent.

## Tuning

The pull-down commits when total unaccelerated vertical distance reaches
`THRESHOLD_UDY` in `swipe_recognizer.py` (default `120`). Accelerated distance
is kept for display only; using unaccelerated distance keeps the threshold
independent of pointer acceleration. When `stdbuf` is available,
`libinput debug-events` runs through `stdbuf -oL` so output is line-buffered.

## Known limits

Always-on-top depends on XWayland. Four-finger gestures may conflict with the
desktop's own gestures.
Complex scripts such as Burmese may render with spacing problems in VTE-based terminals.

## Not yet supported on Linux

Project folders per agent, activity badge, agent usage panel, live pull-down
preview, keyboard shortcut to toggle without a touchpad, and gesture
onboarding.
