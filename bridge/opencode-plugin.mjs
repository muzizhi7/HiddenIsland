import { spawn } from "node:child_process";
import { performance } from "node:perf_hooks";

// The installer writes a .js loader because OpenCode scans .js/.ts plugin files.
export const createHiddenIslandPlugin = (options) => async ({ directory }) => {
  const childSessions = new Set();
  const turns = new Map();
  const failedTurns = new Set();
  const allowed = new Set([
    "session.status", "session.idle", "session.error", "session.deleted",
    "permission.asked", "permission.replied",
    "question.asked", "question.replied", "question.rejected",
  ]);
  const send = (event, payload) => {
    try {
      const timestamp = (performance.timeOrigin + performance.now()) / 1000;
      const turnId = turns.get(payload.properties?.sessionID);
      const child = spawn(options.python, [
        options.bridge, "hook", "--app", "opencode", "--event", event,
        "--owner", "hidden-island-v1", "--data-dir", options.dataDir,
      ], { stdio: ["pipe", "ignore", "ignore"] });
      child.on("error", () => {});
      child.stdin.on("error", () => {});
      child.stdin.end(JSON.stringify({ ...payload, turn_id: turnId, timestamp }));
      const timeout = setTimeout(() => child.kill(), 2000);
      timeout.unref();
      child.once("exit", () => clearTimeout(timeout));
      child.unref();
    } catch {
      // Observation must not reject or alter the source application's work.
    }
  };
  return {
    "chat.message": async (input) => {
      if (!input || childSessions.has(input.sessionID)) return;
      failedTurns.delete(input.sessionID);
      if (typeof input.messageID === "string") turns.set(input.sessionID, input.messageID);
      else turns.delete(input.sessionID);
      send("chat.message", { cwd: directory, properties: { sessionID: input.sessionID } });
    },
    event: async ({ event }) => {
      const properties = event?.properties;
      if (!properties || typeof properties !== "object") return;
      const info = properties.info;
      if (info?.parentID && info?.id) childSessions.add(info.id);
      const sessionID = properties.sessionID ?? info?.id;
      if (childSessions.has(sessionID) || !allowed.has(event.type)) return;
      if (event.type === "session.error") failedTurns.add(sessionID);
      const isIdle = event.type === "session.idle" || (event.type === "session.status" && properties.status?.type === "idle");
      if (isIdle && failedTurns.has(sessionID)) return;
      const payload = { cwd: directory, properties: { sessionID } };
      if (event.type === "session.status") payload.properties.status = { type: properties.status?.type };
      if (event.type === "session.error") payload.properties.error = { name: properties.error?.name };
      send(event.type, payload);
      if (event.type === "session.deleted") {
        turns.delete(sessionID);
        failedTurns.delete(sessionID);
      }
    },
    "tool.execute.before": async (input) => {
      if (!input || childSessions.has(input.sessionID)) return;
      send("tool.execute.before", { cwd: directory, tool_name: input.tool, properties: { sessionID: input.sessionID } });
    },
    "tool.execute.after": async (input) => {
      if (!input || childSessions.has(input.sessionID)) return;
      send("tool.execute.after", { cwd: directory, properties: { sessionID: input.sessionID } });
    },
  };
};
