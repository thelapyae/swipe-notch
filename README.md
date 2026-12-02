<img src="docs/images/swipe-notch-logo.png" alt="Swipe Notch logo" width="112">

# Swipe Notch

Swipe Notch puts a terminal for your coding agents at the top of your screen. Pull down with four fingers to open it, then pull down again to hide it. Each agent keeps its terminal session when you switch agents or hide the panel.

[macOS setup](#macos) · [Linux setup](#linux) · [Supported CLIs](#supported-clis)

![Screen recording of Swipe Notch opening a Codex terminal and folding back into the notch](docs/images/swipe-notch-demo.gif)

[View the still screenshot](docs/images/swipe-notch-codex.png)

## macOS

You’ll need macOS 14 or later, Swift 6, and the command-line tools for the agents you want to use. A Mac trackpad enables the gesture. The menu bar and keyboard shortcut also work on displays without a physical notch.

```sh
git clone https://github.com/thelapyae/swipe-notch.git
cd swipe-notch
./script/build_and_run.sh
```

The script creates and launches an ad-hoc-signed `dist/Swipe Notch.app`. Use **Control–Option–Space** if your trackpad gesture is unavailable. If macOS also acts on a downward swipe, disable its conflicting four-finger gesture under **System Settings → Trackpad → More Gestures**.

### macOS controls

A native gesture guide appears on launch until you choose **Don’t show again**. Open it any time from the menu bar.

- **Four-finger pull down** opens or hides the panel. A short pull springs back. Swipe up remains available to macOS.
- **Four-finger swipe left/right** moves to the next or previous installed agent while the panel is open. If macOS switches Spaces at the same time, change **Swipe between full-screen applications** to three fingers under **Trackpad → More Gestures**.
- **Command–Option–Left/Right** switches between installed agents while the panel is open. Click an icon at the top left to jump directly to that agent.
- **Open Agent** in the menu bar lists the same installed CLIs and their direct launch shortcuts. Use **Command–Option** with the displayed number while the menu or notch is open. The eleventh slot uses **]**.
- **Projects** can be added in **Swipe Notch → Settings…** or **Manage Projects…** in the top-right picker. Select a folder to open the current agent there. Each agent remembers its own folder. Press **Command–D** to start another session in that agent’s current folder, and choose its session from the same picker. Press **Command–W** or choose **Close Session** to end the current session.
- **Codex accounts** can be switched from the top-right picker. Choose **Add Codex Account…** to open an isolated CLI profile and sign in there. Choose **Rename Codex Account…** to change its displayed name. **Default Account** continues to use your existing Codex login. Running sessions remain attached to the account that started them. The menu-bar usage report shows each account separately.
- **Agent Usage** shows reported remaining quota, reset times, and credits. Agents without reported quota or credits are omitted. Pi usage is attributed to its configured provider and, where supported, shows that provider’s CLI account.
- **Activity** shows a small badge near the notch while a terminal launched by Swipe Notch is working, waiting for input, or has just finished. Click it to reopen that agent. Support depends on the CLI’s local status protocol or hooks.

## Linux

The Linux port uses GTK3, VTE, and libinput. It was tested on Ubuntu 22.04 with GNOME over XWayland. The window keeps a separate terminal per installed agent and opens your shell when it finds none.

```sh
sudo apt install python3-gi gir1.2-gtk-3.0 gir1.2-vte-2.91 libinput-tools
git clone https://github.com/thelapyae/swipe-notch.git
cd swipe-notch
/usr/bin/python3 linux/swipe_notch_app.py
```

Four-finger gestures require permission to read input devices. See the [Linux guide](linux/README.md#permissions-and-privacy) for setup and what the permission grants. Use the agent buttons to switch terminals and **Ctrl–Shift–W** to hide the panel.

## Supported CLIs

Codex, Claude Code, OpenCode, Pi, GitHub Copilot CLI, Cursor CLI, Gemini CLI, Antigravity CLI, Cline, Kiro, and Amp. Swipe Notch looks for executables on your shell’s PATH and in common macOS install locations. Icons appear when a supported CLI is installed.

## Develop

The unit tests require full Xcode for XCTest.

```sh
swift test --build-system native
./script/build_and_run.sh --build-only
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for the code layout and manual checks.

## Platform and privacy

Swipe Notch reads trackpad contacts with macOS’s private MultitouchSupport framework. A macOS update can break gesture detection. The keyboard shortcut and menu bar remain available independently.

Activity comes from terminal status messages and launch-scoped hooks. Swipe Notch keeps the activity state local and does not collect prompt or tool text for its badge. The usage collector uses existing CLI sign-ins to query each supported provider for limits. Access depends on that CLI’s credential store, your plan, and the provider’s current usage API.

## Credits

[BanyarHtaw (@banyar11320-bit)](https://github.com/banyar11320-bit) contributed the [Linux port](https://github.com/thelapyae/swipe-notch/pull/1), including the GTK/VTE terminal panel and libinput gestures.

Swipe Notch uses [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) for the embedded terminal. The usage menu is inspired by [Omarchy’s Agents panel](https://github.com/omacom/omarchy/tree/main/shell/plugins/agents). The notch and activity interactions draw inspiration from [AppGram’s AgentNotch](https://github.com/appgram/agentnotch) and [ykushch’s NotchAgent](https://github.com/ykushch/notchagent).

See [agent icon credits and licenses](Resources/AgentIcons/README.md).

Released under the [MIT License](LICENSE).
