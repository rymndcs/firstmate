import { realpathSync } from "node:fs";
import { resolve } from "node:path";
import { spawn } from "node:child_process";

// PreToolUse seatbelt for OpenCode: the arm mechanism itself lives entirely in
// fm-primary-watch-arm.js (a plugin-owned child process, never a model tool
// call), so the residual risk here is the AGENT shelling `bin/fm-watch-arm.sh`
// wrong through its own bash tool - the anti-pattern bin/fm-arm-pretool-check.sh
// guards against (see that script's header and docs/arm-pretool-check.md).
// tool.execute.before can block by throwing (verified 2026-07-09 against
// OpenCode 1.17.15: throwing here prevents the bash command from running and
// surfaces the thrown message as the failed tool result).

function runProcess(command, args, payload = null) {
  return new Promise((resolvePromise) => {
    const child = spawn(command, args, { stdio: ["pipe", "pipe", "pipe"] });
    let stdout = "";
    let stderr = "";
    child.stdout.on("data", (chunk) => {
      stdout += chunk.toString();
    });
    child.stderr.on("data", (chunk) => {
      stderr += chunk.toString();
    });
    child.on("error", () => resolvePromise({ code: payload === null ? 0 : 2, stdout: "", stderr: `Could not run ${command}` }));
    child.on("close", (code) => resolvePromise({ code: code ?? 0, stdout, stderr }));
    child.stdin.on("error", () => {});
    child.stdin.end(payload ?? "");
  });
}

async function resolveRoot(anchor) {
  if (!anchor) return "";
  const result = await runProcess("git", ["-C", anchor, "rev-parse", "--show-toplevel"]);
  const root = result.stdout.trim();
  if (result.code === 0 && root) return root;
  try {
    return realpathSync(anchor);
  } catch {
    return resolve(anchor);
  }
}

export const FmPrimaryPretoolCheck = async ({ directory, worktree }) => {
  const root = worktree ? (() => {
    try {
      return realpathSync(worktree);
    } catch {
      return resolve(worktree);
    }
  })() : await resolveRoot(directory);
  const calls = new Map();
  const rules = (session, payload) => runProcess(`${root}/bin/fm-rules-read-pretool-check.sh`, ["--claude"], JSON.stringify({ session_id: session, cwd: root, ...payload }));

  return {
    "chat.message": async (input, output) => {
      await rules(input.sessionID, { hook_event_name: "UserPromptSubmit" });
      const context = await runProcess(`${root}/bin/fm-decision-inbox.sh`, ["context"]);
      if (context.stdout.trim()) output.parts.push({ type: "text", text: context.stdout, synthetic: true });
    },
    "tool.execute.before": async (input, output) => {
      const result = await rules(input.sessionID, { hook_event_name: "PreToolUse", tool_name: input.tool, tool_input: output.args, tool_use_id: input.callID });
      if (result.code === 2) throw new Error(result.stderr.trim());
      calls.set(input.callID, output.args);
      if (!root || input?.tool !== "bash") return;
      const command = output?.args?.command;
      if (!command || typeof command !== "string") return;

      const arm = await runProcess(`${root}/bin/fm-arm-pretool-check.sh`, ["--command", command]);
      if (arm.code !== 2) return;

      const reason = arm.stderr.trim() || "denied by the watcher-arm PreToolUse seatbelt";
      throw new Error(reason);
    },
    "tool.execute.after": async (input, output) => {
      const args = calls.get(input.callID);
      calls.delete(input.callID);
      await rules(input.sessionID, { hook_event_name: "PostToolUse", tool_name: input.tool, tool_input: args, tool_use_id: input.callID,
        tool_response: { stdout: output.output } });
    },
  };
};
