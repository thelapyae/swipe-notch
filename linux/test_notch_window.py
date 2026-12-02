"""Unit tests for notch_window's pure logic."""

import unittest

from notch_window import (
    SessionSpec,
    build_session_specs,
    key_action,
    should_auto_respawn,
    top_center_x,
)
from gi.repository import Gdk


class BuildSessionSpecsTests(unittest.TestCase):
    def test_installed_agents_become_sessions_in_order(self):
        specs = build_session_specs(
            [
                ("Codex", "/opt/bin/codex"),
                ("Claude Code", "/opt/bin/claude"),
            ],
            "/bin/bash",
        )

        self.assertEqual(
            specs,
            [
                SessionSpec("Codex", ("/opt/bin/codex",)),
                SessionSpec("Claude Code", ("/opt/bin/claude",)),
            ],
        )

    def test_no_agents_falls_back_to_shell(self):
        specs = build_session_specs([], "/bin/zsh")

        self.assertEqual(specs, [SessionSpec("Shell", ("/bin/zsh",))])


class ShouldAutoRespawnTests(unittest.TestCase):
    def test_exit_within_threshold_does_not_auto_respawn(self):
        self.assertFalse(should_auto_respawn(10.0, 12.9, 3.0))

    def test_exit_at_threshold_does_not_auto_respawn(self):
        self.assertFalse(should_auto_respawn(10.0, 13.0, 3.0))

    def test_exit_after_threshold_auto_respawns(self):
        self.assertTrue(should_auto_respawn(10.0, 13.1, 3.0))

    def test_exit_before_spawn_does_not_auto_respawn(self):
        self.assertFalse(should_auto_respawn(10.0, 9.0, 3.0))


CONTROL_SHIFT = (
    Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.SHIFT_MASK
)


class KeyActionTests(unittest.TestCase):
    def test_ctrl_shift_c_copies(self):
        self.assertEqual(key_action(Gdk.KEY_c, CONTROL_SHIFT), "copy")

    def test_ctrl_shift_uppercase_c_copies(self):
        self.assertEqual(key_action(Gdk.KEY_C, CONTROL_SHIFT), "copy")

    def test_ctrl_shift_v_pastes(self):
        self.assertEqual(key_action(Gdk.KEY_v, CONTROL_SHIFT), "paste")

    def test_ctrl_shift_w_hides(self):
        self.assertEqual(key_action(Gdk.KEY_w, CONTROL_SHIFT), "hide")

    def test_shift_insert_pastes(self):
        self.assertEqual(
            key_action(Gdk.KEY_Insert, Gdk.ModifierType.SHIFT_MASK),
            "paste",
        )

    def test_ctrl_insert_copies(self):
        self.assertEqual(
            key_action(Gdk.KEY_Insert, Gdk.ModifierType.CONTROL_MASK),
            "copy",
        )

    def test_caps_lock_does_not_block_shortcuts(self):
        state = CONTROL_SHIFT | Gdk.ModifierType.LOCK_MASK
        self.assertEqual(key_action(Gdk.KEY_c, state), "copy")

    def test_escape_has_no_action(self):
        self.assertIsNone(key_action(Gdk.KEY_Escape, 0))

    def test_plain_key_has_no_action(self):
        self.assertIsNone(key_action(Gdk.KEY_c, 0))

    def test_other_ctrl_shift_key_has_no_action(self):
        self.assertIsNone(key_action(Gdk.KEY_x, CONTROL_SHIFT))


class TopCenterXTests(unittest.TestCase):
    def test_centers_window(self):
        self.assertEqual(top_center_x(1920, 800), 560)

    def test_odd_remainder_rounds_down(self):
        self.assertEqual(top_center_x(1366, 800), 283)

    def test_exact_fit_uses_zero(self):
        self.assertEqual(top_center_x(800, 800), 0)

    def test_window_wider_than_screen_is_clamped(self):
        self.assertEqual(top_center_x(600, 800), 0)


if __name__ == "__main__":
    unittest.main()
