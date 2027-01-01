import json
import pathlib
import subprocess
import sys
import unittest

REPO_ROOT = pathlib.Path(__file__).resolve().parents[1]
HOOKS_JSON = REPO_ROOT / ".agents" / "hooks.json"
HOOK_SCRIPT = REPO_ROOT / ".agents" / "hooks" / "safety_gate.py"


def invoke_hook(tool_name: str, args: dict) -> dict:
    payload = {
        "conversationId": "test-conv",
        "workspacePaths": [str(REPO_ROOT)],
        "hookEventName": "PreToolUse",
        "cwd": str(REPO_ROOT),
        "stepIdx": 1,
        "toolCall": {
            "id": "toolu_test",
            "name": tool_name,
            "args": args,
        },
    }
    proc = subprocess.run(
        [sys.executable, str(HOOK_SCRIPT)],
        input=json.dumps(payload),
        text=True,
        capture_output=True,
        cwd=str(REPO_ROOT / ".agents"),
        timeout=10,
    )
    if proc.returncode != 0:
        raise AssertionError(f"Hook exited {proc.returncode}: {proc.stderr}")
    out = json.loads(proc.stdout)
    allowed_keys = {"decision", "reason", "permissionOverrides", "overwrite"}
    extra_keys = set(out.keys()) - allowed_keys
    if extra_keys:
        raise AssertionError(f"Invalid protojson keys in hook output: {extra_keys}")
    return out


class AgentSafetyGateTest(unittest.TestCase):
    def test_hooks_json_exists_and_wires_pre_tool_use(self) -> None:
        self.assertTrue(HOOKS_JSON.is_file(), "Missing .agents/hooks.json")
        self.assertTrue(HOOK_SCRIPT.is_file(), "Missing .agents/hooks/safety_gate.py")
        cfg = json.loads(HOOKS_JSON.read_text(encoding="utf-8"))
        self.assertIn("roampilot-safety-gate", cfg)
        rules = cfg["roampilot-safety-gate"]["PreToolUse"]
        self.assertTrue(any("run_command" in r["matcher"] for r in rules))
        self.assertTrue(any("edit_file" in r["matcher"] for r in rules))

    def test_allows_safe_adb_and_unit_test_commands(self) -> None:
        safe_cmds = [
            "adb devices",
            "adb install -r dist/SimPilot-multi.apk",
            "adb logcat -d -t 200",
            "adb exec-out screencap -p > screen.png",
            "flutter test test/services/remote_gateway_service_test.dart",
            "dart run scripts/generate_plugin_registry.dart",
        ]
        for cmd in safe_cmds:
            with self.subTest(cmd=cmd):
                res = invoke_hook("run_command", {"CommandLine": cmd})
                self.assertEqual(res["decision"], "allow", f"False positive on: {cmd}")

    def test_denies_real_device_call_sms_delete_and_lockscreen_commands(self) -> None:
        forbidden_cmds = [
            "adb shell am start -a android.intent.action.CALL -d tel:10086",
            "adb shell service call isms 5 i32 0 s16 com.android.mms",
            "adb shell cmd telecom place-call tel:10010",
            "adb shell svc data enable",
            "adb shell cmd phone data enable",
            "adb shell settings put global mobile_data 1",
            "adb shell settings put global data_roaming 1",
            "adb shell locksettings clear --old 1234",
            "curl -X POST http://127.0.0.1:8787/api/v1/profiles/delete/confirm -d '{}'",
            "Invoke-RestMethod http://127.0.0.1:8787/api/v1/vowifi/sms/send",
        ]
        for cmd in forbidden_cmds:
            with self.subTest(cmd=cmd):
                res = invoke_hook("run_command", {"CommandLine": cmd})
                self.assertEqual(res["decision"], "deny", f"Failed to block: {cmd}")
                self.assertTrue(res.get("reason"))

    def test_denies_hand_editing_generated_plugin_registry(self) -> None:
        res = invoke_hook(
            "edit_file",
            {
                "Path": str(REPO_ROOT / "lib" / "plugins" / "build_plugin_registry.dart"),
                "Target": "const plugins = [];",
                "Replacement": "const plugins = [Foo()];",
            },
        )
        self.assertEqual(res["decision"], "deny")

    def test_denies_red_line_config_regressions(self) -> None:
        cases = [
            (
                "edit_file",
                {
                    "Path": str(REPO_ROOT / "rust" / "Cargo.toml"),
                    "Target": '[profile.release]',
                    "Replacement": '[profile.release]\npanic = "abort"',
                },
            ),
            (
                "edit_file",
                {
                    "Path": str(REPO_ROOT / "rust" / "Cargo.toml"),
                    "Target": 'jni = "=0.21.1"',
                    "Replacement": 'jni = "0.22.0"',
                },
            ),
            (
                "edit_file",
                {
                    "Path": str(
                        REPO_ROOT
                        / "android"
                        / "app"
                        / "src"
                        / "main"
                        / "AndroidManifest.xml"
                    ),
                    "Target": "<application",
                    "Replacement": '<application android:extractNativeLibs="false"',
                },
            ),
            (
                "edit_file",
                {
                    "Path": str(REPO_ROOT / "cloudflare-tunnel" / "wrangler.jsonc"),
                    "Target": '"keep_vars": true',
                    "Replacement": '"keep_vars": false',
                },
            ),
            (
                "edit_file",
                {
                    "Path": str(
                        REPO_ROOT
                        / "android"
                        / "app"
                        / "src"
                        / "main"
                        / "kotlin"
                        / "OmapiPlugin.kt"
                    ),
                    "Target": "cleanup()",
                    "Replacement": "session.closeChannels()",
                },
            ),
        ]
        for tool_name, args in cases:
            with self.subTest(path=args["Path"]):
                res = invoke_hook(tool_name, args)
                self.assertEqual(res["decision"], "deny")


if __name__ == "__main__":
    unittest.main()
