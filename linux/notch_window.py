#!/usr/bin/env python3
"""Undecorated GTK3 + VTE terminal panel for Ubuntu 22.04."""

from __future__ import annotations

import os
import sys
import time
from dataclasses import dataclass
from typing import Optional, Sequence

# GTK3 cannot position top-level windows under native Wayland; the compositor
# owns placement. Force X11 so move() works, which means XWayland on a Wayland
# session. This must be set before importing Gtk.
os.environ["GDK_BACKEND"] = "x11"

import gi

gi.require_version("Gdk", "3.0")
gi.require_version("Gtk", "3.0")
gi.require_version("Vte", "2.91")

from gi.repository import Gdk, Gio, GLib, Gtk, Vte

from agents import detect_agents

WINDOW_WIDTH = 800
WINDOW_HEIGHT = 400
EARLY_EXIT_THRESHOLD_SECONDS = 3.0


def top_center_x(screen_width: int, window_width: int) -> int:
    """Return the left edge that centers a window on a screen."""
    return max(0, (screen_width - window_width) // 2)


def should_auto_respawn(
    spawn_time: float,
    exit_time: float,
    threshold: float = EARLY_EXIT_THRESHOLD_SECONDS,
) -> bool:
    """Return whether a process ran long enough to restart automatically."""
    return exit_time - spawn_time > threshold


def key_action(keyval: int, state: int) -> Optional[str]:
    """Map a key press to a terminal clipboard or panel action."""
    control = bool(state & Gdk.ModifierType.CONTROL_MASK)
    shift = bool(state & Gdk.ModifierType.SHIFT_MASK)

    if control and shift:
        if keyval in (Gdk.KEY_c, Gdk.KEY_C):
            return "copy"
        if keyval in (Gdk.KEY_v, Gdk.KEY_V):
            return "paste"
        if keyval in (Gdk.KEY_w, Gdk.KEY_W):
            return "hide"
    elif shift and keyval == Gdk.KEY_Insert:
        return "paste"
    elif control and keyval == Gdk.KEY_Insert:
        return "copy"
    return None


@dataclass(frozen=True)
class SessionSpec:
    """The label and command for one terminal session."""

    name: str
    command: tuple[str, ...]


def build_session_specs(
    agents: Sequence[tuple[str, str]],
    shell: str,
) -> list[SessionSpec]:
    """Build one terminal per installed agent, or a shell fallback."""
    if agents:
        return [SessionSpec(name, (path,)) for name, path in agents]
    return [SessionSpec("Shell", (shell,))]


@dataclass
class TerminalSession:
    """One persistent VTE terminal and its spawn state."""

    spec: SessionSpec
    terminal: Vte.Terminal
    spawned: bool = False
    spawn_pending: bool = False
    spawn_time: Optional[float] = None
    early_exit: bool = False


class NotchWindow(Gtk.Window):
    """Terminal panel anchored to the top center of the primary monitor."""

    def __init__(self) -> None:
        super().__init__(title="Swipe Notch")
        self._destroyed = False
        self._sessions: list[TerminalSession] = []

        self.set_default_size(WINDOW_WIDTH, WINDOW_HEIGHT)
        self.set_resizable(False)
        self.set_decorated(False)
        self.set_keep_above(True)
        self.set_skip_taskbar_hint(True)
        self.set_skip_pager_hint(True)
        self.set_position(Gtk.WindowPosition.NONE)

        shell = os.environ.get("SHELL") or "/bin/bash"
        agents = detect_agents(os.environ.get("PATH", ""))
        specs = build_session_specs(agents, shell)

        self._stack = Gtk.Stack()
        self._stack.set_transition_type(Gtk.StackTransitionType.NONE)

        for index, spec in enumerate(specs):
            terminal = self._create_terminal()
            session = TerminalSession(spec=spec, terminal=terminal)
            self._sessions.append(session)
            self._stack.add_titled(terminal, f"session-{index}", spec.name)
            terminal.connect("child-exited", self._on_child_exited, session)

        self._stack.connect(
            "notify::visible-child",
            self._on_visible_child_changed,
        )

        top_bar = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
        top_bar.set_margin_top(6)
        top_bar.set_margin_bottom(6)
        top_bar.set_margin_start(8)
        top_bar.set_margin_end(8)

        title = Gtk.Label(label="Swipe Notch")
        title.set_xalign(0.0)

        close_button = Gtk.Button(label="Close")
        close_button.set_relief(Gtk.ReliefStyle.NONE)
        close_button.connect("clicked", self._on_close_clicked)

        top_bar.pack_start(title, True, True, 0)
        top_bar.pack_end(close_button, False, False, 0)

        self._switcher: Optional[Gtk.StackSwitcher] = None
        if agents:
            self._switcher = Gtk.StackSwitcher()
            self._switcher.set_stack(self._stack)
            self._switcher.set_halign(Gtk.Align.START)
            self._switcher.set_margin_start(8)
            self._switcher.set_margin_end(8)
            self._switcher.set_margin_bottom(6)

        layout = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
        layout.pack_start(top_bar, False, False, 0)
        if self._switcher is not None:
            layout.pack_start(self._switcher, False, False, 0)
        layout.pack_start(
            Gtk.Separator(orientation=Gtk.Orientation.HORIZONTAL),
            False,
            False,
            0,
        )
        layout.pack_start(self._stack, True, True, 0)
        self.add(layout)

        self.connect("key-press-event", self._on_key_press)
        self.connect("destroy", self._on_destroy)

        first = self._sessions[0]
        self._stack.set_visible_child(first.terminal)
        self._ensure_spawned(first)

    def show_panel(self) -> None:
        """Show, raise, and focus the current terminal."""
        self.show_all()
        self._place_top_center()
        self.present()
        self._focus_current_terminal()

    def hide_panel(self) -> None:
        """Hide the panel without stopping any terminal session."""
        self.hide()

    def toggle_panel(self) -> None:
        """Hide the panel if visible, otherwise show it."""
        if self.get_visible():
            self.hide_panel()
        else:
            self.show_panel()

    def _create_terminal(self) -> Vte.Terminal:
        terminal = Vte.Terminal()
        terminal.set_hexpand(True)
        terminal.set_vexpand(True)
        terminal.connect("key-press-event", self._on_key_press)
        return terminal

    def _place_top_center(self) -> None:
        display = Gdk.Display.get_default()
        if display is None:
            return

        monitor = display.get_primary_monitor() or display.get_monitor(0)
        if monitor is None:
            return

        geometry = monitor.get_geometry()
        window_width = self.get_size()[0] or WINDOW_WIDTH
        x = geometry.x + top_center_x(geometry.width, window_width)
        self.move(x, geometry.y)

    def _current_session(self) -> Optional[TerminalSession]:
        return self._session_for_terminal(self._stack.get_visible_child())

    def _session_for_terminal(self, terminal) -> Optional[TerminalSession]:
        for session in self._sessions:
            if session.terminal is terminal:
                return session
        return None

    def _focus_current_terminal(self) -> None:
        session = self._current_session()
        if session is None:
            return
        self._ensure_spawned(session)
        session.terminal.grab_focus()

    def _on_visible_child_changed(self, stack, _pspec) -> None:
        session = self._current_session()
        if session is None:
            return
        if session.early_exit:
            self._restart_early_exit(session)
        else:
            self._ensure_spawned(session)
        if self.get_visible():
            session.terminal.grab_focus()

    def _ensure_spawned(self, session: TerminalSession) -> bool:
        if (
            self._destroyed
            or session.spawned
            or session.spawn_pending
            or session.early_exit
        ):
            return False

        session.spawn_pending = True
        home = os.path.expanduser("~")
        envv = [f"{key}={value}" for key, value in os.environ.items()]

        session.terminal.spawn_async(
            Vte.PtyFlags.DEFAULT,
            home,
            list(session.spec.command),
            envv,
            GLib.SpawnFlags.DEFAULT,
            None,
            None,
            -1,
            Gio.Cancellable(),
            self._on_spawn_complete,
            session,
        )
        return False

    def _on_spawn_complete(self, terminal, pid, error, user_data=None) -> None:
        session = user_data
        if not isinstance(session, TerminalSession):
            return

        session.spawn_pending = False
        if error is not None:
            print(
                f"Could not start {session.spec.name}: {error.message}",
                file=sys.stderr,
            )
            return
        session.spawn_time = time.monotonic()
        session.spawned = True
        session.early_exit = False

    def _on_child_exited(self, terminal, status, session) -> None:
        exit_time = time.monotonic()
        spawn_time = (
            session.spawn_time
            if session.spawn_time is not None
            else exit_time
        )
        auto_respawn = should_auto_respawn(
            spawn_time,
            exit_time,
            EARLY_EXIT_THRESHOLD_SECONDS,
        )

        session.spawned = False
        session.spawn_pending = False
        session.spawn_time = None

        if self._destroyed:
            return

        if not auto_respawn:
            session.early_exit = True
            self._show_restart_prompt(session, status)
            return

        session.early_exit = False

        # Respawn only the terminal the user is looking at. Hidden sessions
        # are restarted the next time they are selected.
        if self._stack.get_visible_child() is session.terminal:
            GLib.idle_add(self._ensure_spawned, session)

    def _show_restart_prompt(self, session: TerminalSession, status: int) -> None:
        try:
            exit_code = os.waitstatus_to_exitcode(status)
        except ValueError:
            exit_code = status

        message = (
            f"\r\n[Swipe Notch] {session.spec.name} exited with status "
            f"{exit_code}. Press Enter to restart.\r\n"
        )
        session.terminal.feed(list(message.encode("utf-8")))

    def _restart_early_exit(self, session: TerminalSession) -> None:
        session.early_exit = False
        self._ensure_spawned(session)

    def _on_close_clicked(self, button) -> None:
        self.hide_panel()

    def _on_key_press(self, widget, event) -> bool:
        action = key_action(event.keyval, event.state)
        if action == "hide":
            self.hide_panel()
            return True

        session = self._session_for_terminal(widget)
        if action == "copy" and session is not None:
            session.terminal.copy_clipboard()
            return True
        if action == "paste" and session is not None:
            session.terminal.paste_clipboard()
            return True

        if event.keyval in (Gdk.KEY_Return, Gdk.KEY_KP_Enter):
            if session is not None and session.early_exit:
                self._restart_early_exit(session)
                return True

        return False

    def _on_destroy(self, widget) -> None:
        self._destroyed = True


def main() -> int:
    Gtk.init()
    window = NotchWindow()
    window.connect("destroy", lambda *_: Gtk.main_quit())
    window.show_panel()
    Gtk.main()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
