"""Read subscription limits from the agents' existing local sign-ins."""

import concurrent.futures
import ctypes
import json
import math
import os
from pathlib import Path
import selectors
import sqlite3
import subprocess
import sys
import time
import urllib.error
import urllib.request

HOME = Path.home()
DATA = Path(os.environ.get("XDG_DATA_HOME") or HOME / ".local/share")
PI = Path(os.environ.get("PI_CODING_AGENT_DIR") or HOME / ".pi/agent").expanduser()
OPEN_CODE = DATA / "opencode"


def load(path):
    try:
        data = json.loads(path.read_text())
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError, RecursionError):
        return {}


def numeric(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def meter(label, used, reset=None):
    if not numeric(used):
        return None
    return {"label": label, "remaining": min(100, max(0, 100 - used)), "reset": reset}


def snapshot(meters=(), note=None, balance=None):
    return {"meters": [entry for entry in meters if entry], "note": note, "balance": balance}


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def get_json(url, token, headers=None):
    if not isinstance(token, str) or not token.strip():
        return {}
    request = urllib.request.Request(url, headers={
        "Authorization": "Bearer " + token.strip(),
        "Accept": "application/json",
        "User-Agent": "SwipeNotch/1.0",
        **(headers or {}),
    })
    with urllib.request.build_opener(NoRedirect()).open(request, timeout=8) as response:
        result = json.load(response)
    return result if isinstance(result, dict) else {}


def codex_usage(codex_home=None):
    environment = os.environ.copy()
    if codex_home:
        environment["CODEX_HOME"] = codex_home
    proc = subprocess.Popen(
        ["codex", "--sandbox", "read-only", "app-server"],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        env=environment,
    )
    try:
        with selectors.DefaultSelector() as selector:
            selector.register(proc.stdout, selectors.EVENT_READ)
            buffer = b""

            def send(message):
                proc.stdin.write(json.dumps(message).encode() + b"\n")
                proc.stdin.flush()

            def receive(identifier):
                nonlocal buffer
                deadline = time.monotonic() + 8
                while time.monotonic() < deadline:
                    while b"\n" in buffer:
                        line, buffer = buffer.split(b"\n", 1)
                        try:
                            message = json.loads(line)
                        except ValueError:
                            continue
                        if isinstance(message, dict) and message.get("id") == identifier:
                            return message
                    if not selector.select(max(0, deadline - time.monotonic())):
                        break
                    data = os.read(proc.stdout.fileno(), 65536)
                    if not data:
                        break
                    buffer += data
                return {}

            send({"id": 1, "method": "initialize",
                  "params": {"clientInfo": {"name": "notch-agent", "version": "1"}}})
            if not receive(1):
                return snapshot(note="Codex app server did not respond.")
            send({"method": "initialized", "params": {}})
            send({"id": 2, "method": "account/rateLimits/read"})
            message = receive(2)
    finally:
        proc.stdin.close()
        if proc.poll() is None:
            proc.terminate()
        try:
            proc.wait(timeout=1)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()
        proc.stdout.close()

    result = message.get("result") or {}
    if not result:
        error = str((message.get("error") or {}).get("message", "")).lower()
        note = "Sign in with Codex to see subscription limits." if "auth" in error else "Codex could not report limits."
        return snapshot(note=note)
    buckets = result.get("rateLimitsByLimitId") or {"codex": result.get("rateLimits") or {}}
    meters = []
    for key, bucket in sorted(buckets.items(), key=lambda item: (item[0] != "codex", item[0])):
        for kind, default in (("primary", "Session"), ("secondary", "Weekly")):
            window = bucket.get(kind) or {}
            minutes = window.get("windowDurationMins")
            label = ("Weekly" if minutes == 10080 else f"{minutes // 60}h" if minutes and minutes % 60 == 0
                     else f"{minutes}m" if minutes else default)
            if key != "codex":
                label = (bucket.get("limitName") or key) + " " + label
            meters.append(meter(label, window.get("usedPercent"), window.get("resetsAt")))
    general = buckets.get("codex") or {}
    credits = general.get("credits") or {}
    balance = None
    if credits.get("hasCredits") and not credits.get("unlimited") and credits.get("balance") is not None:
        balance = str(credits["balance"]) + " credits"
    return snapshot(meters, "No subscription windows reported." if not any(meters) else None, balance)


def claude_keychain():
    """Read a credential already accessible to this process. Never prompt."""
    security = ctypes.CDLL("/System/Library/Frameworks/Security.framework/Security")
    if security.SecKeychainSetUserInteractionAllowed(False) != 0:
        return {}
    service = b"Claude Code-credentials"
    length = ctypes.c_uint32()
    data = ctypes.c_void_p()
    status = security.SecKeychainFindGenericPassword(
        None, len(service), service, 0, None, ctypes.byref(length), ctypes.byref(data), None)
    if status != 0 or not data:
        return {}
    try:
        value = json.loads(ctypes.string_at(data, length.value))
        return value if isinstance(value, dict) else {}
    finally:
        security.SecKeychainItemFreeContent(None, data)


def claude_usage():
    if os.environ.get("ANTHROPIC_BASE_URL", "").rstrip("/") not in ("", "https://api.anthropic.com"):
        return snapshot(note="Claude uses a custom provider.")
    config = Path(os.environ.get("CLAUDE_CONFIG_DIR") or HOME / ".claude").expanduser()
    credential = load(config / ".credentials.json").get("claudeAiOauth") or {}
    if not credential and config == HOME / ".claude":
        credential = claude_keychain().get("claudeAiOauth") or {}
    token = os.environ.get("CLAUDE_CODE_OAUTH_TOKEN") or credential.get("accessToken")
    if not token:
        return snapshot(note="Sign in with Claude Code to see subscription limits.")
    try:
        result = get_json("https://api.anthropic.com/api/oauth/usage", token,
                          {"anthropic-beta": "oauth-2025-04-20"})
    except urllib.error.HTTPError as error:
        if error.code in (401, 403):
            return snapshot(note="Claude sign-in needs refreshing.")
        raise
    meters = []
    for key, label in (("five_hour", "5h"), ("seven_day", "Weekly"),
                       ("seven_day_sonnet", "Sonnet weekly"), ("seven_day_opus", "Opus weekly")):
        window = result.get(key) or {}
        meters.append(meter(label, window.get("utilization"), window.get("resets_at")))
    for window in result.get("limits") or []:
        model = ((window.get("scope") or {}).get("model") or {})
        name = model.get("display_name") or model.get("id")
        if name:
            label = name + (" weekly" if "weekly" in str(window.get("kind")) else " 5h")
            meters.append(meter(label, window.get("percent"), window.get("resets_at")))
    return snapshot(meters, "No Claude subscription windows reported." if not any(meters) else None)


def opencode_credentials():
    for variable in ("OPENCODE_GO_API_KEY", "OPENCODE_API_KEY"):
        if os.environ.get(variable):
            yield os.environ[variable], "/zen/go/v1/usage", {}
    db = OPEN_CODE / "opencode.db"
    try:
        with sqlite3.connect(db.as_uri() + "?mode=ro", uri=True, timeout=1) as connection:
            rows = connection.execute(
                "SELECT value FROM credential WHERE active = 1 "
                "AND integration_id IN ('opencode-go','opencode') ORDER BY time_updated DESC LIMIT 8"
            ).fetchall()
        for (raw,) in rows:
            entry = json.loads(raw)
            if entry.get("type") == "key" and entry.get("key"):
                yield entry["key"], "/zen/go/v1/usage", {}
            if entry.get("type") == "oauth" and entry.get("access"):
                org = (entry.get("metadata") or {}).get("orgID")
                yield entry["access"], "/inference/go/v1/usage", {"x-opencode-org-id": org} if org else {}
    except (sqlite3.Error, ValueError, AttributeError):
        pass
    for path in (OPEN_CODE / "auth.json", PI / "auth.json"):
        auth = load(path)
        for name in ("opencode-go", "opencode"):
            entry = auth.get(name)
            key = entry.get("key") if isinstance(entry, dict) else entry
            if isinstance(key, str) and key.strip() and not key.strip().startswith(("$", "!")):
                yield key, "/zen/go/v1/usage", {}


def opencode_usage():
    seen = set()
    for token, path, headers in opencode_credentials():
        identity = token, path, headers.get("x-opencode-org-id")
        if identity in seen:
            continue
        seen.add(identity)
        try:
            result = get_json("https://opencode.ai" + path, token, headers)
        except urllib.error.HTTPError as error:
            if error.code in (401, 403):
                continue
            raise
        usage = result.get("usage") or result
        meters = []
        for key, label in (("rolling", "5h"), ("weekly", "Weekly"), ("monthly", "Monthly")):
            window = usage.get(key) or result.get(key + "Usage") or {}
            used = 100 if window.get("status") == "rate-limited" else window.get("percent", window.get("usagePercent"))
            reset = window.get("resetsAt")
            seconds = window.get("resetInSec")
            if not reset and numeric(seconds) and seconds > 0:
                reset = time.time() + seconds
            meters.append(meter(label, used, reset))
        if any(meters):
            return snapshot(meters)
    return snapshot(note="OpenCode Go limits unavailable. Other OpenCode models bill through their provider.")


def guarded(collect):
    try:
        return collect()
    except (OSError, ValueError, TypeError, AttributeError, subprocess.SubprocessError):
        return snapshot(note="Usage is temporarily unavailable.")


def main():
    try:
        codex_homes = json.loads(sys.argv[1]) if len(sys.argv) > 1 else {}
        if not isinstance(codex_homes, dict):
            codex_homes = {}
    except ValueError:
        codex_homes = {}
    collectors = {"codex": codex_usage, "claude": claude_usage, "opencode": opencode_usage}
    with concurrent.futures.ThreadPoolExecutor(max_workers=min(8, 3 + len(codex_homes))) as executor:
        jobs = {name: executor.submit(guarded, collect) for name, collect in collectors.items()}
        result = {name: job.result() for name, job in jobs.items()}
        accounts = {name: executor.submit(guarded, lambda home=home: codex_usage(home))
                    for name, home in codex_homes.items() if isinstance(name, str) and isinstance(home, str)}
        result["codexAccounts"] = {name: job.result() for name, job in accounts.items()}
    result["piProvider"] = load(PI / "settings.json").get("defaultProvider")
    print(json.dumps(result, allow_nan=False))


if __name__ == "__main__":
    main()
