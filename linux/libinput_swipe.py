#!/usr/bin/env python3
"""Read swipe gestures from ``libinput debug-events`` and print them.

Run with permission to read input devices, for example::

    sudo python3 libinput_swipe.py

Only swipe events are printed; every other libinput line is ignored.
"""

from __future__ import annotations

import re
import shutil
import subprocess
import sys
from dataclasses import dataclass
from functools import lru_cache
from typing import Callable, Iterable, Iterator, Optional, Sequence

SWIPE_RE = re.compile(
    r"^\s*[-+]?(?P<device>event\d+)\s+"
    r"GESTURE_SWIPE_(?P<phase>BEGIN|UPDATE|END)\s+"
    r"\+(?P<timestamp>\d+(?:\.\d+)?)s\s+"
    r"(?P<fingers>\d+)"
    r"(?:\s+(?P<dx>-?\d+(?:\.\d+)?)/(?P<dy>-?\d+(?:\.\d+)?))?"
    r"(?:\s+\(\s*(?P<udx>-?\d+(?:\.\d+)?)/(?P<udy>-?\d+(?:\.\d+)?)"
    r"\s+unaccelerated\s*\))?"
)


@dataclass(frozen=True)
class SwipeEvent:
    """One parsed swipe gesture event."""

    phase: str
    device: str
    timestamp: float
    fingers: int
    dx: Optional[float] = None
    dy: Optional[float] = None
    udx: Optional[float] = None
    udy: Optional[float] = None

    def __str__(self) -> str:
        movement = ""
        if self.dx is not None and self.dy is not None:
            movement = f" dx={self.dx:+.2f} dy={self.dy:+.2f}"
        return (
            f"+{self.timestamp:.3f}s {self.device} "
            f"{self.phase.upper():<6} fingers={self.fingers}{movement}"
        )


def parse_line(line: str) -> Optional[SwipeEvent]:
    """Return a SwipeEvent for a libinput swipe line, otherwise None."""
    match = SWIPE_RE.match(line)
    if match is None:
        return None

    fields = match.groupdict()
    return SwipeEvent(
        phase=fields["phase"].lower(),
        device=fields["device"],
        timestamp=float(fields["timestamp"]),
        fingers=int(fields["fingers"]),
        dx=float(fields["dx"]) if fields["dx"] is not None else None,
        dy=float(fields["dy"]) if fields["dy"] is not None else None,
        udx=float(fields["udx"]) if fields["udx"] is not None else None,
        udy=float(fields["udy"]) if fields["udy"] is not None else None,
    )


def iter_events(lines: Iterable[str]) -> Iterator[SwipeEvent]:
    """Yield only the swipe events found in an iterable of lines."""
    for line in lines:
        event = parse_line(line)
        if event is not None:
            yield event


def build_debug_events_command(stdbuf_path: Optional[str]) -> list[str]:
    """Build the libinput command, using stdbuf when it is available."""
    if stdbuf_path:
        return [stdbuf_path, "-oL", "libinput", "debug-events"]
    return ["libinput", "debug-events"]


@lru_cache(maxsize=1)
def _warn_missing_stdbuf() -> None:
    print(
        "stdbuf not found; libinput output may be block-buffered, so "
        "gesture events may arrive late.",
        file=sys.stderr,
        flush=True,
    )


def stream_debug_events(
    command: Optional[Sequence[str]] = None,
    on_process: Optional[Callable[[subprocess.Popen], None]] = None,
) -> Iterator[SwipeEvent]:
    """Run libinput and yield swipe events until the process stops.

    If ``command`` is omitted, ``stdbuf -oL`` is used when available so
    libinput line-buffers its output through the pipe.

    ``on_process`` receives the Popen object so callers can stop the
    subprocess from another thread.
    """
    if command is None:
        if shutil.which("libinput") is None:
            raise FileNotFoundError("libinput")

        stdbuf = shutil.which("stdbuf")
        command = build_debug_events_command(stdbuf)
        if stdbuf is None:
            _warn_missing_stdbuf()

    process = subprocess.Popen(
        command,
        stdout=subprocess.PIPE,
        text=True,
        bufsize=1,
    )
    assert process.stdout is not None

    try:
        if on_process is not None:
            on_process(process)
        yield from iter_events(process.stdout)
    finally:
        if process.poll() is None:
            process.terminate()
        try:
            process.wait(timeout=2)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
        if process.stdout is not None:
            process.stdout.close()


def main() -> int:
    """Stream and print swipe events until interrupted."""
    try:
        for event in stream_debug_events():
            print(event, flush=True)
    except FileNotFoundError:
        print(
            "libinput not found. Install it with your package manager "
            "(for example: sudo apt install libinput-tools).",
            file=sys.stderr,
        )
        return 1
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
