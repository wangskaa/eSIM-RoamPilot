#!/usr/bin/env python3
"""Physical PreToolUse safety gate enforcing eSIM-RoamPilot AGENTS.md red lines."""

from __future__ import annotations

import json
import re
import sys
from typing import Any

# 1. Real-device sensitive SIM / Telecom / Lockscreen command patterns
FORBIDDEN_COMMAND_PATTERNS: list[tuple[re.Pattern[str], str]] = [
    (
        re.compile(
            r"\badb\b[^\r\n]*(?:android\.intent\.action\.CALL\b|service\s+call\s+phone\b|cmd\s+telecom\s+(?:place-call|accept-ringing-call|end-call)\b|\bam\s+start\b[^\r\n]*\btel:)",
            re.IGNORECASE,
        ),
        "Blocked by AGENTS.md Rule 1: Real-device phone calls / USSD dialing via adb are strictly prohibited. Use in-memory Mock/Fake unit tests.",
    ),
    (
        re.compile(
            r"\badb\b[^\r\n]*(?:service\s+call\s+isms\b|android\.intent\.action\.SEND(?:TO|_MULTIPLE)\b[^\r\n]*\bsms(?:to)?:|\bsms(?:to):[^\r\n]*--es\s+sms_body\b)",
            re.IGNORECASE,
        ),
        "Blocked by AGENTS.md Rule 1: Real-device SMS sending via adb is strictly prohibited. Use in-memory Mock/Fake unit tests.",
    ),
    (
        re.compile(
            r"\badb\b[^\r\n]*(?:\bsvc\s+data\s+enable\b|\bcmd\s+phone\s+data\s+enable\b|\bsettings\s+put\s+global\s+(?:mobile_data\d*|data_roaming\d*)\s+1\b)",
            re.IGNORECASE,
        ),
        "Blocked by AGENTS.md Rule 1: Enabling cellular mobile data or data roaming on a real device is strictly prohibited.",
    ),
    (
        re.compile(
            r"\badb\b[^\r\n]*(?:\blocksettings\s+(?:clear|set-pin|set-password|set-pattern)\b|\bwm\s+dismiss-keyguard\b)",
            re.IGNORECASE,
        ),
        "Blocked by AGENTS.md Rule 1: Modifying or bypassing device lockscreen via adb is strictly prohibited.",
    ),
    (
        re.compile(
            r"\b(?:curl|wget|Invoke-RestMethod|Invoke-WebRequest|irm|iwr)\b[^\r\n]*(?:/api/v1/profiles/delete\b|/api/v1/vowifi/(?:sms|call)|/delete_confirm\b|/vowifisms\b)",
            re.IGNORECASE,
        ),
        "Blocked by AGENTS.md Rule 1: Triggering profile deletion, live calls, or live SMS against a running gateway/bot endpoint is strictly prohibited. Verify with pure in-memory unit tests.",
    ),
]


def _allow() -> dict[str, str]:
    return {"decision": "allow"}


def _deny(reason: str) -> dict[str, str]:
    return {"decision": "deny", "reason": reason}


def _collect_new_text(tool_name: str, args: dict[str, Any]) -> str:
    if tool_name == "write_file":
        return str(args.get("Content", ""))
    if tool_name == "edit_file":
        chunks: list[str] = []
        if "Replacement" in args and args["Replacement"] is not None:
            chunks.append(str(args["Replacement"]))
        for edit in args.get("Edits") or []:
            if isinstance(edit, dict) and edit.get("Replacement") is not None:
                chunks.append(str(edit["Replacement"]))
        return "\n".join(chunks)
    return ""


def _check_run_command(args: dict[str, Any]) -> dict[str, str]:
    cmd = str(args.get("CommandLine", ""))
    for pattern, reason in FORBIDDEN_COMMAND_PATTERNS:
        if pattern.search(cmd):
            return _deny(reason)
    return _allow()


