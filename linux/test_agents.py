"""Unit tests for AI agent CLI detection."""

import tempfile
import unittest
from pathlib import Path

from agents import detect_agents

AGENT_NAMES = [
    "Codex",
    "Claude Code",
    "OpenCode",
    "Pi",
    "GitHub Copilot",
    "Cursor",
    "Gemini CLI",
    "Antigravity",
    "Cline",
    "Kiro",
    "Amp",
]


def make_executable(path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("#!/bin/sh\n")
    path.chmod(0o755)


class DetectAgentsTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name)
        self.home = self.root / "home"
        self.system_bin = self.root / "system-bin"
        self.path_dir = self.root / "path-bin"
        self.home.mkdir()
        self.system_bin.mkdir()
        self.path_dir.mkdir()

    def detect(self, path=None):
        return detect_agents(
            str(self.path_dir if path is None else path),
            home=str(self.home),
            system_bin=str(self.system_bin),
        )

    def test_returns_agents_in_required_order(self):
        for executable in [
            "codex",
            "claude",
            "opencode",
            "pi",
            "copilot",
            "cursor-agent",
            "gemini",
            "agy",
            "cline",
            "kiro-cli",
            "amp",
        ]:
            make_executable(self.path_dir / executable)

        result = self.detect()

        self.assertEqual([name for name, _ in result], AGENT_NAMES)

    def test_ignores_non_executable_files_and_directories(self):
        (self.path_dir / "codex").write_text("not executable\n")
        (self.path_dir / "claude").mkdir()
        make_executable(self.path_dir / "opencode")

        result = self.detect()

        self.assertEqual(result, [("OpenCode", str(self.path_dir / "opencode"))])

    def test_searches_home_bin_directories_and_system_bin(self):
        locations = {
            ".local/bin": "codex",
            ".opencode/bin": "opencode",
            ".bun/bin": "pi",
            ".npm-global/bin": "copilot",
            ".cargo/bin": "gemini",
        }
        for directory, executable in locations.items():
            make_executable(self.home / directory / executable)
        make_executable(self.system_bin / "agy")
        make_executable(self.home / ".local/bin/claude")
        make_executable(self.home / ".local/bin/cline")
        make_executable(self.home / ".local/bin/kiro-cli")
        make_executable(self.home / ".local/bin/amp")
        make_executable(self.home / ".local/bin/cursor-agent")

        result = self.detect(path="")

        self.assertEqual([name for name, _ in result], AGENT_NAMES)

    def test_path_is_searched_before_home_directories(self):
        make_executable(self.path_dir / "codex")
        make_executable(self.home / ".local/bin/codex")

        result = self.detect()

        self.assertEqual(result[0], ("Codex", str(self.path_dir / "codex")))

    def test_cursor_agent_direct_executable_counts(self):
        make_executable(self.path_dir / "cursor-agent")

        result = self.detect()

        self.assertEqual(result, [("Cursor", str(self.path_dir / "cursor-agent"))])

    def test_bare_agent_regular_file_is_ignored(self):
        make_executable(self.path_dir / "agent")

        result = self.detect()

        self.assertEqual(result, [])

    def test_bare_agent_symlink_to_cursor_agent_counts(self):
        target_dir = self.root / "target"
        make_executable(target_dir / "cursor-agent")
        link = self.path_dir / "agent"
        link.symlink_to(target_dir / "cursor-agent")

        result = self.detect()

        self.assertEqual(result, [("Cursor", str(link))])

    def test_bare_agent_symlink_to_other_name_is_ignored(self):
        target_dir = self.root / "target"
        make_executable(target_dir / "other-agent")
        link = self.path_dir / "agent"
        link.symlink_to(target_dir / "other-agent")

        result = self.detect()

        self.assertEqual(result, [])


if __name__ == "__main__":
    unittest.main()
