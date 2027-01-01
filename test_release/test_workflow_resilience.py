import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
import urllib.error

ROOT = Path(__file__).resolve().parents[1]
APK_WORKFLOW = ROOT / ".github" / "workflows" / "build_esim_roampilot_apk.yml"
CI_WORKFLOW = ROOT / ".github" / "workflows" / "ci_checks.yml"
SYNC_WORKFLOW = ROOT / ".github" / "workflows" / "sync_aram_keystores.yml"
MANIFEST_PATH = ROOT / "android" / "app" / "aram_keystores.json"

_SPEC = importlib.util.spec_from_file_location(
    "sync_aram_keystores",
    ROOT / "scripts" / "sync_aram_keystores.py",
)
sync_mod = importlib.util.module_from_spec(_SPEC)
sys.modules[_SPEC.name] = sync_mod
_SPEC.loader.exec_module(sync_mod)


def _extract_yaml_run_blocks(text: str) -> list[str]:
    blocks: list[str] = []
    lines = text.splitlines()
    idx = 0
    while idx < len(lines):
        m = re.match(r"^(\s*)(?:-\s+)?run:\s*\|\s*$", lines[idx])
        if not m:
            idx += 1
            continue
        base_indent = len(m.group(1))
        idx += 1
        block_lines: list[str] = []
        content_indent: int | None = None
        while idx < len(lines):
            raw = lines[idx]
            if not raw.strip():
                block_lines.append("")
                idx += 1
                continue
            indent = len(raw) - len(raw.lstrip(" "))
            if indent <= base_indent:
                break
            if content_indent is None:
                content_indent = indent
            block_lines.append(
                raw[content_indent:] if len(raw) >= content_indent else raw.lstrip(" ")
            )
            idx += 1
        blocks.append("\n".join(block_lines))
    return blocks


