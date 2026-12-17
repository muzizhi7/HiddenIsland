import importlib.util
import json
import os
from pathlib import Path
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from concurrent.futures import ThreadPoolExecutor


SCRIPT = Path(__file__).with_name("island_bridge.py")
PATHS = {
    "codex": ".codex/hooks.json",
    "cursor": ".cursor/hooks.json",
    "claude": ".claude/settings.json",
    "gemini": ".gemini/settings.json",
    "windsurf": ".codeium/windsurf/hooks.json",
    "copilot": ".copilot/hooks/hidden-island.json",
    "opencode": ".config/opencode/plugins/hidden-island.js",
}


class BridgeTests(unittest.TestCase):
    def setUp(self):
        self.assertTrue(SCRIPT.is_file(), "event bridge CLI has not been implemented")
        spec = importlib.util.spec_from_file_location("island_bridge", SCRIPT)
        self.bridge = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.bridge)
        self.temp = tempfile.TemporaryDirectory(prefix="island test ")
        self.addCleanup(self.temp.cleanup)
        self.home = Path(self.temp.name)
        self.spool = self.home / "events"

    def cli(self, *args, payload=None):
        return subprocess.run(
            [sys.executable, str(SCRIPT), *args, "--home", str(self.home),
             "--data-dir", str(self.spool)], input=payload,
            capture_output=True, text=True, timeout=10,
        )

    def event(self, app, name, **payload):
        data = {"session_id": "session-1", "cwd": "/private/project", "transcript_path": "/private/transcript.jsonl", **payload}
        return self.bridge.normalize(app, name, data)

    def test_vendor_start_and_finish_mapping(self):
        cases = [
            ("codex", "UserPromptSubmit", "Stop", {}),
            ("claude", "UserPromptSubmit", "Stop", {}),
            ("gemini", "BeforeAgent", "AfterAgent", {}),
            ("copilot", "UserPromptSubmit", "Stop", {}),
            ("cursor", "beforeSubmitPrompt", "stop",
             {"conversation_id": "cursor-1", "generation_id": "generation-1", "status": "completed"}),
            ("windsurf", "pre_user_prompt", "post_cascade_response",
             {"trajectory_id": "trajectory-1", "execution_id": "execution-1"}),
        ]
        for app, start, finish, extra in cases:
            with self.subTest(app=app):
                self.assertEqual(self.event(app, start, **extra)["kind"], "started")
                self.assertEqual(self.event(app, finish, **extra)["kind"], "completed")

    def test_native_ids_and_timestamp_are_preserved(self):
        event = self.event("cursor", "beforeSubmitPrompt", conversation_id="c1",
                           generation_id="g1", timestamp="2026-09-08T10:00:00Z")
        self.assertEqual((event["sessionId"], event["turnId"]), ("c1", "g1"))
        self.assertEqual(event["timestamp"], 1788861600.0)
        windsurf = self.event("windsurf", "pre_user_prompt", trajectory_id="w1", execution_id="t1")
        self.assertEqual((windsurf["sessionId"], windsurf["turnId"]), ("w1", "t1"))

    def test_only_sanitized_metadata_reaches_spool(self):
        event = self.event("codex", "PreToolUse", turn_id="turn-1", tool_name="apply_patch",
                           prompt="secret prompt", tool_input={"patch": "secret code"},
                           tool_response="secret result", transcript_path="/secret/transcript.jsonl")
        self.bridge.emit_event(event, self.spool)
        saved = json.loads(next(self.spool.glob("*.json")).read_text())
        self.assertEqual(saved["project"], "project")
        self.assertEqual(saved["phase"], "writing")
        self.assertIsNone(saved["progress"])
        self.assertEqual(set(saved), {"schemaVersion", "eventId", "appId", "sessionId", "turnId",
                                      "kind", "phase", "timestamp", "project", "progress", "workingDirectory"})
        self.assertEqual(saved["workingDirectory"], "/private/project")
        self.assertNotIn("secret", json.dumps(saved))

    def test_explicit_local_paths_are_bounded_normalized_metadata(self):
        event = self.event("codex", "PreToolUse", cwd="/tmp/work/../project",
                           result_paths=["/tmp/a/../one", "/tmp/one", "relative", "https://host/file"])
        self.assertEqual(event["workingDirectory"], "/tmp/project")
        self.assertEqual(event["resultPaths"], ["/tmp/one"])
        oversized = self.event("codex", "PreToolUse", cwd="/" + "x" * 5000,
                               result_paths=["/tmp/" + "y" * 5000])
        self.assertNotIn("workingDirectory", oversized)
        self.assertEqual(oversized["resultPaths"], [])

    def test_path_metadata_is_not_inferred_from_prompts_or_transcripts(self):
        event = self.bridge.normalize("codex", "PreToolUse", {
            "session_id": "session-1", "prompt": "wrote /tmp/secret.txt",
            "transcript_path": "/tmp/transcript.jsonl", "tool_response": {"path": "/tmp/output"},
        })
        self.assertNotIn("workingDirectory", event)
        self.assertNotIn("resultPaths", event)

    def test_tool_failures_do_not_end_turns(self):
        for app, name in [("claude", "PostToolUseFailure"), ("cursor", "postToolUseFailure"),
                          ("gemini", "AfterTool"), ("codex", "PostToolUse")]:
            with self.subTest(app=app):
                event = self.event(app, name, conversation_id="c1", error="bad", is_interrupt=True)
                self.assertEqual(event["kind"], "activity")

    def test_cursor_terminal_outcomes_require_explicit_status(self):
        for status, kind in [("completed", "completed"), ("error", "failed"), ("aborted", "cancelled")]:
            self.assertEqual(self.event("cursor", "stop", conversation_id="c1", status=status)["kind"], kind)
        self.assertIsNone(self.event("cursor", "stop", conversation_id="c1", status="future-value"))

    def test_waiting_requires_real_permission_event(self):
        for app, name, extra in [("codex", "PermissionRequest", {}),
                                 ("claude", "PermissionRequest", {}),
                                 ("gemini", "Notification", {"notification_type": "ToolPermission"})]:
            self.assertEqual(self.event(app, name, **extra)["kind"], "waiting")
        self.assertIsNone(self.event("gemini", "Notification", notification_type="Other"))

    def test_claude_api_failure_and_subagents(self):
        self.assertEqual(self.event("claude", "StopFailure")["kind"], "failed")
        self.assertIsNone(self.event("claude", "SubagentStop", agent_id="worker"))
        self.assertIsNone(self.event("claude", "Stop", agent_id="worker"))
        self.assertIsNone(self.event("cursor", "subagentStop", conversation_id="main", status="completed"))

    def test_open_code_status_and_nested_session_ids(self):
        for status, kind in [("busy", "activity"), ("idle", "completed"), ("retry", "activity")]:
            data = {"properties": {"sessionID": "oc-1", "status": {"type": status}}, "cwd": "/p"}
            result = self.bridge.normalize("opencode", "session.status", data)
            self.assertEqual((result["sessionId"], result["kind"]), ("oc-1", kind))
        self.assertEqual(self.bridge.normalize("opencode", "permission.asked",
                                               {"properties": {"sessionID": "oc-1"}})["kind"], "waiting")
        self.assertIsNone(self.bridge.normalize("opencode", "session.created",
                                                {"properties": {"info": {"id": "oc-1"}}}))

    def test_invalid_payload_and_unknown_events_are_ignored(self):
        for app, event, payload in [("unknown", "Stop", {}), ("codex", "madeUp", {"session_id": "a"}),
                                     ("codex", "Stop", []), ("codex", "Stop", {}),
                                     ("cursor", "stop", {"status": "completed"}),
                                     ("codex", "Stop", {"session_id": "a\nb"})]:
            self.assertIsNone(self.bridge.normalize(app, event, payload))

    def test_hook_always_silent_and_successful(self):
        for raw in ["not json", "[]", "{\"session_id\":\"s\"}", "x" * (1024 * 1024 + 1)]:
            result = self.cli("hook", "--app", "codex", "--event", "Stop", payload=raw)
            self.assertEqual((result.returncode, result.stdout, result.stderr), (0, "", ""))
        self.spool.mkdir(exist_ok=True)
        result = self.cli("hook", "--app", "unknown", "--event", "Stop", payload="{}")
        self.assertEqual((result.returncode, result.stdout, result.stderr), (0, "", ""))

    def test_concurrent_spool_events_are_independent_and_private(self):
        events = [self.event("codex", "PreToolUse", session_id="s%d" % i) for i in range(80)]
        with ThreadPoolExecutor(max_workers=12) as pool:
            list(pool.map(lambda event: self.bridge.emit_event(event, self.spool), events))
        files = list(self.spool.glob("*.json"))
        self.assertEqual(len(files), 80)
        self.assertEqual(len({json.loads(path.read_text())["eventId"] for path in files}), 80)
        self.assertTrue(all(path.stat().st_mode & 0o077 == 0 for path in files))
        self.assertEqual(list(self.spool.glob("*.tmp")), [])

    def test_install_status_uninstall_for_all_apps(self):
        for app, relative in PATHS.items():
            with self.subTest(app=app):
                result = self.cli("install", "--app", app)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                info = json.loads(result.stdout)
                self.assertTrue(info["installed"])
                self.assertEqual(info["appId"], app)
                self.assertEqual(Path(info["configPath"]), self.home / relative)
                self.assertEqual(info["needsTrust"], app == "codex")
                original = (self.home / relative).read_bytes()
                self.assertTrue(json.loads(self.cli("install", "--app", app).stdout)["installed"])
                self.assertEqual((self.home / relative).read_bytes(), original)
                self.assertTrue(json.loads(self.cli("status", "--app", app).stdout)["installed"])
                self.assertFalse(json.loads(self.cli("uninstall", "--app", app).stdout)["installed"])
                self.assertFalse(json.loads(self.cli("uninstall", "--app", app).stdout)["installed"])

    def test_install_preserves_other_hooks_and_backup(self):
        path = self.home / PATHS["claude"]
        path.parent.mkdir(parents=True)
        original = {"model": "user-model", "hooks": {"PreToolUse": [
            {"matcher": "Read", "hooks": [{"type": "command", "command": "user-hook"}]}]}}
        path.write_text(json.dumps(original))
        before = path.read_bytes()
        self.assertEqual(self.cli("install", "--app", "claude").returncode, 0)
        changed = json.loads(path.read_text())
        self.assertEqual(changed["model"], "user-model")
        self.assertEqual(changed["hooks"]["PreToolUse"][0], original["hooks"]["PreToolUse"][0])
        self.assertTrue(any(p.read_bytes() == before for p in path.parent.glob("*.hidden-island-*.bak")))
        self.assertEqual(self.cli("uninstall", "--app", "claude").returncode, 0)
        self.assertEqual(json.loads(path.read_text()), original)

    def test_refuse_malformed_or_unsupported_config_without_mutation(self):
        invalid = ["{ broken", "[]", '{"hooks":null}', '{"hooks":{"Stop":{}}}',
                   '{"hooks":{"Stop":[7]}}']
        path = self.home / PATHS["claude"]
        path.parent.mkdir(parents=True)
        for raw in invalid:
            path.write_text(raw)
            result = self.cli("install", "--app", "claude")
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(json.loads(result.stdout)["installed"])
            self.assertEqual(path.read_text(), raw)
        cursor = self.home / PATHS["cursor"]
        cursor.parent.mkdir(parents=True)
        cursor.write_text('{"version":2,"hooks":{}}')
        self.assertNotEqual(self.cli("install", "--app", "cursor").returncode, 0)
        self.assertEqual(json.loads(cursor.read_text())["version"], 2)

    def test_command_quotes_script_paths_and_no_permission_output(self):
        self.cli("install", "--app", "codex")
        config = json.loads((self.home / PATHS["codex"]).read_text())
        entry = config["hooks"]["UserPromptSubmit"][-1]["hooks"][0]
        command = shlex.split(entry["command"])
        self.assertEqual(command[:2], ["/usr/bin/python3", str(SCRIPT.resolve())])
        self.assertEqual(entry["type"], "command")
        self.assertIn("--data-dir", command)

    def test_terminal_wrapper_propagates_status_and_does_not_store_arguments(self):
        for code, kind in [(0, "completed"), (7, "failed")]:
            command = [sys.executable, str(SCRIPT), "run", "--home", str(self.home),
                       "--data-dir", str(self.spool), "--title", "Build", "--",
                       sys.executable, "-c", "import sys; print('private output'); sys.exit(%d)" % code]
            result = subprocess.run(command, capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode, code)
            self.assertEqual(result.stdout, "private output\n")
            records = sorted([json.loads(p.read_text()) for p in self.spool.glob("*.json")], key=lambda x: x["timestamp"])
            self.assertEqual((records[-2]["kind"], records[-1]["kind"]), ("started", kind))
            self.assertEqual(records[-1]["appId"], "terminal")
            self.assertEqual(records[-1]["project"], "Build")
            self.assertNotIn("private output", json.dumps(records))

    def test_terminal_wrapper_records_cwd_and_repeated_explicit_results(self):
        work = self.home / "work"
        work.mkdir()
        results = [work / "one.txt", work / "two.txt"]
        command = [sys.executable, str(SCRIPT), "run", "--data-dir", str(self.spool),
                   "--title", "Build", "--result", str(results[0]), "--result", str(results[1]),
                   "--", sys.executable, "-c", "pass"]
        completed = subprocess.run(command, cwd=work, capture_output=True, text=True, timeout=10)
        self.assertEqual(completed.returncode, 0, completed.stderr)
        records = [json.loads(path.read_text()) for path in self.spool.glob("*.json")]
        self.assertEqual({record["workingDirectory"] for record in records}, {os.path.realpath(work)})
        self.assertEqual({tuple(record["resultPaths"]) for record in records}, {tuple(map(str, results))})

    def test_terminal_spool_failure_does_not_prevent_command(self):
        self.spool.write_text("cannot be a directory")
        result = subprocess.run([sys.executable, str(SCRIPT), "run", "--data-dir", str(self.spool),
                                 "--title", "Test", "--", sys.executable, "-c", "print('ran')"],
                                text=True, capture_output=True, timeout=10)
        self.assertEqual((result.returncode, result.stdout), (0, "ran\n"))

    def test_terminal_wrapper_reports_signal_cancellation(self):
        process = subprocess.Popen([sys.executable, str(SCRIPT), "run", "--data-dir", str(self.spool),
                                    "--title", "Sleep", "--", sys.executable, "-c", "import time; time.sleep(20)"])
        self.addCleanup(lambda: process.kill() if process.poll() is None else None)
        deadline = time.monotonic() + 3
        while not list(self.spool.glob("*.json")) and time.monotonic() < deadline:
            time.sleep(0.02)
        process.send_signal(signal.SIGTERM)
        self.assertEqual(process.wait(timeout=4), 128 + signal.SIGTERM)
        records = [json.loads(p.read_text()) for p in self.spool.glob("*.json")]
        self.assertIn("cancelled", [record["kind"] for record in records])

    def test_uninstall_preserves_other_commands_in_managed_group(self):
        self.cli("install", "--app", "codex")
        path = self.home / PATHS["codex"]
        config = json.loads(path.read_text())
        other = {"type": "command", "command": "user-command"}
        config["hooks"]["Stop"][0]["hooks"].append(other)
        path.write_text(json.dumps(config))
        self.cli("uninstall", "--app", "codex")
        self.assertEqual(json.loads(path.read_text())["hooks"], {"Stop": [{"hooks": [other]}]})

    def test_install_does_not_touch_conflicting_opencode_plugin(self):
        path = self.home / PATHS["opencode"]
        path.parent.mkdir(parents=True)
        path.write_text("export const UserPlugin = () => ({});\n")
        before = path.read_bytes()
        self.assertEqual(self.cli("install", "--app", "opencode").returncode, 1)
        self.assertEqual(self.cli("uninstall", "--app", "opencode").returncode, 1)
        self.assertEqual(path.read_bytes(), before)

    def test_opencode_plugin_real_loader_and_payload_privacy(self):
        node = shutil.which("node")
        if not node:
            self.skipTest("Node is not installed; Python adapter checks still run")
        self.assertEqual(self.cli("install", "--app", "opencode").returncode, 0)
        module = (self.home / PATHS["opencode"]).as_uri()
        script = """
import { pathToFileURL } from 'node:url';
import { readdir } from 'node:fs/promises';
const { HiddenIslandPlugin } = await import(MODULE_URL);
const hooks = await HiddenIslandPlugin({ directory: '/private/project' });
await hooks.event({event: {type:'session.created', properties:{info:{id:'sub',parentID:'main'}}}});
await hooks.event({event: {type:'session.status', properties:{sessionID:'sub',status:{type:'busy'}}}});
await hooks['chat.message']({sessionID:'main',messageID:'message-1'});
await hooks.event({event: {type:'session.status', properties:{sessionID:'main',status:{type:'busy'},prompt:'private prompt'}}});
await hooks['tool.execute.before']({sessionID:'main',tool:'read',args:{content:'private code'}});
await hooks.event({event: {type:'session.idle', properties:{sessionID:'main',output:'private output'}}});
for (let index = 0; index < 100; index++) {
  let files = [];
  try { files = (await readdir(SPOOL)).filter(path => path.endsWith('.json')); } catch {}
  if (files.length >= 4) break;
  await new Promise(resolve => setTimeout(resolve, 20));
}
""".replace("MODULE_URL", json.dumps(module)).replace("SPOOL", json.dumps(str(self.spool)))
        result = subprocess.run([node, "--input-type=module", "-e", script], capture_output=True, text=True, timeout=6)
        self.assertEqual(result.returncode, 0, result.stderr)
        events = [json.loads(path.read_text()) for path in self.spool.glob("*.json")]
        self.assertEqual(len(events), 4)
        self.assertEqual({event["sessionId"] for event in events}, {"main"})
        self.assertEqual({event["turnId"] for event in events}, {"message-1"})
        self.assertIn("started", {event["kind"] for event in events})
        self.assertEqual({event["phase"] for event in events}, {"thinking", "reading", "finished"})
        serialized = json.dumps(events)
        for secret in ("private prompt", "private code", "private output"):
            self.assertNotIn(secret, serialized)

    def test_uninstall_empty_config_keeps_original_bytes(self):
        path = self.home / PATHS["claude"]
        path.parent.mkdir(parents=True)
        path.write_text('{ "model": "user-model" }\n')
        before = path.read_bytes()
        self.assertEqual(self.cli("uninstall", "--app", "claude").returncode, 0)
        self.assertEqual(path.read_bytes(), before)

    def test_invalid_command_types_are_refused(self):
        path = self.home / PATHS["codex"]
        path.parent.mkdir(parents=True)
        raw = '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":false}]}]}}'
        path.write_text(raw)
        self.assertNotEqual(self.cli("install", "--app", "codex").returncode, 0)
        self.assertEqual(path.read_text(), raw)

    def test_compatible_editors_cannot_be_misidentified_as_claude(self):
        self.assertIsNone(self.bridge.normalize("claude", "Stop", {"session_id": "vs-session", "cwd": "/repo"}))
        self.assertIsNone(self.event("claude", "Stop", cursor_version="3.18.25", conversation_id="cursor-session"))

    def test_opencode_questions_have_explicit_waiting_and_resume_events(self):
        for event, kind in [("question.asked", "waiting"), ("question.replied", "activity"),
                            ("question.rejected", "activity")]:
            result = self.bridge.normalize("opencode", event, {"properties": {"sessionID": "oc-1"}})
            self.assertIsNotNone(result)
            self.assertEqual(result["kind"], kind)

    def test_ambiguous_and_nonstandard_json_are_not_rewritten(self):
        path = self.home / PATHS["claude"]
        path.parent.mkdir(parents=True)
        for raw in ['{"model":"first","model":"second"}', '{"custom":NaN}', '{"custom":Infinity}']:
            path.write_text(raw)
            self.assertEqual(self.cli("install", "--app", "claude").returncode, 1)
            self.assertEqual(path.read_text(), raw)

    def test_concurrent_installs_are_serialized_without_duplicate_hooks(self):
        with ThreadPoolExecutor(max_workers=6) as pool:
            results = list(pool.map(lambda _: self.cli("install", "--app", "cursor"), range(6)))
        self.assertTrue(all(result.returncode == 0 for result in results))
        config = json.loads((self.home / PATHS["cursor"]).read_text())
        self.assertTrue(all(len(entries) == 1 for entries in config["hooks"].values()))

    def test_opencode_error_then_idle_preserves_failure_until_next_prompt(self):
        node = shutil.which("node")
        if not node:
            self.skipTest("Node is not installed")
        self.assertEqual(self.cli("install", "--app", "opencode").returncode, 0)
        module = (self.home / PATHS["opencode"]).as_uri()
        script = """
import { readdir } from 'node:fs/promises';
const { HiddenIslandPlugin } = await import(MODULE_URL);
const hooks = await HiddenIslandPlugin({directory:'/project'});
await hooks['chat.message']({sessionID:'main',messageID:'turn-1'});
await hooks.event({event:{type:'session.error',properties:{sessionID:'main',error:{name:'APIError',data:{message:'private error'}}}}});
await hooks.event({event:{type:'session.status',properties:{sessionID:'main',status:{type:'idle'}}}});
await hooks.event({event:{type:'session.idle',properties:{sessionID:'main'}}});
await hooks['chat.message']({sessionID:'main',messageID:'turn-2'});
await hooks.event({event:{type:'session.status',properties:{sessionID:'main',status:{type:'busy'}}}});
await hooks.event({event:{type:'session.idle',properties:{sessionID:'main'}}});
for (let index = 0; index < 100; index++) {
  let files = [];
  try { files = (await readdir(SPOOL)).filter(path => path.endsWith('.json')); } catch {}
  if (files.length >= 5) break;
  await new Promise(resolve => setTimeout(resolve, 20));
}
""".replace("MODULE_URL", json.dumps(module)).replace("SPOOL", json.dumps(str(self.spool)))
        result = subprocess.run([node, "--input-type=module", "-e", script], capture_output=True, text=True, timeout=6)
        self.assertEqual(result.returncode, 0, result.stderr)
        events = sorted([json.loads(path.read_text()) for path in self.spool.glob("*.json")], key=lambda event: event["timestamp"])
        self.assertEqual([event["kind"] for event in events if event["turnId"] == "turn-1"], ["started", "failed"])
        self.assertEqual([event["kind"] for event in events if event["turnId"] == "turn-2"], ["started", "activity", "completed"])
        self.assertEqual(len({event["timestamp"] for event in events}), 5)
        self.assertNotIn("private error", json.dumps(events))

    def test_windsurf_uses_official_hook_working_directory_when_payload_omits_it(self):
        project = self.home / "work project"
        project.mkdir()
        result = subprocess.run([sys.executable, str(SCRIPT), "hook", "--app", "windsurf",
                                 "--event", "pre_user_prompt", "--data-dir", str(self.spool)],
                                input=json.dumps({"trajectory_id": "w1", "execution_id": "t1"}),
                                cwd=project, capture_output=True, text=True, timeout=6)
        self.assertEqual((result.returncode, result.stdout, result.stderr), (0, "", ""))
        event = json.loads(next(self.spool.glob("*.json")).read_text())
        self.assertEqual(event["project"], "work project")


if __name__ == "__main__":
    unittest.main()
