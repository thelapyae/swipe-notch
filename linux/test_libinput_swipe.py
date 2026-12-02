"""Unit tests for libinput_swipe."""

import sys
import unittest

from libinput_swipe import (
    build_debug_events_command,
    iter_events,
    parse_line,
    stream_debug_events,
)

# The exact lines from the task description.
EXACT_LINE = " event6 GESTURE_SWIPE_UPDATE +3.007s 4  3.28/38.50 (...)"
EXACT_BEGIN_LINE = "-event6   GESTURE_SWIPE_BEGIN     +0.106s\t4"

SAMPLE_LINES = [
    " event6  GESTURE_SWIPE_BEGIN    +3.001s\t 4",
    " event6  GESTURE_SWIPE_UPDATE   +3.007s\t 4\t  3.28/38.50 ( 3.28/38.50 unaccelerated)",
    " event6  GESTURE_SWIPE_UPDATE   +3.010s\t 4\t -1.50/0.25 ( -1.50/0.25 unaccelerated)",
    " event6  GESTURE_SWIPE_END      +3.120s\t 4",
]


class ParseLineTests(unittest.TestCase):
    def test_begin_has_fingers_but_no_deltas(self):
        event = parse_line(SAMPLE_LINES[0])

        self.assertIsNotNone(event)
        self.assertEqual(event.phase, "begin")
        self.assertEqual(event.device, "event6")
        self.assertEqual(event.fingers, 4)
        self.assertIsNone(event.dx)
        self.assertIsNone(event.dy)
        self.assertIsNone(event.udx)
        self.assertIsNone(event.udy)

    def test_update_parses_positive_deltas(self):
        event = parse_line(SAMPLE_LINES[1])

        self.assertIsNotNone(event)
        self.assertEqual(event.phase, "update")
        self.assertEqual(event.fingers, 4)
        self.assertAlmostEqual(event.dx, 3.28)
        self.assertAlmostEqual(event.dy, 38.50)
        self.assertAlmostEqual(event.udx, 3.28)
        self.assertAlmostEqual(event.udy, 38.50)

    def test_update_parses_negative_deltas(self):
        event = parse_line(SAMPLE_LINES[2])

        self.assertIsNotNone(event)
        self.assertAlmostEqual(event.dx, -1.50)
        self.assertAlmostEqual(event.dy, 0.25)
        self.assertAlmostEqual(event.udx, -1.50)
        self.assertAlmostEqual(event.udy, 0.25)

    def test_update_keeps_accelerated_and_unaccelerated_values_apart(self):
        line = (
            " event6  GESTURE_SWIPE_UPDATE   +3.007s\t 4\t  3.28/38.50 "
            "( 1.76/20.65 unaccelerated)"
        )
        event = parse_line(line)

        self.assertIsNotNone(event)
        self.assertAlmostEqual(event.dx, 3.28)
        self.assertAlmostEqual(event.dy, 38.50)
        self.assertAlmostEqual(event.udx, 1.76)
        self.assertAlmostEqual(event.udy, 20.65)

    def test_unaccelerated_values_are_none_when_absent(self):
        event = parse_line(
            " event6  GESTURE_SWIPE_UPDATE   +3.007s\t 4\t  3.28/38.50"
        )

        self.assertIsNotNone(event)
        self.assertIsNone(event.udx)
        self.assertIsNone(event.udy)

    def test_end_has_fingers_but_no_deltas(self):
        event = parse_line(SAMPLE_LINES[3])

        self.assertIsNotNone(event)
        self.assertEqual(event.phase, "end")
        self.assertEqual(event.fingers, 4)
        self.assertIsNone(event.dx)
        self.assertIsNone(event.dy)
        self.assertIsNone(event.udx)
        self.assertIsNone(event.udy)

    def test_exact_sample_line_is_parsed(self):
        event = parse_line(EXACT_LINE)

        self.assertIsNotNone(event)
        self.assertEqual(event.phase, "update")
        self.assertEqual(event.timestamp, 3.007)
        self.assertEqual(event.fingers, 4)
        self.assertAlmostEqual(event.dx, 3.28)
        self.assertAlmostEqual(event.dy, 38.50)
        self.assertIsNone(event.udx)
        self.assertIsNone(event.udy)

    def test_real_dash_prefixed_begin_line_is_parsed(self):
        event = parse_line(EXACT_BEGIN_LINE)

        self.assertIsNotNone(event)
        self.assertEqual(event.phase, "begin")
        self.assertEqual(event.device, "event6")
        self.assertEqual(event.timestamp, 0.106)
        self.assertEqual(event.fingers, 4)
        self.assertIsNone(event.dx)
        self.assertIsNone(event.dy)

    def test_real_update_line_parses_with_any_device_prefix(self):
        body = EXACT_LINE.lstrip()

        for prefix in ("", " ", "-", "+"):
            with self.subTest(prefix=prefix):
                event = parse_line(prefix + body)

                self.assertIsNotNone(event)
                self.assertEqual(event.phase, "update")
                self.assertEqual(event.device, "event6")
                self.assertEqual(event.timestamp, 3.007)
                self.assertEqual(event.fingers, 4)
                self.assertAlmostEqual(event.dx, 3.28)
                self.assertAlmostEqual(event.dy, 38.50)

    def test_other_events_are_ignored(self):
        ignored = [
            " event6  POINTER_MOTION          +3.000s\t  1.00/  2.00 ( 1.00/ 2.00)",
            " event6  DEVICE_ADDED            SynPS/2 Synaptics TouchPad",
            "GESTURE_SWIPE_UPDATE +3.007s 4 3.28/38.50",
            "",
        ]

        for line in ignored:
            with self.subTest(line=line):
                self.assertIsNone(parse_line(line))

    def test_any_finger_count_is_parsed(self):
        event = parse_line(" event6  GESTURE_SWIPE_END       +3.120s\t 3")

        self.assertIsNotNone(event)
        self.assertEqual(event.fingers, 3)

    def test_malformed_swipe_line_is_ignored(self):
        self.assertIsNone(parse_line(" event6 GESTURE_SWIPE_UPDATE +3.007s"))
        self.assertIsNone(parse_line(" event6 GESTURE_SWIPE_UPDATE"))

    def test_string_representation(self):
        event = parse_line(SAMPLE_LINES[1])

        self.assertEqual(
            str(event),
            "+3.007s event6 UPDATE fingers=4 dx=+3.28 dy=+38.50",
        )