class WorkflowResilienceTest(unittest.TestCase):
    def test_all_three_public_aram_keystores_exist_match_manifest_and_are_not_gitignored(self):
        self.assertTrue(MANIFEST_PATH.is_file(), "Missing android/app/aram_keystores.json")
        manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
        entries = manifest.get("keystores", [])
        self.assertGreaterEqual(len(entries), 3)

        for entry in entries:
            rel_path = entry["path"]
            full_path = ROOT / rel_path
            self.assertTrue(full_path.is_file(), f"Missing tracked ARA-M keystore: {rel_path}")
            actual_sha256 = hashlib.sha256(full_path.read_bytes()).hexdigest()
            self.assertEqual(
                actual_sha256,
                entry["file_sha256"],
                f"SHA-256 mismatch between {rel_path} and aram_keystores.json",
            )
            check_ignore = subprocess.run(
                ["git", "check-ignore", "-q", rel_path],
                cwd=ROOT,
                capture_output=True,
            )
            self.assertNotEqual(
                check_ignore.returncode,
                0,
                f"{rel_path} must NOT be ignored by .gitignore so CI always has an offline fallback",
            )

        # Offline cryptographic verification via keytool must pass
        self.assertEqual(
            sync_mod.run_sync_or_check(MANIFEST_PATH, ROOT, offline_only=True),
            0,
        )

        gitattributes = (ROOT / ".gitattributes").read_text(encoding="utf-8")
        self.assertRegex(
            gitattributes,
            r"(?m)^\*\.jks\s+binary\s*$",
            ".gitattributes must mark *.jks as binary",
        )

    def test_ci_prepare_falls_back_to_tracked_keystores_on_503_and_accepts_container_repack(self):
        manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
        with tempfile.TemporaryDirectory() as tmp:
            tmp_root = Path(tmp)
            tmp_manifest = tmp_root / "android" / "app" / "aram_keystores.json"
            tmp_manifest.parent.mkdir(parents=True, exist_ok=True)
            tmp_manifest.write_text(json.dumps(manifest, indent=2), encoding="utf-8")
            for entry in manifest["keystores"]:
                src = ROOT / entry["path"]
                dst = tmp_root / entry["path"]
                dst.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(src, dst)

            # Case 1: Upstream throws HTTP 503 -> must seamlessly fall back to tracked .jks!
            def fail_503(_entry):
                raise urllib.error.HTTPError(
                    url="https://raw.githubusercontent.com/test",
                    code=503,
                    msg="Service Unavailable",
                    hdrs=None,
                    fp=None,
                )

            results_503 = sync_mod.run_ci_prepare(
                manifest_path=tmp_manifest,
                root_dir=tmp_root,
                fetcher=fail_503,
            )
            statuses_503 = {r["id"]: r["status"] for r in results_503}
            self.assertEqual(statuses_503["community"], "tracked-verified")
            self.assertEqual(statuses_503["9esim"], "local-fallback-verified")
            self.assertEqual(statuses_503["sakurasim"], "local-fallback-verified")

            # Case 2: Upstream re-exports sakurasim.jks as PKCS12 (different file SHA-256, SAME valid ARA-M certificate!)
            keytool = sync_mod.resolve_keytool()
            repacked_p12 = tmp_root / "repacked_sakurasim.p12"
            subprocess.run(
                [
                    keytool,
                    "-J-Duser.language=en",
                    "-importkeystore",
                    "-srckeystore",
                    str(ROOT / "android/app/sakurasim.jks"),
                    "-srcstorepass",
                    "sakurasim",
                    "-destkeystore",
                    str(repacked_p12),
                    "-deststoretype",
                    "PKCS12",
                    "-deststorepass",
                    "sakurasim",
                    "-noprompt",
                ],
                check=True,
                capture_output=True,
            )
            p12_bytes = repacked_p12.read_bytes()
            self.assertNotEqual(
                hashlib.sha256(p12_bytes).hexdigest(),
                hashlib.sha256((ROOT / "android/app/sakurasim.jks").read_bytes()).hexdigest(),
            )

            def fetch_repacked(entry):
                if entry["id"] == "sakurasim":
                    return p12_bytes, "github-api-auth"
                return (ROOT / entry["path"]).read_bytes(), "github-api-auth"

            results_repack = sync_mod.run_ci_prepare(
                manifest_path=tmp_manifest,
                root_dir=tmp_root,
                fetcher=fetch_repacked,
            )
            statuses_repack = {r["id"]: r["status"] for r in results_repack}
            self.assertEqual(statuses_repack["sakurasim"], "upstream-updated")
            self.assertEqual((tmp_root / "android/app/sakurasim.jks").read_bytes(), p12_bytes)

            # Case 3: Upstream serves an unverified/tampered certificate -> rejected & falls back safely!
            # Restore baseline file first
            shutil.copy2(ROOT / "android/app/sakurasim.jks", tmp_root / "android/app/sakurasim.jks")
            rogue_ks = tmp_root / "rogue.p12"
            subprocess.run(
                [
                    keytool,
                    "-genkeypair",
                    "-keystore",
                    str(rogue_ks),
                    "-storetype",
                    "PKCS12",
                    "-storepass",
                    "sakurasim",
                    "-keypass",
                    "sakurasim",
                    "-alias",
                    "sakurasim",
                    "-keyalg",
                    "RSA",
                    "-dname",
                    "CN=Rogue Signer",
                    "-validity",
                    "10",
                ],
                check=True,
                capture_output=True,
            )
            rogue_bytes = rogue_ks.read_bytes()

            def fetch_rogue(entry):
                if entry["id"] == "sakurasim":
                    return rogue_bytes, "github-raw-cdn"
                return (ROOT / entry["path"]).read_bytes(), "github-api-auth"

            results_rogue = sync_mod.run_ci_prepare(
                manifest_path=tmp_manifest,
                root_dir=tmp_root,
                fetcher=fetch_rogue,
            )
            statuses_rogue = {r["id"]: r["status"] for r in results_rogue}
            self.assertEqual(statuses_rogue["sakurasim"], "local-fallback-verified")
            self.assertEqual(
                (tmp_root / "android/app/sakurasim.jks").read_bytes(),
                (ROOT / "android/app/sakurasim.jks").read_bytes(),
            )

            # Case 4: Maintainer explicitly runs sync with --accept-key-rotation -> updates .jks AND manifest!
            rc_blocked = sync_mod.run_sync_or_check(
                manifest_path=tmp_manifest,
                root_dir=tmp_root,
                accept_key_rotation=False,
                fetcher=fetch_rogue,
            )
            self.assertEqual(rc_blocked, 2, "Must block unapproved key rotation by default")

            rc_approved = sync_mod.run_sync_or_check(
                manifest_path=tmp_manifest,
                root_dir=tmp_root,
                accept_key_rotation=True,
                fetcher=fetch_rogue,
            )
            self.assertEqual(rc_approved, 0)
            updated_manifest = json.loads(tmp_manifest.read_text(encoding="utf-8"))
            sakura_entry = next(e for e in updated_manifest["keystores"] if e["id"] == "sakurasim")
            self.assertEqual(sakura_entry["file_sha256"], hashlib.sha256(rogue_bytes).hexdigest())

    def test_apk_workflow_eliminates_single_point_network_failures(self):
        text = APK_WORKFLOW.read_text(encoding="utf-8")
        manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))

        sparse_match = re.search(
            r"sparse-checkout:\s*\|\n((?:\s+[^\n]+\n)+)",
            text,
        )
        self.assertIsNotNone(sparse_match, "sign-and-publish sparse-checkout block missing")
        sparse_block = sparse_match.group(1)
        for required_path in [
            "android/app/aram_keystores.json",
            "scripts/sync_aram_keystores.py",
            *(e["path"] for e in manifest["keystores"]),
        ]:
            self.assertIn(
                required_path,
                sparse_block,
                f"sparse-checkout must include {required_path}",
            )

        self.assertIn("python3 scripts/sync_aram_keystores.py --ci-prepare", text)
        self.assertNotIn("${{ env.ANDROID_HOME }}", text)
        self.assertNotIn("${{ env.ANDROID_SDK_ROOT }}", text)
        self.assertIn("https://pub.flutter-io.cn", text)
        self.assertIn("https://pub.dev", text)
        self.assertIn(".dart_tool/hooks_runner/shared", text)
        self.assertIn("retry_gh", text)

    def test_ci_checks_workflow_normalizes_pub_mirror_and_caches_native_hooks(self):
        text = CI_WORKFLOW.read_text(encoding="utf-8")
        self.assertIn("https://pub.flutter-io.cn", text)
        self.assertIn("https://pub.dev", text)
        self.assertIn(".dart_tool/hooks_runner/shared", text)
        self.assertTrue(SYNC_WORKFLOW.is_file(), "Missing sync_aram_keystores.yml workflow")

    def test_ci_and_release_workflows_enforce_full_dart_suite_mobilecore_tests_and_libgojni_check(self):
        apk_text = APK_WORKFLOW.read_text(encoding="utf-8")
        ci_text = CI_WORKFLOW.read_text(encoding="utf-8")
        local_ps1 = (ROOT / "scripts" / "build_local_apk.ps1").read_text(encoding="utf-8")

        self.assertNotIn(
            "TEST_TARGETS=",
            apk_text,
            "Release workflow must execute full flutter test suite instead of a partial TEST_TARGETS subset",
        )
        self.assertRegex(
            apk_text,
            r"(?m)^\s*flutter test --concurrency=1\s*$",
            "Release workflow must run full flutter test --concurrency=1",
        )
        self.assertRegex(
            apk_text,
            r"mobilecore[\s\S]{0,160}go test",
            "Release workflow must run mobilecore Go unit tests before packaging AAR",
        )
        self.assertRegex(
            apk_text,
            r"third_party/swu-go[\s\S]{0,160}go test",
            "Release workflow must also run nested third_party/swu-go Go unit tests before packaging AAR",
        )
        self.assertIn(
            "actions/setup-go@40f1582b2485089dde7abd97c1529aa768e1baff",
            ci_text,
            "CI workflow must pin actions/setup-go to 40-char SHA for Go 1.26.7",
        )
        self.assertRegex(
            ci_text,
            r"mobilecore[\s\S]{0,160}go test",
            "CI workflow must run mobilecore Go unit tests",
        )
        self.assertIn(
            "lib/$abiDir/libgojni.so",
            local_ps1,
            "build_local_apk.ps1 must verify lib/$abiDir/libgojni.so inside the built APK",
        )

    def test_workflows_parse_cleanly_and_all_bash_steps_pass_syntax_check(self):
        bash = shutil.which("bash")
        if not bash and os.name == "nt":
            candidate = Path(r"C:\Program Files\Git\bin\bash.exe")
            if candidate.is_file():
                bash = str(candidate)
        self.assertIsNotNone(bash, "bash executable required to syntax-check workflow shell steps")
        for wf_path in (APK_WORKFLOW, CI_WORKFLOW, SYNC_WORKFLOW):
            raw_text = wf_path.read_text(encoding="utf-8")
            self.assertNotIn("\t", raw_text, f"YAML file must not contain tab indentation: {wf_path.name}")
            blocks = _extract_yaml_run_blocks(raw_text)
            self.assertGreaterEqual(len(blocks), 1, f"Expected run blocks in {wf_path.name}")
            for idx, script in enumerate(blocks):
                sanitized = re.sub(r"\$\{\{[^}]+\}\}", "placeholder", script)
                proc = subprocess.run(
                    [bash, "-n"],
                    input=sanitized,
                    text=True,
                    encoding="utf-8",
                    capture_output=True,
                )
                self.assertEqual(
                    proc.returncode,
                    0,
                    f"Bash syntax error in {wf_path.name} run block #{idx}:\n{proc.stderr}\n---\n{sanitized}",
                )


if __name__ == "__main__":
    unittest.main()
