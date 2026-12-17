#!/usr/bin/env python3
"""Local, observational Agent hooks. Only allowlisted metadata reaches disk."""

import argparse
from contextlib import contextmanager
from datetime import datetime
import fcntl
import json
import math
import os
from pathlib import Path
import re
import shlex
import signal
import stat
import subprocess
import sys
import tempfile
import time
import uuid


OWNER = "hidden-island-v1"
PLUGIN_HEADER = "// Hidden Island managed plugin v1\n"
MAX_INPUT = 1024 * 1024
APP_PATHS = {
    "codex": ".codex/hooks.json",
    "cursor": ".cursor/hooks.json",
    "claude": ".claude/settings.json",
    "gemini": ".gemini/settings.json",
    "windsurf": ".codeium/windsurf/hooks.json",
    "copilot": ".copilot/hooks/hidden-island.json",
    "opencode": ".config/opencode/plugins/hidden-island.js",
}
EVENTS = {
    "codex": ["UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "Stop", "SessionEnd"],
    "cursor": ["beforeSubmitPrompt", "preToolUse", "postToolUse", "postToolUseFailure", "preCompact", "stop", "sessionEnd"],
    "claude": ["UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest", "PreCompact", "Stop", "StopFailure", "SessionEnd"],
    "gemini": ["BeforeAgent", "BeforeTool", "AfterTool", "BeforeModel", "Notification", "PreCompress", "AfterAgent", "SessionEnd"],
    "windsurf": ["pre_user_prompt", "pre_read_code", "post_read_code", "pre_write_code", "post_write_code", "pre_run_command", "post_run_command", "pre_mcp_tool_use", "post_mcp_tool_use", "post_cascade_response"],
    "copilot": ["UserPromptSubmit", "PreToolUse", "PostToolUse", "PreCompact", "Stop"],
}
NESTED = {"codex", "claude", "gemini"}


def identifier(value):
    if isinstance(value, str) and re.fullmatch(r"[A-Za-z0-9_.:@/-]{1,256}", value):
        return value
    return None


def label(value):
    if not isinstance(value, str):
        return ""
    return "".join(c for c in value if c.isprintable())[:96].strip()


def local_path(value):
    if (not isinstance(value, str) or not value or len(value) > 4096 or "\0" in value
            or "://" in value or not os.path.isabs(value)):
        return None
    normalized = os.path.normpath(value)
    return normalized if len(normalized) <= 4096 else None


def local_paths(values):
    if not isinstance(values, list):
        return None
    result = []
    for value in values[:20]:
        normalized = local_path(value)
        if normalized and normalized not in result:
            result.append(normalized)
    return result


def source_time(value):
    if isinstance(value, str):
        try:
            value = datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp()
        except (ValueError, OverflowError):
            value = None
    if isinstance(value, (float, int)) and not isinstance(value, bool) and math.isfinite(value) and value > 0:
        return float(value)
    return time.time()


def tool_phase(name):
    if not isinstance(name, str):
        return "unknown"
    name = name.lower()
    if any(word in name for word in ("write", "edit", "patch", "replace", "create_file")):
        return "writing"
    if any(word in name for word in ("search", "grep", "glob", "fetch", "browse")):
        return "searching"
    if any(word in name for word in ("read", "list", "view", "open_file")):
        return "reading"
    if any(word in name for word in ("bash", "shell", "exec", "terminal", "command", "run")):
        return "running"
    return "unknown"


def normalize(app, event, payload):
    """Return one TaskEvent or None; raw content is never copied to the result."""
    if app not in APP_PATHS or not isinstance(payload, dict) or not isinstance(event, str):
        return None
    if payload.get("agent_id") or payload.get("subagent_id") or payload.get("is_subagent"):
        return None
    # Compatible editors also load Claude settings, but have their own adapters.
    if app == "claude" and (payload.get("cursor_version") or not isinstance(payload.get("transcript_path"), str)):
        return None
    kind, phase = None, "unknown"
    session, turn = payload.get("session_id"), payload.get("turn_id")
    cwd = payload.get("cwd")
    if app == "cursor":
        session, turn = payload.get("conversation_id"), payload.get("generation_id")
        roots = payload.get("workspace_roots")
        if not cwd and isinstance(roots, list) and roots:
            cwd = roots[0]
    elif app == "windsurf":
        session, turn = payload.get("trajectory_id"), payload.get("execution_id")
        tool_info = payload.get("tool_info")
        if not cwd and isinstance(tool_info, dict):
            cwd = tool_info.get("cwd")
    elif app == "opencode":
        props = payload.get("properties", {})
        if not isinstance(props, dict):
            return None
        info = props.get("info", {})
        session = props.get("sessionID")
        if not session and isinstance(info, dict):
            session = info.get("id")
        if isinstance(info, dict) and info.get("parentID"):
            return None
        turn = payload.get("turn_id")
        if event == "chat.message":
            kind, phase = "started", "thinking"
        elif event == "session.status":
            status = props.get("status", {})
            state = status.get("type") if isinstance(status, dict) else None
            kind, phase = {"busy": ("activity", "thinking"), "retry": ("activity", "thinking"),
                           "idle": ("completed", "finished")}.get(state, (None, "unknown"))
        elif event == "session.idle":
            kind, phase = "completed", "finished"
        elif event == "session.error":
            error = props.get("error", {})
            kind = "cancelled" if isinstance(error, dict) and error.get("name") == "MessageAbortedError" else "failed"
            phase = "finished"
        elif event == "session.deleted":
            kind, phase = "ended", "finished"
        elif event in ("permission.asked", "question.asked"):
            kind, phase = "waiting", "waiting"
        elif event in ("permission.replied", "question.replied", "question.rejected"):
            kind, phase = "activity", "thinking"
        elif event == "tool.execute.before":
            kind, phase = "activity", tool_phase(payload.get("tool_name"))
        elif event == "tool.execute.after":
            kind, phase = "activity", "thinking"

    if app != "opencode":
        if event not in EVENTS[app]:
            return None
        if event in ("UserPromptSubmit", "beforeSubmitPrompt", "BeforeAgent", "pre_user_prompt"):
            kind, phase = "started", "thinking"
        elif event in ("PermissionRequest",):
            kind, phase = "waiting", "waiting"
        elif event == "Notification":
            if payload.get("notification_type") == "ToolPermission":
                kind, phase = "waiting", "waiting"
        elif event in ("Stop", "AfterAgent", "post_cascade_response"):
            kind, phase = "completed", "finished"
        elif event == "StopFailure":
            kind, phase = "failed", "finished"
        elif event == "stop":
            kind = {"completed": "completed", "error": "failed", "aborted": "cancelled"}.get(payload.get("status"))
            phase = "finished"
        elif event in ("SessionEnd", "sessionEnd"):
            kind, phase = "ended", "finished"
        elif event in ("PreCompact", "preCompact", "PreCompress"):
            kind, phase = "activity", "compacting"
        elif event in ("PreToolUse", "preToolUse", "BeforeTool"):
            kind, phase = "activity", tool_phase(payload.get("tool_name"))
        elif event.startswith("pre_"):
            kind = "activity"
            phase = {"pre_read_code": "reading", "pre_write_code": "writing", "pre_run_command": "running"}.get(event, "unknown")
        else:
            kind, phase = "activity", "thinking"
    session = identifier(session)
    if kind is None or session is None:
        return None
    project = label(Path(cwd).name) if isinstance(cwd, str) else ""
    result = {"schemaVersion": 1, "eventId": str(uuid.uuid4()), "appId": app,
              "sessionId": session, "kind": kind, "phase": phase,
              "timestamp": source_time(payload.get("timestamp")), "project": project,
              "progress": None}
    if identifier(turn):
        result["turnId"] = turn
    working_directory = local_path(cwd)
    if working_directory:
        result["workingDirectory"] = working_directory
    result_paths = local_paths(payload.get("result_paths", payload.get("resultPaths")))
    if result_paths is not None:
        result["resultPaths"] = result_paths
    return result


def atomic_write(path, content, mode=0o600):
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    fd, temporary = tempfile.mkstemp(prefix=".hidden-island-", suffix=".tmp", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as output:
            os.fchmod(output.fileno(), mode)
            output.write(content)
            output.flush()
            os.fsync(output.fileno())
        os.replace(temporary, path)
    finally:
        try:
            os.unlink(temporary)
        except FileNotFoundError:
            pass


def emit_event(event, data_dir):
    if event is not None:
        path = Path(data_dir) / (str(uuid.uuid4()) + ".json")
        atomic_write(path, json.dumps(event, allow_nan=False, ensure_ascii=True).encode("utf-8"))


def safe_emit(event, data_dir):
    try:
        emit_event(event, data_dir)
    except (OSError, ValueError, TypeError):
        pass


def owned(command):
    if not isinstance(command, str):
        return False
    try:
        args = shlex.split(command)
        return (len(args) >= 3 and Path(args[1]).name == "island_bridge.py" and "hook" in args
                and any(args[i:i + 2] == ["--owner", OWNER] for i in range(len(args) - 1)))
    except ValueError:
        return False


def parse_json(raw):
    def object_pairs(pairs):
        result = {}
        for key, value in pairs:
            if key in result:
                raise ValueError("Duplicate JSON object fields are not supported.")
            result[key] = value
        return result
    def invalid_constant(_value):
        raise ValueError("Non-finite JSON values are not supported.")
    return json.loads(raw, object_pairs_hook=object_pairs, parse_constant=invalid_constant)


def load_config(path, app):
    if path.is_symlink():
        raise ValueError("Configuration is a symbolic link; edit it manually.")
    if not path.exists():
        return {}, None
    raw = path.read_bytes()
    try:
        config = parse_json(raw)
    except (ValueError, UnicodeDecodeError):
        raise ValueError("Configuration is not valid JSON; no changes were made.") from None
    if not isinstance(config, dict) or not isinstance(config.get("hooks", {}), dict):
        raise ValueError("Unsupported configuration structure; expected a hooks object.")
    if app == "cursor" and (type(config.get("version", 1)) is not int or config.get("version", 1) != 1):
        raise ValueError("Unsupported Cursor hooks version; expected version 1.")
    for entries in config.get("hooks", {}).values():
        if not isinstance(entries, list) or any(not isinstance(entry, dict) for entry in entries):
            raise ValueError("Unsupported hook event; expected an array of objects.")
        for entry in entries:
            if "hooks" in entry and (not isinstance(entry["hooks"], list) or any(not isinstance(hook, dict) for hook in entry["hooks"])):
                raise ValueError("Unsupported nested hook group.")
            if app in NESTED and "hooks" not in entry:
                raise ValueError("Unsupported hook group; expected a hooks array.")
            for hook in entry.get("hooks", [entry]):
                if "command" in hook and not isinstance(hook["command"], str):
                    raise ValueError("Unsupported hook command; expected a string.")
    return config, raw


def strip_owned(config):
    for event, entries in list(config.get("hooks", {}).items()):
        kept = []
        for entry in entries:
            if "hooks" in entry:
                hooks = [hook for hook in entry["hooks"] if not owned(hook.get("command"))]
                if hooks == entry["hooks"]:
                    kept.append(entry)
                elif hooks:
                    kept.append({**entry, "hooks": hooks})
            elif not owned(entry.get("command")):
                kept.append(entry)
        if kept or kept == entries:
            config["hooks"][event] = kept
        else:
            del config["hooks"][event]


def has_all_hooks(config, app):
    return all(any(owned(hook.get("command")) for entry in config.get("hooks", {}).get(event, [])
                   for hook in (entry.get("hooks", []) if "hooks" in entry else [entry])) for event in EVENTS[app])


def config_path(app, home):
    if app not in APP_PATHS:
        raise ValueError("Unsupported app identifier.")
    return Path(home) / APP_PATHS[app]


def status(app, home):
    info = {"installed": False, "appId": app, "configPath": "", "needsTrust": False,
            "message": "Not installed.", "verification": "protocol-tested"}
    if app == "terminal":
        info["message"] = "Use the run command to track a terminal process. No hook installation is needed."
        return info
    try:
        path = config_path(app, home)
        info["configPath"] = str(path)
        if app == "opencode":
            info["installed"] = path.is_file() and path.read_text().startswith(PLUGIN_HEADER)
        else:
            config, _ = load_config(path, app)
            info["installed"] = has_all_hooks(config, app)
        if info["installed"]:
            info["needsTrust"] = app == "codex"
            info["message"] = ("Hook configuration installed. Review and trust it with /hooks in Codex; awaiting a real event."
                               if app == "codex" else "Hook configuration installed; awaiting a real event. Restart the source app if needed.")
            if app == "copilot":
                info["message"] += " Requires a VS Code version supporting ~/.copilot/hooks; workspace hooks may take precedence."
    except (OSError, ValueError, UnicodeError) as error:
        info["error"] = type(error).__name__
        info["message"] = str(error)
    return info


@contextmanager
def config_lock(path):
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with open(path.parent / ".hidden-island.lock", "a") as lock:
        deadline = time.monotonic() + 2
        while True:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if time.monotonic() >= deadline:
                    raise ValueError("Another installation is in progress; try again.") from None
                time.sleep(0.025)
        try:
            yield
        finally:
            fcntl.flock(lock, fcntl.LOCK_UN)


def replace_config(path, content, original):
    current = path.read_bytes() if path.exists() else None
    if current != original:
        raise ValueError("Configuration changed during installation; try again.")
    if current == content:
        return
    mode = stat.S_IMODE(path.stat().st_mode) if current is not None else 0o600
    if original is not None:
        backup = path.with_name(path.name + ".hidden-island-" + uuid.uuid4().hex + ".bak")
        atomic_write(backup, original)
    if content is None:
        path.unlink(missing_ok=True)
    else:
        atomic_write(path, content, mode)


def configure(app, action, home, data_dir):
    path = config_path(app, home)
    with config_lock(path):
        if app == "opencode":
            if path.is_symlink():
                raise ValueError("Plugin path is a symbolic link; no changes were made.")
            original = path.read_bytes() if path.exists() else None
            if original is not None and not original.startswith(PLUGIN_HEADER.encode()):
                raise ValueError("Plugin path already contains an unmanaged file; no changes were made.")
            content = None
            if action == "install":
                module = Path(__file__).with_name("opencode-plugin.mjs").resolve()
                if not module.is_file():
                    raise ValueError("OpenCode plugin resource is missing.")
                options = {"python": "/usr/bin/python3", "bridge": str(Path(__file__).resolve()), "dataDir": str(data_dir)}
                text = (PLUGIN_HEADER + "import { createHiddenIslandPlugin } from " + json.dumps(module.as_uri()) + ";\n"
                        + "export const HiddenIslandPlugin = createHiddenIslandPlugin(" + json.dumps(options) + ");\n")
                content = text.encode("utf-8")
            replace_config(path, content, original)
        else:
            config, original = load_config(path, app)
            strip_owned(config)
            if action == "install":
                if app == "cursor":
                    config["version"] = 1
                config.setdefault("hooks", {})
                for event in EVENTS[app]:
                    args = ["/usr/bin/python3", str(Path(__file__).resolve()), "hook", "--app", app,
                            "--event", event, "--owner", OWNER, "--data-dir", str(data_dir)]
                    hook = {"type": "command", "command": " ".join(shlex.quote(arg) for arg in args)}
                    if app == "windsurf":
                        hook = {"command": hook["command"], "show_output": False}
                    elif app != "cursor":
                        hook["timeout"] = 2000 if app == "gemini" else 3
                    entry = {"hooks": [hook]} if app in NESTED else hook
                    config["hooks"].setdefault(event, []).append(entry)
            content = (json.dumps(config, indent=2, ensure_ascii=True) + "\n").encode("utf-8")
            if original is None and action == "uninstall":
                return status(app, home)
            # Keep byte-for-byte idempotence when only formatting differs.
            if original is None or json.loads(original) != config:
                replace_config(path, content, original)
    return status(app, home)


def run_command(args, data_dir):
    command = args.command[1:] if args.command[:1] == ["--"] else args.command
    if not command:
        return 2
    task = {"schemaVersion": 1, "appId": "terminal", "sessionId": str(uuid.uuid4()),
            "project": label(args.title) or "Terminal", "progress": None,
            "workingDirectory": os.path.normpath(str(Path.cwd()))}
    results = local_paths(args.result)
    if results:
        task["resultPaths"] = results
    def emit(kind, phase):
        safe_emit({**task, "eventId": str(uuid.uuid4()), "kind": kind, "phase": phase, "timestamp": time.time()}, data_dir)
    emit("started", "running")
    child = None
    interrupted = []
    old_handlers = {}
    def forward(signum, _frame):
        interrupted.append(signum)
        if child is not None:
            try:
                child.send_signal(signum)
            except ProcessLookupError:
                pass
    try:
        for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            old_handlers[sig] = signal.signal(sig, forward)
        child = subprocess.Popen(command)
        for sig in interrupted:
            child.send_signal(sig)
        code = child.wait()
        if code < 0 or interrupted:
            emit("cancelled", "finished")
        else:
            emit("completed" if code == 0 else "failed", "finished")
        return 128 - code if code < 0 else code
    except FileNotFoundError:
        emit("failed", "finished")
        return 127
    except OSError:
        emit("failed", "finished")
        return 126
    finally:
        for sig, handler in old_handlers.items():
            signal.signal(sig, handler)


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    is_hook = bool(argv and argv[0] == "hook")
    parser = argparse.ArgumentParser(description="Hidden Island local event bridge")
    subparsers = parser.add_subparsers(dest="action", required=True)
    for action in ("hook", "install", "uninstall", "status", "run"):
        sub = subparsers.add_parser(action)
        sub.add_argument("--home", type=Path, default=Path.home())
        sub.add_argument("--data-dir", type=Path)
        if action != "run":
            sub.add_argument("--app", required=action != "status")
        if action == "hook":
            sub.add_argument("--event", required=True)
            sub.add_argument("--owner")
        if action == "run":
            sub.add_argument("--title", required=True)
            sub.add_argument("--result", action="append", default=[])
            sub.add_argument("command", nargs=argparse.REMAINDER)
    try:
        if is_hook:
            # Parsing errors and runtime faults must never become hook control output.
            from contextlib import redirect_stderr, redirect_stdout
            with open(os.devnull, "w") as sink, redirect_stderr(sink), redirect_stdout(sink):
                try:
                    args = parser.parse_args(argv)
                    raw = sys.stdin.buffer.read(MAX_INPUT + 1)
                    if len(raw) <= MAX_INPUT:
                        data_dir = args.data_dir or args.home / "Library/Application Support/HiddenIsland/events"
                        event = normalize(args.app, args.event, parse_json(raw))
                        if event and args.app == "windsurf" and not event["project"]:
                            event["project"] = label(Path.cwd().name)
                        safe_emit(event, data_dir)
                except (Exception, SystemExit):
                    pass
            return 0
        args = parser.parse_args(argv)
        data_dir = args.data_dir or args.home / "Library/Application Support/HiddenIsland/events"
        if args.action == "run":
            return run_command(args, data_dir)
        if args.action == "status":
            result = status(args.app, args.home) if args.app else [status(app, args.home) for app in list(APP_PATHS) + ["terminal"]]
        else:
            try:
                result = configure(args.app, args.action, args.home, data_dir)
            except (OSError, ValueError, UnicodeError) as error:
                result = status(args.app, args.home)
                result.update(error=type(error).__name__, message=str(error))
                print(json.dumps(result, ensure_ascii=True))
                return 1
        print(json.dumps(result, ensure_ascii=True))
        return 0
    except BrokenPipeError:
        return 0


if __name__ == "__main__":
    sys.exit(main())
