"""Unit tests for swipe_recognizer."""

import unittest

from libinput_swipe import SwipeEvent
from swipe_recognizer import (
    CANCELLED,
    PULL_DOWN_COMMITTED,
    SwipeRecognizer,
)


def make_event(phase, dy=None, udy=None, fingers=4, timestamp=0.0):
    return SwipeEvent(
        phase=phase,
        device="event6",
        timestamp=timestamp,
        fingers=fingers,
        dx=0.0 if dy is not None else None,
        dy=dy,
        udx=0.0 if udy is not None else None,
        udy=udy,
    )


class SwipeRecognizerTests(unittest.TestCase):
    def setUp(self):
        self.recognizer = SwipeRecognizer()

    def test_long_pull_commits(self):
        self.recognizer.feed(make_event("begin"))
        self.recognizer.feed(make_event("update", dy=100.0, udy=100.0))
        self.recognizer.feed(make_event("update", dy=170.0, udy=115.0))

        self.assertEqual(
            self.recognizer.feed(make_event("end")),
            PULL_DOWN_COMMITTED,
        )
        self.assertAlmostEqual(self.recognizer.total_udy, 215.0)

    def test_short_pull_cancels(self):
        self.recognizer.feed(make_event("begin"))
        self.recognizer.feed(make_event("update", dy=1.6, udy=37.0))

        self.assertEqual(
            self.recognizer.feed(make_event("end")),
            CANCELLED,
        )
        self.assertAlmostEqual(self.recognizer.total_udy, 37.0)

    def test_three_fingers_are_ignored(self):
        self.recognizer.feed(make_event("begin", fingers=3))
        self.recognizer.feed(
            make_event("update", dy=270.0, udy=215.0, fingers=3)
        )

        self.assertIsNone(self.recognizer.feed(make_event("end", fingers=3)))

    def test_upward_swipe_is_ignored(self):
        self.recognizer.feed(make_event("begin"))
        self.recognizer.feed(make_event("update", dy=270.0, udy=-200.0))

        self.assertIsNone(self.recognizer.feed(make_event("end")))
        self.assertAlmostEqual(self.recognizer.total_udy, -200.0)

    def test_two_swipes_do_not_carry_over_total(self):
        self.recognizer.feed(make_event("begin"))
        self.recognizer.feed(make_event("update", dy=270.0, udy=215.0))
        self.assertEqual(
            self.recognizer.feed(make_event("end")),
            PULL_DOWN_COMMITTED,
        )

        self.recognizer.feed(make_event("begin"))
        self.recognizer.feed(make_event("update", dy=1.6, udy=37.0))
        self.assertEqual(
            self.recognizer.feed(make_event("end")),
            CANCELLED,
        )
        self.assertAlmostEqual(self.recognizer.total_udy, 37.0)

    def test_threshold_is_inclusive(self):
        self.recognizer.feed(make_event("begin"))
        self.recognizer.feed(make_event("update", dy=150.0, udy=120.0))

        self.assertEqual(
            self.recognizer.feed(make_event("end")),
            PULL_DOWN_COMMITTED,
        )

    def test_non_four_finger_update_abandons_gesture(self):
        self.recognizer.feed(make_event("begin"))
        self.recognizer.feed(
            make_event("update", dy=270.0, udy=215.0, fingers=3)
        )

        self.assertIsNone(self.recognizer.feed(make_event("end")))

    def test_decision_uses_udy_not_dy(self):
        self.recognizer.feed(make_event("begin", timestamp=10.0))
        self.recognizer.feed(
            make_event("update", dy=143.2, udy=98.4, timestamp=10.31)
        )

        self.assertEqual(
            self.recognizer.feed(make_event("end", timestamp=10.31)),
            CANCELLED,
        )
        self.assertAlmostEqual(self.recognizer.total_dy, 143.2)
        self.assertAlmostEqual(self.recognizer.total_udy, 98.4)
        self.assertAlmostEqual(self.recognizer.duration_seconds, 0.31)

    def test_missing_unaccelerated_values_cannot_commit(self):
        self.recognizer.feed(make_event("begin"))
        self.recognizer.feed(make_event("update", dy=270.0))

        self.assertEqual(
            self.recognizer.feed(make_event("end")),
            CANCELLED,
        )
        self.assertEqual(self.recognizer.total_udy, 0.0)

    def test_unaccelerated_total_resets_on_begin(self):
        self.recognizer.feed(make_event("begin"))
        self.recognizer.feed(make_event("update", dy=0.0, udy=215.0))
        self.recognizer.feed(make_event("end"))
        self.assertAlmostEqual(self.recognizer.total_udy, 215.0)

        self.recognizer.feed(make_event("begin"))
        self.recognizer.feed(make_event("update", dy=0.0, udy=37.0))
        self.recognizer.feed(make_event("end"))
        self.assertAlmostEqual(self.recognizer.total_udy, 37.0)


if __name__ == "__main__":
    unittest.main()
