"""Turn four-finger libinput swipe events into pull-down decisions."""

from __future__ import annotations

from typing import Optional

from libinput_swipe import SwipeEvent

# Commit on unaccelerated vertical distance. Reference values:
# a long pull totals about 215, a short one about 37.
THRESHOLD_UDY = 120.0

PULL_DOWN_COMMITTED = "pull down committed"
CANCELLED = "cancelled"


class SwipeRecognizer:
    """Accumulate vertical swipe movement and decide when a pull commits."""

    def __init__(self, threshold_udy: float = THRESHOLD_UDY) -> None:
        self.threshold_udy = threshold_udy
        self._total_dy = 0.0
        self._total_udy = 0.0
        self._begin_timestamp = 0.0
        self._duration_seconds = 0.0
        self._tracking = False

    @property
    def total_dy(self) -> float:
        """Accelerated vertical distance; tracked for display only."""
        return self._total_dy

    @property
    def total_udy(self) -> float:
        """Unaccelerated vertical distance used for the commit decision."""
        return self._total_udy

    @property
    def duration_seconds(self) -> float:
        """Elapsed time from begin to the last end, for display."""
        return self._duration_seconds

    def feed(self, event: SwipeEvent) -> Optional[str]:
        """Process one event and return a result only when a gesture ends."""
        if event.phase == "begin":
            self._tracking = event.fingers == 4
            self._total_dy = 0.0
            self._total_udy = 0.0
            self._begin_timestamp = event.timestamp
            self._duration_seconds = 0.0
            return None

        if not self._tracking:
            return None

        if event.fingers != 4:
            self._tracking = False
            self._total_dy = 0.0
            self._total_udy = 0.0
            self._begin_timestamp = 0.0
            self._duration_seconds = 0.0
            return None

        if event.phase == "update":
            if event.dy is not None:
                self._total_dy += event.dy
            if event.udy is not None:
                self._total_udy += event.udy
            return None

        if event.phase == "end":
            self._tracking = False
            self._duration_seconds = event.timestamp - self._begin_timestamp
            if self._total_udy < 0:
                return None
            if self._total_udy >= self.threshold_udy:
                return PULL_DOWN_COMMITTED
            return CANCELLED

        return None
