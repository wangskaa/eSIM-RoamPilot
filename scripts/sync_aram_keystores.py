#!/usr/bin/env python3
"""Sync and cryptographically validate the 3 public community ARA-M keystores.

Solves both reliability and freshness for multi-cert OMAPI signing:
1. `--ci-prepare` (used by GitHub Actions release signing):
   - Attempts to fetch the latest upstream `.jks` via authenticated GitHub REST API
     (bypassing raw.githubusercontent.com anonymous Fastly 503 throttling), then
     raw.githubusercontent.com with retries.
   - Validates binary format (JKS / PKCS12), single-entry alias, and pinned ARA-M
     X.509 certificate fingerprints (allowing container re-packaging automatically
     while blocking unverified supply-chain key tampering).
   - If upstream is unreachable (503 / timeout) or fails validation, seamlessly
     falls back to the tracked repository `.jks` snapshot and validates it offline.
2. Local / maintenance sync (`python scripts/sync_aram_keystores.py [--check] [--accept-key-rotation]`):
   - Checks upstream repositories for updates, prints validity dates and digests,
     and updates both `android/app/*.jks` and `android/app/aram_keystores.json`
     in one step.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_MANIFEST = ROOT / "android" / "app" / "aram_keystores.json"
HEX40_RE = re.compile(r"^[0-9a-f]{40}$")
HEX64_RE = re.compile(r"^[0-9a-f]{64}$")
MIN_KEYSTORE_BYTES = 32
MAX_KEYSTORE_BYTES = 65536


class KeystoreValidationError(RuntimeError):
    """Raised when a keystore binary or its X.509 certificate fails validation."""


def resolve_keytool() -> str:
    found = shutil.which("keytool")
    if found:
        return found
    java_home = os.environ.get("JAVA_HOME", "").strip()
    if java_home:
        exe = "keytool.exe" if os.name == "nt" else "keytool"
        candidate = Path(java_home) / "bin" / exe
        if candidate.is_file():
            return str(candidate)
    if os.name == "nt":
        win_candidates = [Path(r"E:\dev\jdk17\bin\keytool.exe")]
        adoptium_root = Path(r"C:\Program Files\Eclipse Adoptium")
        if adoptium_root.is_dir():
            for child in sorted(adoptium_root.glob("jdk-17*"), reverse=True):
                win_candidates.append(child / "bin" / "keytool.exe")
        for cand in win_candidates:
            if cand.is_file():
                return str(cand)
    raise RuntimeError("keytool executable not found in PATH or JAVA_HOME")


def normalize_hex(value: str) -> str:
    return value.strip().replace(":", "").lower()


def validate_keystore_header(data: bytes, label: str) -> str:
    if not (MIN_KEYSTORE_BYTES <= len(data) <= MAX_KEYSTORE_BYTES):
        raise KeystoreValidationError(
            f"Invalid keystore size for {label}: {len(data)} bytes"
        )
    is_jks = data[:4] == b"\xfe\xed\xfe\xed"
    is_pkcs12 = data[0] == 0x30
    if not (is_jks or is_pkcs12):
        raise KeystoreValidationError(f"Unexpected keystore magic header in {label}")
    return hashlib.sha256(data).hexdigest()


def inspect_keystore_certificate(
    keystore_path: Path,
    storepass: str,
    alias: str,
    keytool_bin: str | None = None,
) -> dict[str, str]:
    keytool = keytool_bin or resolve_keytool()
    data = keystore_path.read_bytes()
    file_sha256 = validate_keystore_header(data, str(keystore_path))

    base_cmd = [
        keytool,
        "-J-Duser.language=en",
        "-J-Duser.country=US",
        "-list",
        "-keystore",
        str(keystore_path),
        "-storepass",
        storepass,
    ]
    summary = subprocess.run(
        base_cmd,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    if summary.returncode != 0:
        raise KeystoreValidationError(
            f"keytool -list failed for {keystore_path}: {summary.stderr or summary.stdout}"
        )
    if "Your keystore contains 1 entry" not in summary.stdout:
        raise KeystoreValidationError(
            f"Expected exactly 1 keystore entry in {keystore_path}, got:\n{summary.stdout}"
        )

    detail = subprocess.run(
        [*base_cmd, "-v", "-alias", alias],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    if detail.returncode != 0:
        raise KeystoreValidationError(
            f"keytool -list -v -alias {alias} failed for {keystore_path}: {detail.stderr or detail.stdout}"
        )
    if "PrivateKeyEntry" not in detail.stdout:
        raise KeystoreValidationError(
            f"Alias {alias!r} in {keystore_path} is not a PrivateKeyEntry"
        )

    export_proc = subprocess.run(
        [
            keytool,
            "-exportcert",
            "-keystore",
            str(keystore_path),
            "-storepass",
            storepass,
            "-alias",
            alias,
        ],
        capture_output=True,
    )
    if export_proc.returncode != 0 or not export_proc.stdout or export_proc.stdout[0] != 0x30:
        raise KeystoreValidationError(
            f"keytool -exportcert failed for {keystore_path} alias {alias!r}"
        )
    der_bytes = export_proc.stdout
    valid_match = re.search(r"Valid from:\s+([^\n]+)", detail.stdout)

    return {
        "file_sha256": file_sha256,
        "cert_sha1": hashlib.sha1(der_bytes).hexdigest(),
        "cert_sha256": hashlib.sha256(der_bytes).hexdigest(),
        "validity": valid_match.group(1).strip() if valid_match else "unknown",
    }


def verify_against_policy(
    info: dict[str, str],
    entry: dict,
    *,
    allow_container_change: bool,
    allow_key_rotation: bool,
) -> None:
    env_file_var = entry.get("env_file_sha256") or ""
    explicit_file_sha = normalize_hex(os.environ.get(env_file_var, "")) if env_file_var else ""
    if explicit_file_sha:
        if not HEX64_RE.match(explicit_file_sha):
            raise KeystoreValidationError(
                f"Invalid 64-hex digest in {env_file_var}: {explicit_file_sha!r}"
            )
        if info["file_sha256"] != explicit_file_sha:
            raise KeystoreValidationError(
                f"File SHA-256 mismatch for {entry['id']}: expected {explicit_file_sha}, got {info['file_sha256']}"
            )
    elif not allow_container_change:
        expected_file = normalize_hex(entry["file_sha256"])
        if info["file_sha256"] != expected_file:
            raise KeystoreValidationError(
                f"Tracked file SHA-256 mismatch for {entry['id']}: expected {expected_file}, got {info['file_sha256']}"
            )

    if allow_key_rotation:
        return

    env_cert_var = entry.get("env_cert_sha256") or ""
    explicit_cert_sha256 = normalize_hex(os.environ.get(env_cert_var, "")) if env_cert_var else ""
    expected_cert_sha256 = explicit_cert_sha256 or normalize_hex(entry["cert_sha256"])
    if not HEX64_RE.match(expected_cert_sha256):
        raise KeystoreValidationError(
            f"Invalid expected cert SHA-256 for {entry['id']}: {expected_cert_sha256!r}"
        )
    if info["cert_sha256"] != expected_cert_sha256:
        raise KeystoreValidationError(
            f"Certificate SHA-256 changed for {entry['id']}: expected {expected_cert_sha256}, got {info['cert_sha256']}"
        )

    # Enforce pinned SHA-1 only when cert SHA-256 was not overridden via env var
    if not explicit_cert_sha256:
        expected_cert_sha1 = normalize_hex(entry["cert_sha1"])
        if not HEX40_RE.match(expected_cert_sha1):
            raise KeystoreValidationError(
                f"Invalid expected cert SHA-1 for {entry['id']}: {expected_cert_sha1!r}"
            )
        if info["cert_sha1"] != expected_cert_sha1:
            raise KeystoreValidationError(
                f"Certificate SHA-1 changed for {entry['id']}: expected {expected_cert_sha1}, got {info['cert_sha1']}"
            )


def _http_get_bytes(url: str, headers: dict[str, str], timeout: float) -> bytes:
    req = urllib.request.Request(url, headers=headers, method="GET")
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        data = resp.read(MAX_KEYSTORE_BYTES + 1)
    if len(data) > MAX_KEYSTORE_BYTES:
        raise urllib.error.URLError(f"Response exceeded {MAX_KEYSTORE_BYTES} bytes: {url}")
    return data


def fetch_upstream_keystore(
    entry: dict,
    *,
    retries_per_source: int = 2,
    timeout: float = 10.0,
    opener=_http_get_bytes,
    sleep_fn=time.sleep,
) -> tuple[bytes, str]:
    repo = entry.get("upstream_repo")
    branch = entry.get("upstream_branch") or "main"
    rel_path = entry.get("upstream_path")
    if not repo or not rel_path:
        raise ValueError(f"Entry {entry.get('id')} has no upstream repository configured")

    token = (os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN") or "").strip()
    sources: list[tuple[str, str, dict[str, str]]] = []

    api_url = f"https://api.github.com/repos/{repo}/contents/{rel_path}?ref={branch}"
    api_headers = {
        "Accept": "application/vnd.github.raw",
        "X-GitHub-Api-Version": "2022-11-28",
        "User-Agent": "eSIM-RoamPilot-Keystore-Sync/1.0",
    }
    if token:
        api_headers["Authorization"] = f"Bearer {token}"
        sources.append(("github-api-auth", api_url, api_headers))

    raw_url = f"https://raw.githubusercontent.com/{repo}/{branch}/{rel_path}"
    raw_headers = {"User-Agent": "eSIM-RoamPilot-Keystore-Sync/1.0"}
    sources.append(("github-raw-cdn", raw_url, raw_headers))

    if not token:
        sources.append(("github-api-anon", api_url, api_headers))

    errors: list[str] = []
    for source_name, url, headers in sources:
        for attempt in range(1, retries_per_source + 1):
            try:
                payload = opener(url, headers, timeout)
                validate_keystore_header(payload, f"{source_name}:{url}")
                return payload, source_name
            except Exception as exc:  # noqa: BLE001
                errors.append(f"{source_name}#attempt{attempt}: {exc}")
                if attempt < retries_per_source:
                    sleep_fn(attempt * 1.5)

    raise RuntimeError("; ".join(errors))


def inspect_candidate_bytes(
    payload: bytes,
    entry: dict,
    *,
    keytool_bin: str | None = None,
) -> dict[str, str]:
    with tempfile.NamedTemporaryFile(prefix=f"aram_{entry['id']}_", suffix=".jks", delete=False) as tmp:
        tmp.write(payload)
        tmp_path = Path(tmp.name)
    try:
        return inspect_keystore_certificate(
            tmp_path,
            entry["storepass"],
            entry["alias"],
            keytool_bin=keytool_bin,
        )
    finally:
        tmp_path.unlink(missing_ok=True)


def run_ci_prepare(
    manifest_path: Path = DEFAULT_MANIFEST,
    root_dir: Path = ROOT,
    *,
    keytool_bin: str | None = None,
    fetcher=fetch_upstream_keystore,
) -> list[dict[str, str]]:
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    results: list[dict[str, str]] = []

    for entry in manifest["keystores"]:
        local_path = root_dir / entry["path"]
        keystore_id = entry["id"]
        has_upstream = bool(entry.get("upstream_repo") and entry.get("upstream_path"))

        if has_upstream:
            try:
                upstream_bytes, source_name = fetcher(entry)
                info = inspect_candidate_bytes(
                    upstream_bytes,
                    entry,
                    keytool_bin=keytool_bin,
                )
                verify_against_policy(
                    info,
                    entry,
                    allow_container_change=True,
                    allow_key_rotation=False,
                )
                local_path.parent.mkdir(parents=True, exist_ok=True)
                changed = (not local_path.is_file()) or (local_path.read_bytes() != upstream_bytes)
                if changed:
                    local_path.write_bytes(upstream_bytes)
                status = "upstream-updated" if changed else "upstream-verified"
                print(
                    f"[{keystore_id}] {status} via {source_name} "
                    f"(file_sha256={info['file_sha256']}, cert_sha256={info['cert_sha256']})"
                )
                results.append({"id": keystore_id, "status": status, **info})
                continue
            except Exception as exc:  # noqa: BLE001
                if not local_path.is_file():
                    raise RuntimeError(
                        f"[{keystore_id}] Upstream fetch/validation failed and no local fallback exists at {local_path}: {exc}"
                    ) from exc
                print(
                    f"::warning::[{keystore_id}] Upstream unavailable or unverified ({exc}); "
                    f"falling back to tracked repository snapshot {entry['path']}",
                    file=sys.stderr,
                )

        if not local_path.is_file():
            raise RuntimeError(f"[{keystore_id}] Missing tracked keystore: {local_path}")
        info = inspect_keystore_certificate(
            local_path,
            entry["storepass"],
            entry["alias"],
            keytool_bin=keytool_bin,
        )
        verify_against_policy(
            info,
            entry,
            allow_container_change=False,
            allow_key_rotation=False,
        )
        status = "local-fallback-verified" if has_upstream else "tracked-verified"
        print(
            f"[{keystore_id}] {status} "
            f"(file_sha256={info['file_sha256']}, cert_sha256={info['cert_sha256']})"
        )
        results.append({"id": keystore_id, "status": status, **info})

    return results


def run_sync_or_check(
    manifest_path: Path = DEFAULT_MANIFEST,
    root_dir: Path = ROOT,
    *,
    check_only: bool = False,
    accept_key_rotation: bool = False,
    offline_only: bool = False,
    keytool_bin: str | None = None,
    fetcher=fetch_upstream_keystore,
) -> int:
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    manifest_dirty = False
    pending_updates = 0

    for entry in manifest["keystores"]:
        keystore_id = entry["id"]
        local_path = root_dir / entry["path"]
        if not local_path.is_file():
            print(f"[{keystore_id}] ERROR: missing local file {local_path}", file=sys.stderr)
            return 1

        local_info = inspect_keystore_certificate(
            local_path,
            entry["storepass"],
            entry["alias"],
            keytool_bin=keytool_bin,
        )
        verify_against_policy(
            local_info,
            entry,
            allow_container_change=False,
            allow_key_rotation=False,
        )

        has_upstream = bool(entry.get("upstream_repo") and entry.get("upstream_path"))
        if offline_only or not has_upstream:
            print(
                f"[{keystore_id}] OK (local) cert_sha1={local_info['cert_sha1']} "
                f"validity=({local_info['validity']})"
            )
            continue

        upstream_bytes, source_name = fetcher(entry)
        upstream_info = inspect_candidate_bytes(
            upstream_bytes,
            entry,
            keytool_bin=keytool_bin,
        )

        if upstream_info["file_sha256"] == local_info["file_sha256"]:
            print(
                f"[{keystore_id}] UP-TO-DATE with {entry['upstream_repo']} ({source_name}) "
                f"validity=({upstream_info['validity']})"
            )
            continue

        key_changed = (
            upstream_info["cert_sha256"] != local_info["cert_sha256"]
            or upstream_info["cert_sha1"] != local_info["cert_sha1"]
        )
        kind = "KEY-ROTATED" if key_changed else "CONTAINER-UPDATED"
        print(
            f"[{keystore_id}] {kind} in {entry['upstream_repo']}:\n"
            f"  file_sha256: {local_info['file_sha256']} -> {upstream_info['file_sha256']}\n"
            f"  cert_sha1  : {local_info['cert_sha1']} -> {upstream_info['cert_sha1']}\n"
            f"  cert_sha256: {local_info['cert_sha256']} -> {upstream_info['cert_sha256']}\n"
            f"  validity   : {upstream_info['validity']}"
        )

        if check_only:
            pending_updates += 1
            continue

        if key_changed and not accept_key_rotation:
            print(
                f"[{keystore_id}] Refusing automatic certificate key rotation without --accept-key-rotation "
                "(changing APK signer keys breaks Android in-place OTA upgrades unless intended).",
                file=sys.stderr,
            )
            return 2

        local_path.write_bytes(upstream_bytes)
        entry["file_sha256"] = upstream_info["file_sha256"]
        entry["cert_sha1"] = upstream_info["cert_sha1"]
        entry["cert_sha256"] = upstream_info["cert_sha256"]
        manifest_dirty = True
        print(f"[{keystore_id}] Updated {entry['path']} and manifest entry.")

    if manifest_dirty:
        manifest_path.write_text(
            json.dumps(manifest, indent=2, ensure_ascii=False) + "\n",
            encoding="utf-8",
        )
        print(f"Updated manifest: {manifest_path}")

    if check_only and pending_updates > 0:
        print(
            f"Detected {pending_updates} upstream keystore update(s). "
            "Run `python scripts/sync_aram_keystores.py` to sync.",
        )
        return 3
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--manifest",
        type=Path,
        default=DEFAULT_MANIFEST,
        help="Path to aram_keystores.json manifest",
    )
    parser.add_argument(
        "--ci-prepare",
        action="store_true",
        help="CI signing mode: try upstream with auth/retries, validate cert fingerprint, fall back to tracked .jks on 503",
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="Check whether upstream repositories have updates without modifying local files (exit 3 if updates exist)",
    )
    parser.add_argument(
        "--offline",
        action="store_true",
        help="Validate tracked local keystores against aram_keystores.json offline without network access",
    )
    parser.add_argument(
        "--accept-key-rotation",
        action="store_true",
        help="Explicitly accept a new X.509 certificate fingerprint when syncing an upstream key rotation",
    )
    args = parser.parse_args(argv)

    if args.ci_prepare:
        run_ci_prepare(manifest_path=args.manifest)
        return 0
    return run_sync_or_check(
        manifest_path=args.manifest,
        check_only=args.check,
        accept_key_rotation=args.accept_key_rotation,
        offline_only=args.offline,
    )


if __name__ == "__main__":
    sys.exit(main())