class IterEventsTests(unittest.TestCase):
    def test_filters_and_preserves_order(self):
        lines = [
            " event6  DEVICE_ADDED            SynPS/2 Synaptics TouchPad",
            *SAMPLE_LINES,
            " event6  POINTER_MOTION          +3.200s\t  1.00/  2.00",
        ]

        events = list(iter_events(lines))

        self.assertEqual(
            [event.phase for event in events],
            ["begin", "update", "update", "end"],
        )
        self.assertEqual([event.fingers for event in events], [4, 4, 4, 4])


class BuildDebugEventsCommandTests(unittest.TestCase):
    def test_uses_stdbuf_line_buffering_when_available(self):
        command = build_debug_events_command("/usr/bin/stdbuf")

        self.assertEqual(
            command,
            ["/usr/bin/stdbuf", "-oL", "libinput", "debug-events"],
        )

    def test_falls_back_to_plain_libinput_without_stdbuf(self):
        command = build_debug_events_command(None)

        self.assertEqual(command, ["libinput", "debug-events"])


class StreamDebugEventsTests(unittest.TestCase):
    def test_reads_events_from_a_subprocess(self):
        code = "; ".join(f"print({line!r})" for line in SAMPLE_LINES)

        events = list(stream_debug_events((sys.executable, "-c", code)))

        self.assertEqual(
            [event.phase for event in events],
            ["begin", "update", "update", "end"],
        )


if __name__ == "__main__":
    unittest.main()
