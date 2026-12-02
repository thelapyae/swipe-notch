"""Unit tests for the libinput-to-panel event wiring."""

import unittest

from libinput_swipe import SwipeEvent
from swipe_notch_app import VisibilityLogger, _toggle_panel, handle_event
from swipe_recognizer import CANCELLED, PULL_DOWN_COMMITTED, SwipeRecognizer


def make_event(phase, dy=None, udy=None, timestamp=0.0):
    return SwipeEvent(
        phase=phase,
        device="event6",
        timestamp=timestamp,
        fingers=4,
        dx=0.0 if dy is not None else None,
        dy=dy,
        udx=0.0 if udy is not None else None,
        udy=udy,
    )


class HandleEventTests(unittest.TestCase):
    def test_commit_calls_toggle_once(self):
        toggles = []
        recognizer = SwipeRecognizer()
        events = [
            make_event("begin"),
            make_event("update", dy=270.0, udy=215.0),
            make_event("end"),
        ]

        results = [
            handle_event(event, recognizer, lambda: toggles.append(True))
            for event in events
        ]

        self.assertEqual(toggles, [True])
        self.assertEqual(results[:2], [None, None])
        self.assertEqual(results[-1], PULL_DOWN_COMMITTED)

    def test_cancelled_does_not_call_toggle(self):
        toggles = []
        recognizer = SwipeRecognizer()
        events = [
            make_event("begin"),
            make_event("update", dy=1.6, udy=37.0),
            make_event("end"),
        ]

        results = [
            handle_event(event, recognizer, lambda: toggles.append(True))
            for event in events
        ]

        self.assertEqual(toggles, [])
        self.assertEqual(results, [None, None, CANCELLED])

    def test_commit_debug_reports_total_udy_and_duration(self):
        messages = []
        recognizer = SwipeRecognizer()
        events = [
            make_event("begin", timestamp=1.0),
            make_event("update", dy=270.0, udy=215.0, timestamp=1.31),
            make_event("end", timestamp=1.31),
        ]

        for event in events:
            handle_event(event, recognizer, lambda: None, messages.append)

        self.assertEqual(len(messages), 1)
        self.assertIn("pull down committed", messages[0])
        self.assertIn("total_udy=215.0", messages[0])
        self.assertIn("duration=0.31s", messages[0])

    def test_cancel_debug_reports_total_udy_and_duration(self):
        messages = []
        recognizer = SwipeRecognizer()
        events = [
            make_event("begin", timestamp=2.0),
            make_event("update", dy=1.6, udy=37.0, timestamp=2.5),
            make_event("end", timestamp=2.5),
        ]

        for event in events:
            handle_event(event, recognizer, lambda: None, messages.append)

        self.assertEqual(len(messages), 1)
        self.assertIn("cancelled", messages[0])
        self.assertIn("total_udy=37.0", messages[0])
        self.assertIn("duration=0.50s", messages[0])


class FakeWindow:
    def __init__(self):
        self.visible = False

    def get_visible(self):
        return self.visible

    def toggle_panel(self):
        self.visible = not self.visible


class TogglePanelTests(unittest.TestCase):
    def test_debug_reports_visibility_before_toggle(self):
        messages = []
        window = FakeWindow()

        _toggle_panel(window, messages.append)

        self.assertEqual(window.visible, True)
        self.assertEqual(len(messages), 1)
        self.assertIn("was_visible=False", messages[0])
        self.assertIn("now_visible=True", messages[0])


class VisibilityLoggerTests(unittest.TestCase):
    def test_toggle_suppresses_show_and_hide_logs(self):
        messages = []
        logger = VisibilityLogger(messages.append)

        logger.begin_toggle()
        logger.on_show()
        logger.on_hide()
        logger.end_toggle()
        logger.on_show()

        self.assertEqual(messages, ["window shown"])


if __name__ == "__main__":
    unittest.main()
