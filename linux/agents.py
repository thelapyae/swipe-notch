"""Detect installed AI agent command-line tools."""

from __future__ import annotations

import os
from typing import Optional

HOME_BIN_DIRS = (
    ".local/bin",
    ".opencode/bin",
    ".bun/bin",
    ".npm-global/bin",
    ".cargo/bin",
)
SYSTEM_BIN_DIR = "/usr/local/bin"

# Display name -> executable name, in the order the UI should use.
AGENTS: tuple[tuple[str, str], ...] = (
    ("Codex", "codex"),
    ("Claude Code", "claude"),
    ("OpenCode", "opencode"),
    ("Pi", "pi"),
    ("GitHub Copilot", "copilot"),
    ("Cursor", "cursor-agent"),
    ("Gemini CLI", "gemini"),
    ("Antigravity", "agy"),
    ("Cline", "cline"),
    ("Kiro", "kiro-cli"),
    ("Amp", "amp"),
)


def _is_executable_file(path: str) -> bool:
    return os.path.isfile(path) and os.access(path, os.X_OK)


def _search_directories(
    path: str,
    home: str,
    system_bin: str,
) -> list[str]:
    directories = [entry for entry in path.split(os.pathsep) if entry]
    directories.extend(os.path.join(home, relative) for relative in HOME_BIN_DIRS)
    directories.append(system_bin)

    unique: list[str] = []
    seen: set[str] = set()
    for directory in directories:
        key = os.path.abspath(directory)
        if key not in seen:
            seen.add(key)
            unique.append(directory)
    return unique


def _find_executable(executable: str, directories: list[str]) -> Optional[str]:
    for directory in directories:
        candidate = os.path.join(directory, executable)
        if _is_executable_file(candidate):
            return candidate
    return None


def _find_cursor(directories: list[str]) -> Optional[str]:
    direct = _find_executable("cursor-agent", directories)
    if direct is not None:
        return direct

    # Some installs expose Cursor only as a bare ``agent`` symlink. It counts
    # only when the link actually resolves to an executable named cursor-agent.
    for directory in directories:
        candidate = os.path.join(directory, "agent")
        if not _is_executable_file(candidate):
            continue
        if os.path.basename(os.path.realpath(candidate)) == "cursor-agent":
            return candidate
    return None


def detect_agents(
    path: str,
    *,
    home: Optional[str] = None,
    system_bin: str = SYSTEM_BIN_DIR,
) -> list[tuple[str, str]]:
    """Return installed agents as ``(display_name, executable_path)``.

    ``path`` is the colon-separated PATH value to search. ``home`` and
    ``system_bin`` are injectable so tests can use temporary directories.
    """
    home = os.path.expanduser("~") if home is None else os.path.expanduser(home)
    directories = _search_directories(path, home, system_bin)

    found: list[tuple[str, str]] = []
    for name, executable in AGENTS:
        if executable == "cursor-agent":
            location = _find_cursor(directories)
        else:
            location = _find_executable(executable, directories)
        if location is not None:
            found.append((name, location))
    return found