def _check_file_mutation(tool_name: str, args: dict[str, Any]) -> dict[str, str]:
    raw_path = str(args.get("Path", "")).replace("\\", "/").lower()
    new_text = _collect_new_text(tool_name, args)

    if raw_path.endswith("lib/plugins/build_plugin_registry.dart"):
        return _deny(
            "Blocked by AGENTS.md Rule 3: lib/plugins/build_plugin_registry.dart is generated. Run `dart run scripts/generate_plugin_registry.dart` instead of hand-editing."
        )

    if raw_path.endswith("rust/cargo.toml"):
        if re.search(r'panic\s*=\s*"abort"', new_text):
            return _deny(
                'Blocked by AGENTS.md Rule 3: Setting `panic = "abort"` in rust/Cargo.toml crashes the host app across FFI boundaries. Keep `panic = "unwind"`.'
            )
        if re.search(r'\bjni\s*=\s*(?!"=0\.21\.1")', new_text):
            return _deny(
                'Blocked by AGENTS.md Rule 3: `jni` crate in rust/Cargo.toml must stay pinned to `"=0.21.1"` for QrtrUserService JNI compatibility.'
            )
        if re.search(r'\bflutter_rust_bridge\s*=\s*(?!"=2\.13\.0")', new_text):
            return _deny(
                'Blocked by AGENTS.md Rule 3: `flutter_rust_bridge` in rust/Cargo.toml must stay pinned to `"=2.13.0"`.'
            )

    if raw_path.endswith("androidmanifest.xml"):
        if re.search(r'extractNativeLibs\s*=\s*"false"', new_text):
            return _deny(
                'Blocked by AGENTS.md Rule 5: `android:extractNativeLibs="false"` overrides legacy JNI compression and bloats APK size (~28.6 MB -> ~65 MB).'
            )

    if raw_path.endswith("wrangler.jsonc"):
        if re.search(r'"keep_vars"\s*:\s*false', new_text):
            return _deny(
                'Blocked by AGENTS.md Rule 4: `wrangler.jsonc` must keep `"keep_vars": true` to protect dual-project production environment variables.'
            )
        if tool_name == "write_file" and not re.search(
            r'"keep_vars"\s*:\s*true', new_text
        ):
            return _deny(
                'Blocked by AGENTS.md Rule 4: Overwriting `wrangler.jsonc` must preserve `"keep_vars": true`.'
            )

    if raw_path.endswith("pubspec.yaml"):
        m = re.search(r"device_info_plus\s*:\s*\^?(\d+)\.(\d+)\.(\d+)", new_text)
        if m and (int(m.group(1)), int(m.group(2)), int(m.group(3))) > (12, 3, 0):
            return _deny(
                "Blocked by AGENTS.md Rule 5: `device_info_plus` must stay at `12.3.0` (12.4.0+ breaks macOS-15 iOS VoWiFi CI runners)."
            )

    if (
        "/omapi" in raw_path
        or raw_path.endswith(".kt")
        and "omapi" in raw_path.rsplit("/", 1)[-1]
    ):
        if re.search(r"\.\s*(?:closeChannels|closeSessions)\s*\(", new_text):
            return _deny(
                "Blocked by AGENTS.md Rule 3: Batch `Session.closeChannels()` / `Reader.closeSessions()` causes vendor SE deadlocks. Use `OmapiCleanupCoordinator` per-channel close."
            )

    return _allow()


def main() -> int:
    raw = sys.stdin.read()
    if not raw.strip():
        sys.stdout.write(json.dumps(_allow()))
        return 0
    try:
        payload = json.loads(raw)
    except json.JSONDecodeError:
        sys.stdout.write(json.dumps(_allow()))
        return 0

    tool_call = payload.get("toolCall") or {}
    tool_name = str(tool_call.get("name", ""))
    args = tool_call.get("args") or {}

    if tool_name == "run_command":
        verdict = _check_run_command(args)
    elif tool_name in ("edit_file", "write_file"):
        verdict = _check_file_mutation(tool_name, args)
    else:
        verdict = _allow()

    sys.stdout.write(json.dumps(verdict))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
