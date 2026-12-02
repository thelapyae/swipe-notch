#!/usr/bin/env python3
"""Live demo: print PULL DOWN when a four-finger pull-down commits."""

import sys

from libinput_swipe import stream_debug_events
from swipe_recognizer import CANCELLED, PULL_DOWN_COMMITTED, SwipeRecognizer


def format_result(label: str, recognizer: SwipeRecognizer) -> str:
    return (
        f"{label} (dy={recognizer.total_dy:.1f} "
        f"udy={recognizer.total_udy:.1f} "
        f"secs={recognizer.duration_seconds:.2f})"
    )


def main() -> int:
    recognizer = SwipeRecognizer()

    try:
        for event in stream_debug_events():
            result = recognizer.feed(event)
            if result == PULL_DOWN_COMMITTED:
                print(format_result("PULL DOWN", recognizer), flush=True)
            elif result == CANCELLED:
                print(format_result("cancelled", recognizer), flush=True)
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
