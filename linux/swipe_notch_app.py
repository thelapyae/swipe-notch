#!/usr/bin/env python3
"""Connect live libinput swipes to the GTK notch panel."""

from __future__ import annotations

import argparse
import signal
import subprocess
import sys
import threading
import time
from typing import Callable, Optional, Sequence

from libinput_swipe import SwipeEvent, stream_debug_events

# Importing notch_window sets GDK_BACKEND before Gtk is loaded.
from notch_window import NotchWindow
from swipe_recognizer import CANCELLED, PULL_DOWN_COMMITTED, SwipeRecognizer

from gi.repository import GLib, Gtk

PERMISSION_HELP = (
    "If libinput could not open input devices, add your user to the "
    "'input' group and log out and back in:\n"
    "  sudo usermod -aG input $USER"
)


class DebugLog:
    """Timestamped stderr logging enabled by --debug."""

    def __init__(self, enabled: bool) -> None:
        self.enabled = enabled
        self._start = time.monotonic()

    def __call__(self, message: str) -> None:
        if not self.enabled:
            return
        elapsed = time.monotonic() - self._start
        print(f"[{elapsed:.3f}] {message}", file=sys.stderr, flush=True)


class VisibilityLogger:
    """Log window show/hide signals that did not come from toggle_panel()."""

    def __init__(self, debug: Callable[[str], None]) -> None:
        self._debug = debug
        self._in_toggle = False

    def begin_toggle(self) -> None:
        self._in_toggle = True

    def end_toggle(self) -> None:
        self._in_toggle = False

    def on_show(self, *_args) -> None:
        if not self._in_toggle:
            self._debug("window shown")

    def on_hide(self, *_args) -> None:
        if not self._in_toggle:
            self._debug("window hidden")


def handle_event(
    event: SwipeEvent,
    recognizer: SwipeRecognizer,
    toggle_callback: Callable[[], None],
    debug: Optional[Callable[[str], None]] = None,
) -> Optional[str]:
    """Feed one event and toggle once when a pull-down commits."""
    result = recognizer.feed(event)
    if result in (PULL_DOWN_COMMITTED, CANCELLED) and debug is not None:
        debug(
            f"recognizer={result} total_udy={recognizer.total_udy:.1f} "
            f"duration={recognizer.duration_seconds:.2f}s"
        )
    if result == PULL_DOWN_COMMITTED:
        toggle_callback()
    return result


def _show_panel(window: NotchWindow) -> bool:
    window.show_panel()
    return False


def _toggle_panel(
    window: NotchWindow,
    debug: Optional[Callable[[str], None]] = None,
    visibility: Optional[VisibilityLogger] = None,
) -> bool:
    was_visible = window.get_visible()
    if visibility is not None:
        visibility.begin_toggle()
    try:
        window.toggle_panel()
    finally:
        if visibility is not None:
            visibility.end_toggle()
    if debug is not None:
        debug(
            f"toggle_panel on GTK thread was_visible={was_visible} "
            f"now_visible={window.get_visible()}"
        )
    return False


class LibinputWorker(threading.Thread):
    """Read libinput events away from the GTK main thread."""

    def __init__(
        self,
        on_event: Callable[[SwipeEvent], None],
        on_error: Callable[[str], None],
    ) -> None:
        super().__init__(name="libinput-swipe", daemon=True)
        self._on_event = on_event
        self._on_error = on_error
        self._stop_event = threading.Event()
        self._process: Optional[subprocess.Popen] = None
        self._lock = threading.Lock()

    def run(self) -> None:
        stream = None
        try:
            stream = stream_debug_events(on_process=self._remember_process)
            for event in stream:
                if self._stop_event.is_set():
                    break
                self._on_event(event)
        except FileNotFoundError:
            self._on_error(
                "libinput not found. Install it with:\n"
                "  sudo apt install libinput-tools"
            )
        except Exception as exc:
            self._on_error(f"libinput reader stopped: {exc}")
        finally:
            try:
                if stream is not None:
                    stream.close()
            finally:
                self._report_exit_status()

    def _remember_process(self, process: subprocess.Popen) -> None:
        with self._lock:
            self._process = process
        if self._stop_event.is_set():
            process.terminate()

    def stop(self) -> None:
        self._stop_event.set()
        with self._lock:
            process = self._process
        if process is not None and process.poll() is None:
            process.terminate()

    def _report_exit_status(self) -> None:
        with self._lock:
            process = self._process
        if process is None or self._stop_event.is_set():
            return
        if process.returncode is not None and process.returncode > 0:
            self._on_error(
                f"libinput stopped with status {process.returncode}. "
                f"{PERMISSION_HELP}"
            )


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = argparse.ArgumentParser(
        description="Open the notch panel with a four-finger pull-down."
    )
    parser.add_argument(
        "--debug",
        action="store_true",
        help="log recognizer results and window visibility changes to stderr",
    )
    args = parser.parse_args(argv)
    debug = DebugLog(args.debug)

    Gtk.init()
    window = NotchWindow()
    visibility = VisibilityLogger(debug)
    window.connect("show", visibility.on_show)
    window.connect("hide", visibility.on_hide)
    recognizer = SwipeRecognizer()

    def toggle_on_main_thread() -> None:
        # GLib.idle_add posts to the GTK main loop; the worker never touches
        # widgets directly.
        GLib.idle_add(_toggle_panel, window, debug, visibility)

    def on_event(event: SwipeEvent) -> None:
        handle_event(event, recognizer, toggle_on_main_thread, debug)

    def on_error(message: str) -> None:
        print(message, file=sys.stderr, flush=True)
        print(
            "Opening the panel so the terminal remains usable.",
            file=sys.stderr,
            flush=True,
        )
        GLib.idle_add(_show_panel, window)

    worker = LibinputWorker(on_event, on_error)

    def quit_app(*_args) -> bool:
        worker.stop()
        Gtk.main_quit()
        return GLib.SOURCE_REMOVE

    window.connect("destroy", quit_app)
    GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signal.SIGINT, quit_app)

    try:
        worker.start()
        Gtk.main()
    except KeyboardInterrupt:
        pass
    finally:
        worker.stop()
        worker.join(timeout=2)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
