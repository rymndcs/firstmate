// Firstmate primary-seat adapter for omp (docs/supervision-protocols/omp.md).
// omp auto-discovers this file from <cwd>/.omp/extensions when the primary is
// launched from the repo root. It wires the shared owners onto omp's native
// extension events; each owner script keeps its own decision and is inert
// outside the real primary checkout:
//   session_start -> bin/fm-sessionstart-nudge.sh (docs/sessionstart-nudge.md)
//   tool_call     -> bin/fm-cd-pretool-check.sh, bin/fm-arm-pretool-check.sh
//                    (docs/cd-guard.md, docs/arm-pretool-check.md)
//   session_stop  -> bin/fm-turnend-guard.sh (docs/turnend-guard.md)
//   input, before_agent_start, message_end, tool_result, agent_end
//                 -> bin/fm-request.sh, captain request tracking
//   assistant_message -> bin/fm-ticket-owner-check.sh (docs/ticket-owner-guard.md)
// omp runs no .claude/settings.json command hooks, so these are the only
// firstmate hooks an omp primary gets.
import { execFileSync, spawn, spawnSync } from "node:child_process";
import { createHash, randomUUID } from "node:crypto";
import { mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import type { ExtensionAPI, ExtensionContext } from "@oh-my-pi/pi-coding-agent";

type LockOwnership = "owned" | "missing" | "other";
type RunResult = { code: number; exited: boolean; stdout: string; stderr: string };
// One record per agent loop: whether session_stop already ran its inbox check.
// omp can abandon a slow session_stop, so a late result must reach only its own loop.
type Loop = { inboxChecked: boolean };
type Loops = { current: Loop };

const extensionFile = fileURLToPath(import.meta.url);
const root = resolve(dirname(extensionFile), "../..");
const fmHome = process.env.FM_HOME || process.env.FM_ROOT_OVERRIDE || root;
const state = process.env.FM_STATE_OVERRIDE || `${fmHome}/state`;
const marker = `${state}/.omp-extension-loaded`;
const extensionVersion = `sha256:${createHash("sha256").update(readFileSync(extensionFile)).digest("hex")}`;
// omp injects OMPCODE=1 only into its bash-tool environment, not into its own
// process environment, so set it for every owner script launched from here.
const childEnv = { ...process.env, OMPCODE: "1" };

function parentPid(pid: string): string {
  const result = spawnSync("ps", ["-o", "ppid=", "-p", pid], { encoding: "utf8" });
  if (result.status !== 0) return "";
  return result.stdout.trim();
}

function pidAlive(pid: string): boolean {
  try {
    process.kill(Number(pid), 0);
    return true;
  } catch {
    return false;
  }
}

function lockOwnership(): LockOwnership {
  let lockPid = "";
  try {
    lockPid = readFileSync(`${state}/.lock`, "utf8").trim();
  } catch {
    return "missing";
  }
  if (!/^[0-9]+$/.test(lockPid) || lockPid === "1") return "other";
  let pid = String(process.pid);
  for (let i = 0; i < 8; i += 1) {
    if (pid === lockPid) return "owned";
    pid = parentPid(pid);
    if (!pid || pid === "1") break;
  }
  return pidAlive(lockPid) ? "other" : "missing";
}

// bin/fm-session-start.sh compares this marker against the lock holder and the
// current file hash to report an omp primary that did not load this extension.
// A fresh home has no state/ until bin/fm-lock.sh runs, which is after this
// session_start, so create it rather than skip the marker.
function markLoaded(): void {
  if (lockOwnership() === "other") return;
  try {
    mkdirSync(state, { recursive: true });
    writeFileSync(marker, `${extensionVersion}\n${process.pid}\n`);
  } catch {
  }
}

function run(script: string, args: string[], stdin: string | null): Promise<RunResult> {
  const { promise, resolve: done } = Promise.withResolvers<RunResult>();
  const child = spawn(`${root}/bin/${script}`, args, {
    env: childEnv,
    stdio: [stdin === null ? "ignore" : "pipe", "pipe", "pipe"],
  });
  let stdout = "";
  let stderr = "";
  child.stdout?.setEncoding("utf8").on("data", (chunk) => {
    stdout += chunk;
  });
  child.stderr?.on("data", (chunk) => {
    stderr += chunk.toString();
  });
  child.on("error", (error) => done({ code: 0, exited: false, stdout: "", stderr: `bin/${script} could not run: ${error.message}` }));
  child.on("close", (code) => done({ code: code ?? 0, exited: code !== null, stdout, stderr }));
  // A script that exits without reading its input must not crash omp.
  child.stdin?.on("error", () => {});
  if (stdin !== null) child.stdin?.end(stdin);
  return promise;
}

function runSessionstartNudge(): string {
  const result = spawnSync(`${root}/bin/fm-sessionstart-nudge.sh`, [], { encoding: "utf8", env: childEnv });
  if (result.status !== 0) return "";
  return result.stdout.trim();
}

function isMainAgent(ctx: unknown): boolean {
  if (!ctx || typeof ctx !== "object" || !("agent" in ctx)) return true;
  const agent = ctx.agent;
  return !(agent && typeof agent === "object" && "kind" in agent && agent.kind === "sub");
}

function bashCommand(input: unknown): string {
  if (!input || typeof input !== "object" || !("command" in input)) return "";
  return typeof input.command === "string" ? input.command : "";
}

type StowReceipt = {
  effectiveBudgetTokens: string;
  totalTokensBefore: string;
  totalTokensAfter: string;
  actions: Record<string, string>;
};

type Request = {
  nonce: string;
  session: string;
  readyAt?: number;
  handoff?: string;
  submitting?: boolean;
  scheduled?: boolean;
  resolved?: boolean;
  switching?: boolean;
  transition?: string;
};

function resetTrigger(nonce: string): string {
  return `\x1b[200~\x1b[?9001;${nonce.replaceAll("-", "").match(/.{4}/g)!.map(part => parseInt(part, 16)).join(";")}~\x1b[201~`;
}

function registerWatchReset(pi: ExtensionAPI, root: string, home: string, state: string) {
  const env = { ...process.env, FM_HOME: home, FM_STATE_OVERRIDE: state, OMPCODE: "1" };
  let request: Request | undefined;
  let attempt: Request | undefined;
  const armedJobs = new Set<string>();
  const asyncCalls = new Map<string, string>();
  let removeInputListener: (() => void) | undefined;
  const fresh = () => request?.readyAt !== undefined && Date.now() - request.readyAt < 30_000;
  const sessionId = (ctx: ExtensionContext) => ctx.sessionManager.getSessionId();
  const main = (ctx: ExtensionContext) => ctx?.agent?.kind === "main" && ctx.mode === "tui";
  const checkRefusal = () => {
    markLoaded();
    const result = spawnSync(`${root}/bin/fm-omp-reset-submit.sh`, ["check", String(process.pid)], { env, encoding: "utf8" });
    if (result.status === 0) return undefined;
    return result.stderr?.trim().split("\n").at(-1) || "the primary ownership check failed";
  };
  const budget = () => {
    const result = spawnSync(`${root}/bin/fm-startup-memory-budget.sh`, ["report"], { env, encoding: "utf8" });
    if (result.status !== 0 || !/^budget_status=within-budget$/m.test(result.stdout)
      || /^exception=/m.test(result.stdout)) return undefined;
    const effectiveBudgetTokens = result.stdout.match(/^effective_budget_tokens=([1-9][0-9]*)$/m)?.[1];
    const totalTokensAfter = result.stdout.match(/^total_estimated_tokens=(0|[1-9][0-9]*)$/m)?.[1];
    return effectiveBudgetTokens && totalTokensAfter !== undefined ? { effectiveBudgetTokens, totalTokensAfter } : undefined;
  };
  const mainRefusal = (ctx: ExtensionContext) =>
    main(ctx) ? undefined : "this tool works only in the main interactive omp session";
  const readinessRefusal = (ctx: ExtensionContext) => {
    const notMain = mainRefusal(ctx);
    if (notMain) return notMain;
    const ownership = checkRefusal();
    if (ownership) return ownership;
    if (ctx.hasPendingMessages()) return "input is queued for this session; handle it first";
    if (ctx.ui.getEditorText().trim() !== "") return "the composer holds a draft; handle it first";
    const jobs = ctx.getAsyncJobSnapshot();
    if (jobs === null) return undefined;
    const others = jobs.running.filter(job => !armedJobs.has(job.id)).map(job => job.id);
    if (others.length) return `async job ${others.join(", ")} is still running and is not this session's confirmed watcher arm; leave it to the supervision protocol and prepare again at a later transition`;
    if (jobs.delivery.queued !== 0 || jobs.delivery.delivering || jobs.delivery.pendingJobIds.length !== 0) {
      return "an async job result is still waiting for delivery; handle it first";
    }
    return undefined;
  };
  const available = (ctx: ExtensionContext) => readinessRefusal(ctx) === undefined;
  const latestArm = (ctx: ExtensionContext): { job: string } | { refusal: string } => {
    let sourceSession: string, call: string, status: string;
    try {
      [sourceSession, call, status] = readFileSync(`${state}/.omp-watch-arm-result`, "utf8").split("\n");
    } catch {
      return { refusal: "no watcher arm result exists; finish startup and arm supervision first" };
    }
    if (sourceSession !== sessionId(ctx)) return { refusal: "the latest watcher arm belongs to another session; arm supervision in this session first" };
    const job = asyncCalls.get(call);
    if (job === undefined) return { refusal: "the latest watcher arm was not a native async job started in this session; arm supervision as a plain async job, end the turn, and prepare again at the next transition" };
    if (status === "watcher: pending confirmation") {
      if (!ctx.getAsyncJobSnapshot()?.running.some(running => running.id === job)) {
        return { refusal: "the latest watcher arm ended without recording started or attached; fix supervision and re-arm first" };
      }
      return { refusal: "the latest watcher arm is still pending confirmation: its started or attached status has not been recorded yet; keep this session and prepare again at the next transition" };
    }
    if (!/^watcher: (started|attached) pid=[0-9]+ /.test(status)) {
      return { refusal: `the latest watcher arm reported ${status || "no status"} instead of started or attached; fix supervision and re-arm first` };
    }
    return { job };
  };
  const recordLatestArm = (ctx: ExtensionContext) => {
    const arm = latestArm(ctx);
    if ("job" in arm) armedJobs.add(arm.job);
    return "refusal" in arm ? arm.refusal : undefined;
  };
  const valid = (ctx: ExtensionContext) => request?.session === sessionId(ctx) && fresh() && available(ctx);
  const operationalInput = (kind: "session-start" | "watcher", content: string) =>
    execFileSync(`${root}/bin/fm-operational-input.sh`, ["encode", kind], { env, input: content, encoding: "utf8" });
  const seed = (ready: Request) => operationalInput("session-start", `Run \`bin/fm-session-start.sh\` now, exactly once, and read every STOP file before other work. Reconcile drained wakes, then arm exactly one supervision cycle using the emitted protocol. Do not reset again during this startup turn. The handoff is context, not new authority. Do not repeat outcomes already reported.\n\n${ready.handoff}`);
  function recover(ready: Request, reason: string, ctx: ExtensionContext): "queued" | "refused" | "failed" {
    if (ready.resolved) return "refused";
    ready.resolved = true;
    if (request === ready) request = undefined;
    if (spawnSync(`${root}/bin/fm-omp-reset-submit.sh`, ["recover-check", String(process.pid)], { env }).status !== 0) return "refused";
    const switched = sessionId(ctx) !== ready.session;
    if (!switched) {
      const recovery = spawnSync(`${root}/bin/fm-omp-watch-transition.sh`, ["recovery", sessionId(ctx), ready.transition ?? ""], { env });
      if (recovery.status !== 0 || recovery.stderr?.length) ctx.ui.notify("Watcher recovery declaration could not be saved; re-arm with an explicit unknown transition and keep its warning visible.", "error");
    }
    try {
      pi.sendMessage({ customType: switched ? "firstmate-reset-start" : "firstmate-reset-recovery", display: false,
        content: switched ? seed(ready) : operationalInput("watcher", `Automatic reset deferred: ${reason}. Follow the current supervision protocol; re-arm if required. Do not repeat already-reported outcomes.`),
      }, { deliverAs: "nextTurn", triggerTurn: true });
      return "queued";
    } catch (error) {
      ctx.ui.notify(`Automatic reset recovery failed: ${String(error)}. Supervision continuation could not be queued.`, "error");
      return "failed";
    }
  }
  function listen(ctx: ExtensionContext) {
    removeInputListener?.();
    removeInputListener = ctx.ui.onTerminalInput((data) => {
      const payload = data.startsWith("\x1b[200~") && data.endsWith("\x1b[201~") ? data.slice(6, -6) : data;
      if (/^\x1b\[\?9001;[0-9;]+~$/.test(payload)) {
        const ready = attempt;
        if (!ready || data !== resetTrigger(ready.nonce) || ready.resolved) return { consume: true };
        if (request !== ready || !valid(ctx) || !ctx.isIdle()) {
          recover(ready, "input changed before native submission", ctx);
          return { consume: true };
        }
        // No await or external write can interleave the empty check and Enter.
        ctx.ui.setEditorText(`/fm-reset ${ready.nonce}`);
        return { data: "\r" };
      }
      request = undefined;
    });
  }
  function schedule(ready: Request, ctx: ExtensionContext) {
    if (ready.scheduled) return;
    ready.scheduled = true;
    attempt = ready;
    ctx.setTimeout(() => {
      if (!ready.switching) recover(ready, "reset command was not acknowledged", ctx);
    }, 30_000);
    const submit = async () => {
      if (ready.resolved || ready.switching) return;
      if (request !== ready || !valid(ctx)) {
        recover(ready, "readiness cancelled before command submission", ctx);
        return;
      }
      if (!ctx.isIdle()) {
        ctx.setTimeout(submit, 100);
        return;
      }
      if (ctx.ui.getEditorText() !== "") ctx.ui.setEditorText("");
      ready.submitting = true;
      const status = await new Promise<number>((done) => {
        const child = spawn(`${root}/bin/fm-omp-reset-submit.sh`, ["submit", ready.nonce, String(process.pid)], { env, stdio: "ignore" });
        child.on("error", () => done(1));
        child.on("close", code => done(code ?? 1));
      });
      if (!ready.switching && (status !== 0 || request !== ready || !valid(ctx))) {
        recover(ready, "primary composer refused command submission", ctx);
      }
    };
    ctx.setTimeout(submit, 0);
  }
  function save(handoff: string, sourceSession: string) {
    const file = `${state}/.omp-reset-handoff.json`;
    const temporary = `${file}.${randomUUID()}`;
    writeFileSync(temporary, JSON.stringify({ sourceSession, handoff }) + "\n", { mode: 0o600, flag: "wx" });
    renameSync(temporary, file);
  }
  const result = (text: string, isError?: true, nonce?: string, stowReceipt?: StowReceipt) => ({
    content: [{ type: "text" as const, text }],
    details: { nonce, ...(stowReceipt ? { stowReceipt, budgetVerified: true } : {}) }, ...(isError ? { isError } : {}),
  });
  const memoryFiles = ["data/captain.md", "data/captain-shared.md", "data/learnings.md"];
  const actions = ["unchanged", "added", "rewritten", "pruned", "routed"] as const;
  const fileAction = pi.zod.enum(actions);

  pi.registerTool({
    name: "firstmate_watch_reset",
    label: "Stow before watching",
    description: "In normal mode only, before re-arming omp supervision when only keeping watch and context usage is above 40%: prepare, complete the returned stow skill, then ready with its stowReceipt, a compact durable handoff and true stowComplete, onlyKeepingWatch and pendingQuestionsRecorded attestations. pendingQuestionsRecorded confirms every unanswered captain question is durably recorded in the home's decision inbox or backlog, or as a mockup question with an open captain decision hold; none lives only in chat or the handoff. Receipt token counts are decimal strings from the before/after budget reports; the actions object records one Completion receipt action per memory file. Never call ready after stow fails.",
    parameters: pi.zod.object({
      action: pi.zod.enum(["prepare", "ready", "cancel"]),
      nonce: pi.zod.string().optional(),
      stowComplete: pi.zod.boolean().optional(),
      onlyKeepingWatch: pi.zod.boolean().optional(),
      pendingQuestionsRecorded: pi.zod.boolean().optional(),
      stowReceipt: pi.zod.object({
        effectiveBudgetTokens: pi.zod.string(),
        totalTokensBefore: pi.zod.string(),
        totalTokensAfter: pi.zod.string(),
        actions: pi.zod.object({
          "data/captain.md": fileAction,
          "data/captain-shared.md": fileAction,
          "data/learnings.md": fileAction,
        }),
      }).optional(),
      handoff: pi.zod.string().max(4000).optional(),
    }),
    async execute(_id, params, _signal, _update, ctx) {
      if (params.action === "cancel") {
        request = undefined;
        return result("Reset cancelled. Continue the current supervision protocol.");
      }
      if (params.action === "prepare") {
        const usage = ctx?.getContextUsage?.();
        if (!usage || !(usage.percent > 40)) {
          request = undefined;
          return result("Reset unavailable: context usage must be above 40%. At 40% or below, or when usage is unavailable, do a plain re-arm instead; keep this session without stowing or clearing.", true);
        }
      }
      const refusal = mainRefusal(ctx) ?? recordLatestArm(ctx) ?? readinessRefusal(ctx);
      if (refusal) {
        request = undefined;
        return result(`Reset unavailable: ${refusal}. Continue supervision in this session.`, true);
      }
      if (params.action === "prepare") {
        const identity = spawnSync(`${root}/bin/fm-omp-watch-transition.sh`, ["identity", sessionId(ctx)], { env, encoding: "utf8" });
        request = { nonce: randomUUID(), session: sessionId(ctx), transition: identity.status === 0 ? identity.stdout.trim() : undefined };
        return result(`Readiness nonce: ${request.nonce}. Complete this stow skill now. Report its full Completion receipt; only then call ready with that stowReceipt as defined by the tool schema, the nonce and a short handoff containing durable open-thread pointers, already-reported outcomes, and the next supervision action.\n\n${readFileSync(`${root}/.agents/skills/stow/SKILL.md`, "utf8")}`, undefined, request.nonce);
      }
      const prepared = request;
      request = undefined;
      const receipt = params.stowReceipt;
      const measured = budget();
      if (!prepared || prepared.nonce !== params.nonce || prepared.session !== sessionId(ctx)
        || params.stowComplete !== true || params.onlyKeepingWatch !== true || params.pendingQuestionsRecorded !== true
        || !params.handoff?.trim() || params.handoff.length > 4000
        || !receipt || !/^(0|[1-9][0-9]*)$/.test(receipt.totalTokensBefore)
        || !memoryFiles.every(file => actions.some(action => action === receipt.actions?.[file]))
        || !measured || receipt.effectiveBudgetTokens !== measured.effectiveBudgetTokens
        || receipt.totalTokensAfter !== measured.totalTokensAfter || !available(ctx)) {
        return result("Stow or readiness incomplete: stowComplete, onlyKeepingWatch and pendingQuestionsRecorded must all be true, with a valid nonce, handoff and stowReceipt. Keep this session and resume supervision; prepare again after resolving the problem.", true);
      }
      save(params.handoff, prepared.session);
      request = { ...prepared, readyAt: Date.now(), handoff: params.handoff };
      schedule(request, ctx);
      return result("Reset ready. End this turn now instead of re-arming. The extension will submit the registered reset command only while idle with no pending input. On cancellation, retain this session and continue supervision.", undefined, prepared.nonce, receipt);
    },
  });

  const beginSession = (_event: unknown, ctx: ExtensionContext) => {
    if (!main(ctx)) return;
    request = undefined;
    armedJobs.clear();
    asyncCalls.clear();
    listen(ctx);
  };
  pi.on("session_start", beginSession);
  pi.on("session_switch", beginSession);
  pi.on("input", (event, ctx) => {
    if (!main(ctx)) return;
    if (request?.submitting && event.text === `/fm-reset ${request.nonce}`) return;
    request = undefined;
  });
  pi.on("tool_call", (event, ctx) => {
    if (!main(ctx) || event.toolName === "firstmate_watch_reset") return;
    if (event.toolName === "bash") recordLatestArm(ctx);
    if (request?.readyAt !== undefined) request = undefined;
  });
  pi.on("tool_result", (event, ctx) => {
    if (!main(ctx) || event.isError || event.toolName !== "bash") return;
    const async = event.details?.async;
    if (async?.state === "running" && ctx.getAsyncJobSnapshot()?.running.some(job => job.id === async.jobId)) {
      asyncCalls.set(event.toolCallId, async.jobId);
    }
  });

  pi.registerCommand("fm-reset", {
    description: "Consume a fresh completed-stow attestation and start a seeded session",
    async handler(args, ctx) {
      const ready = request?.nonce === args ? request : attempt?.nonce === args ? attempt : undefined;
      if (!ready || ready.resolved) return;
      if (request !== ready || !budget() || !valid(ctx) || !ctx.isIdle()) {
        recover(ready, "reset command no longer matches fresh readiness", ctx);
        return;
      }
      request = undefined;
      ready.switching = true;
      asyncCalls.clear();
      try {
        const switched = await ctx.newSession({
          parentSession: ctx.sessionManager.getSessionFile(),
          setup: async (sm) => {
            sm.appendMessage({ role: "user", content: [{ type: "text", text: seed(ready) }], timestamp: Date.now() });
          },
        });
        if (switched.cancelled) {
          listen(ctx);
          recover(ready, "session switch cancelled", ctx);
          return;
        }
        pi.sendMessage({ customType: "firstmate-reset-start", display: false,
          content: seed(ready),
        }, { deliverAs: "nextTurn", triggerTurn: true });
        ready.resolved = true;
      } catch (error) {
        listen(ctx);
        const recovery = recover(ready, `session switch failed: ${String(error)}`, ctx);
        if (recovery !== "failed") {
          ctx.ui.notify(`Automatic reset failed: ${String(error)}.${recovery === "queued" ? " Supervision recovery requested." : ""}`, "error");
        }
      }
    },
  });

  return {
    pending(ctx: ExtensionContext) {
      if (!request?.readyAt || !valid(ctx)) return false;
      schedule(request, ctx);
      return true;
    },
  };
}

// Slash commands omp 19.4.9 always runs itself, so they never reach the model:
// the first group with or without arguments, the second only bare, because omp
// sends some of those to the model as text when words follow. Leave out any
// command that can pass words on (/queue, /force, /plan).
// omp ends an extension command such as /fm-reset only at a space, and sends
// "/fm-reset: ..." to the model.
const ompOnlyCommand = new RegExp(`^/(?:fm-reset(?: |$)|(?:${[
  "model", "models", "switch", "effort", "slow", "sampling", "rename", "usage", "memory", "jobs",
  "session", "mcp", "export", "dump", "stats", "changelog", "move", "cd", "shake", "pin", "unpin",
].join("|")})(?:[\\s:]|$)|(?:${[
  "new", "delete", "settings", "compact", "handoff", "clear", "fresh", "context", "copy", "open", "login", "logout", "debug", "resume",
  "fork", "branch", "rewind", "tree", "hotkeys", "tools", "extensions", "status", "agents", "hub", "subagents", "skills",
].join("|")})$)`);

// Captain request tracking; bin/fm-request.sh owns every rule, this only maps
// omp's events onto it. Text is recorded when typed, before omp can queue or
// drop it. A command-line prompt is recorded at delivery because omp never
// sends it through the input event. "!" lines are shell commands.
function registerRequestTracking(pi: ExtensionAPI, loops: Loops) {
  const customType = "firstmate-requests";
  let inputSeen = false;
  let prepared: string | undefined;
  const request = async (ctx: ExtensionContext, args: string[], stdin: string | null = null) => {
    const result = await run("fm-request.sh", args, stdin);
    if (result.stderr.trim() && result.code !== 2) ctx?.ui?.notify(result.stderr.trim(), "error");
    return result;
  };
  const capture = async (text: string, ctx: ExtensionContext) => {
    const result = await request(ctx, ["capture"], text);
    if (result.code !== 0) ctx?.ui?.notify("Your last message was NOT recorded by request tracking.", "error");
  };
  const inject = async (ctx: ExtensionContext, id: string, prompt: string) => {
    const { stdout } = await request(ctx, ["inject", id], prompt);
    const end = stdout.indexOf("\n");
    return end < 0 ? undefined : { ids: stdout.slice(0, end).split(" "), content: stdout.slice(end + 1).trim() };
  };

  pi.on("session_switch", (_event, ctx) => {
    if (isMainAgent(ctx)) prepared = undefined;
  });
  pi.on("input", async (event, ctx) => {
    if (!isMainAgent(ctx)) return;
    inputSeen = true;
    const text = event.text.trim();
    if (text.startsWith("!") || ompOnlyCommand.test(text)) return;
    await capture(event.text || "[image]", ctx);
  });
  pi.on("before_agent_start", async (event, ctx) => {
    if (!isMainAgent(ctx) || event.reason === "revive") return;
    if (!inputSeen) await capture(event.prompt || "[image]", ctx);
    inputSeen = true;
    const id = randomUUID();
    prepared = undefined;
    const injected = await inject(ctx, id, event.prompt || "[image]");
    if (!injected) return;
    prepared = id;
    return { message: { customType, content: injected.content, display: false, details: { ids: injected.ids }, attribution: "agent" } };
  });
  // omp may discard a prepared message, so only its arrival in the conversation
  // is the receipt.
  pi.on("message_end", async (event, ctx) => {
    if (!isMainAgent(ctx)) return;
    const message = event.message;
    if (message.role === "custom" && message.customType === customType) {
      const ids = (message.details as { ids?: string[] } | undefined)?.ids;
      if (ids) {
        if (prepared && ids.includes(prepared)) prepared = undefined;
        await request(ctx, ["receipt", ...ids]);
      }
    } else if ((message.role === "user" && message.attribution !== "agent") || (message.role === "custom" && message.attribution === "user")) {
      const text = typeof message.content === "string" ? message.content
        : message.content.map(part => part.type === "text" ? part.text : "").join("\n");
      await request(ctx, ["delivered", prepared ?? randomUUID()], text || "[image]");
    }
  });
  // What the captain types into a question dialog arrives as a tool result.
  pi.on("tool_result", async (event, ctx) => {
    if (!isMainAgent(ctx) || event.toolName !== "ask" || event.isError) return;
    const text = event.content.map(part => part.type === "text" ? part.text : "").join("\n");
    await capture(text, ctx);
    const id = randomUUID();
    await request(ctx, ["delivered", id], text);
    const injected = await inject(ctx, id, text);
    if (!injected) return;
    await request(ctx, ["receipt", ...injected.ids]);
    return { additionalContext: injected.content };
  });
  // omp skips session_stop while any async job runs, which is the normal state
  // of a supervised fleet, so every finished loop is checked here too. A turn
  // the captain interrupted or the provider failed is left alone; its messages
  // stay unclassified and the next turn is refused instead. When session_stop did
  // run, omp emits agent_end right after it, so the inbox is not checked again.
  pi.on("agent_start", (_event, ctx) => {
    if (isMainAgent(ctx)) loops.current = { inboxChecked: false };
  });
  pi.on("agent_end", async (event, ctx) => {
    if (!isMainAgent(ctx)) return;
    const { inboxChecked } = loops.current;
    loops.current = { inboxChecked: false };
    prepared = undefined;
    if (event.willContinue && !event.awaitingAsyncWork) return;
    const last = event.messages.findLast(message => message.role === "assistant");
    if (!last || last.stopReason === "aborted" || last.stopReason === "error" || ctx.hasPendingMessages()) return;
    const requests = await request(ctx, ["guard"]);
    if (requests.code !== 2 && inboxChecked) return;
    const result = requests.code === 2 ? requests : await run("fm-decision-inbox.sh", ["guard"], null);
    if (result.code !== 2) return;
    // Marked as operational so away mode never takes it for the captain's return.
    const refusal = await run("fm-operational-input.sh", ["encode", "turn-end-guard"], result.stderr.trim());
    pi.sendMessage({ customType: "firstmate-requests-refusal", content: refusal.stdout || result.stderr.trim(), display: false, attribution: "agent" },
      { deliverAs: "followUp", triggerTurn: true });
  });
}

function registerTicketOwnerCheck(pi: ExtensionAPI) {
  pi.on("assistant_message", async (event, ctx) => {
    const { stopReason } = event.message;
    if (!isMainAgent(ctx) || stopReason === "aborted" || stopReason === "error") return;
    const { stdout } = await run("fm-ticket-owner-check.sh", ["message"], JSON.stringify(event.message.content));
    if (!stdout) return;
    const { content, ask } = JSON.parse(stdout);
    if (ask) {
      pi.sendMessage({ customType: "firstmate-ticket-owner-refusal", content: ask, display: false, attribution: "agent" },
        { deliverAs: "steer", triggerTurn: true });
    }
    return { content };
  });
}

function registerRulesRead(pi: ExtensionAPI) {
  const hook = (ctx: ExtensionContext, payload: Record<string, unknown>) => run("fm-rules-read-pretool-check.sh", ["--claude"], JSON.stringify({
    session_id: ctx?.sessionManager?.getSessionId?.(), cwd: ctx?.cwd || fmHome, ...payload,
  }));
  pi.on("before_agent_start", async (event, ctx) => {
    if (!isMainAgent(ctx) || event.reason === "revive") return;
    await hook(ctx, { hook_event_name: "UserPromptSubmit" });
  });
  pi.on("tool_call", async (event, ctx) => {
    if (!isMainAgent(ctx)) return;
    const result = await hook(ctx, { hook_event_name: "PreToolUse", tool_name: event.toolName, tool_input: event.input, tool_use_id: event.toolCallId });
    if (result.code === 2) return { block: true, reason: result.stderr.trim() };
  });
  pi.on("tool_result", async (event, ctx) => {
    if (!isMainAgent(ctx)) return;
    await hook(ctx, { hook_event_name: "PostToolUse", tool_name: event.toolName, tool_input: event.input, tool_use_id: event.toolCallId,
      tool_response: { content: event.content, isError: event.isError } });
  });
}

export default function (pi: ExtensionAPI) {
  pi.on("tool_call", (_event, ctx) => {
    if (!isMainAgent(ctx) || lockOwnership() === "other") return;
    mkdirSync(state, { recursive: true });
    const file = `${state}/.omp-context-percent`;
    const temporary = `${file}.${randomUUID()}`;
    writeFileSync(temporary, JSON.stringify({
      session: ctx?.sessionManager?.getSessionId?.() ?? "", pid: process.pid,
      percent: ctx?.getContextUsage?.()?.percent ?? null, timestamp: Date.now(),
    }) + "\n", { mode: 0o600, flag: "wx" });
    renameSync(temporary, file);
  });
  const loops: Loops = { current: { inboxChecked: false } };
  registerRequestTracking(pi, loops);
  registerRulesRead(pi);
  registerTicketOwnerCheck(pi);
  const reset = registerWatchReset(pi, root, fmHome, state);
  pi.on("session_start", (_event, ctx) => {
    // omp rebinds extensions into every subagent session; only the main agent
    // is the firstmate primary.
    if (!isMainAgent(ctx)) return;
    markLoaded();
    const nudge = runSessionstartNudge();
    if (!nudge) return;
    try {
      pi.sendMessage(
        {
          customType: "firstmate-sessionstart-nudge",
          content: nudge,
          display: false,
          details: { kind: "session-start" },
        },
        { deliverAs: "nextTurn" },
      );
    } catch {
    }
  });

  pi.on("tool_call", async (event, ctx) => {
    if (event.toolName !== "bash") return {};
    const command = bashCommand(event.input);
    if (!command) return {};
    const cdResult = await run("fm-cd-pretool-check.sh", ["--command", command], null);
    if (cdResult.code === 2) {
      return { block: true, reason: cdResult.stderr.trim() || "denied by the cd-guard PreToolUse seatbelt" };
    }
    const armArgs = ["--command", command];
    if (typeof event.input.name === "string") armArgs.push("--omp-name", event.input.name);
    const armResult = await run("fm-arm-pretool-check.sh", armArgs, null);
    if (armResult.code === 2) {
      return { block: true, reason: armResult.stderr.trim() || "denied by the watcher-arm PreToolUse seatbelt" };
    }
    return { input: event.input };
  });

  // omp fires session_stop only for the main session, awaits it before the turn
  // settles, and marks the stop that follows a block with stop_hook_active, so
  // the guard's default one-block loop guard applies unchanged.
  pi.on("session_stop", async (event, ctx) => {
    if (reset.pending(ctx)) return {};
    const loop = loops.current;
    const payload = JSON.stringify({ stop_hook_active: event.stop_hook_active === true });
    const failed = event.last_assistant_message?.stopReason === "error";
    const result = await run("fm-turnend-guard.sh", failed ? ["--omp", "--turn-failed"] : ["--omp"], payload);
    loop.inboxChecked = !failed && result.exited && result.code === 0;
    if (result.code !== 2) {
      if (result.stderr.trim()) ctx?.ui?.notify(result.stderr.trim(), "error");
      return {};
    }
    return {
      decision: "block",
      reason: result.stderr.trim() || "TURN WOULD END BLIND - supervision is off; repair it before ending the turn.",
    };
  });
}
