import { appendFileSync, existsSync, readFileSync, writeFileSync } from 'node:fs';
import { spawn, spawnSync } from 'node:child_process';
import { once } from 'node:events';
import primary from './.omp/extensions/fm-primary-omp.ts';

export default function (pi: any) {
  const root = process.cwd();
  const mode = process.env.FM_RESET_NATIVE_CASE;
  const draft = 'Keep this unsent draft';
  const log = (event: any) => appendFileSync(`${root}/events.jsonl`, JSON.stringify({ timestamp: new Date().toISOString(), ...event }) + '\n');
  let reset: any;
  let resetCount = 0;
  let earlierOwner: ReturnType<typeof spawn> | undefined;
  let pendingDraft: (() => void) | undefined;
  const wrap = (ctx: any) => new Proxy(ctx, { get(target, key) {
    if (key === 'getContextUsage') return () => ({ tokens: 60000, contextWindow: 100000, percent: 60 });
    if (key === 'ui') return new Proxy(target.ui, { get(ui, property) {
      if (property === 'onTerminalInput') return (handler: any) => ui.onTerminalInput((data: string) => {
        log({ kind: 'terminal-input', data });
        const result = handler(data);
        if (pendingDraft) ctx.setTimeout(() => {
          if (ctx.ui.getEditorText() === draft) pendingDraft?.();
        }, 0);
        return result;
      });
      return Reflect.get(ui, property);
    } });
    return Reflect.get(target, key);
  } });
  pi.on('session_start', async (_event: any, ctx: any) => {
    if (mode === 'takeover') {
      earlierOwner = spawn('bash', ['-c', 'exec -a codex cat'], { stdio: ['pipe', 'ignore', 'inherit'] });
      await once(earlierOwner, 'spawn');
    }
    writeFileSync(`${root}/state/.lock`, `${earlierOwner?.pid ?? process.pid}\n`);
    log({ kind: 'start', session: ctx.sessionManager.getSessionId() });
  });
  primary(new Proxy(pi, { get(target, key) {
    if (key === 'registerTool') return (tool: any) => {
      if (tool.name === 'firstmate_watch_reset') reset = tool;
      return target.registerTool(tool);
    };
    if (key === 'on') return (event: string, handler: any) => target.on(event, (value: any, ctx: any) => handler(value, wrap(ctx)));
    if (key === 'sendMessage') return (message: any, options: any) => {
      if (message.customType === 'firstmate-reset-start') {
        log({ kind: 'seeded' });
        if (++resetCount === 1) return target.sendMessage({ ...message, content: process.env.FM_RESET_NATIVE_PROMPT! }, options);
      }
      if (message.customType === 'firstmate-reset-recovery') log({ kind: 'recovery', content: message.content });
      if (/^firstmate-(sessionstart-nudge|reset-start|reset-recovery)$/.test(message.customType)) return;
      return target.sendMessage(message, options);
    };
    return Reflect.get(target, key);
  } }));
  pi.registerTool({
    name: 'lab_reset', label: 'Exercise native reset', description: 'Prepare and ready the real reset after the watcher has confirmed its arm.',
    parameters: pi.zod.object({}),
    async execute(_id: any, _params: any, _signal: any, _update: any, context: any) {
      const ctx = wrap(context);
      if (earlierOwner) {
        log({ kind: 'takeover-before', markerExists: existsSync(`${root}/state/.omp-extension-loaded`), previousPid: earlierOwner.pid, pid: process.pid });
        const exited = once(earlierOwner, 'exit');
        earlierOwner.stdin!.end();
        await exited;
        earlierOwner = undefined;
        const acquired = spawnSync(`${root}/bin/fm-lock.sh`, [], { encoding: 'utf8' });
        log({ kind: 'takeover-acquired', status: acquired.status, lock: readFileSync(`${root}/state/.lock`, 'utf8').trim(), pid: process.pid, output: acquired.stdout + acquired.stderr });
        if (acquired.status !== 0) throw new Error(acquired.stderr);
      }
      if (mode === 'draft') {
        await new Promise<void>(resolve => {
          pendingDraft = () => { pendingDraft = undefined; resolve(); };
          log({ kind: 'request-draft' });
        });
      }
      if (mode === 'stale') appendFileSync(`${root}/.omp/extensions/fm-primary-omp.ts`, '\n');
      if (mode === 'blank') ctx.ui.setEditorText('\n \t\n');
      const editor = ctx.ui.getEditorText();
      const prepared = await reset.execute('native-prepare', { action: 'prepare' }, undefined, undefined, ctx);
      if (mode === 'takeover') {
        log({ kind: prepared.isError ? 'takeover-refused' : 'takeover-proof', marker: existsSync(`${root}/state/.omp-extension-loaded`) ? readFileSync(`${root}/state/.omp-extension-loaded`, 'utf8') : null });
      }
      log({ kind: 'prepared', editor, error: prepared.isError ?? false, reason: prepared.isError ? prepared.content[0]?.text : undefined });
      if (mode === 'stale') {
        log({ kind: 'stale-preserved', editor: ctx.ui.getEditorText(), error: prepared.isError ?? false });
        return prepared;
      }
      if (mode === 'draft') {
        log({ kind: 'draft-preserved', editor: ctx.ui.getEditorText(), error: prepared.isError ?? false, nonce: prepared.details.nonce });
        return prepared;
      }
      if (prepared.isError) return prepared;
      const measured = spawnSync(`${root}/bin/fm-startup-memory-budget.sh`, ['report'], { encoding: 'utf8' });
      if (measured.status !== 0) throw new Error(measured.stderr);
      const field = (name: string) => measured.stdout.match(new RegExp(`^${name}=(.+)$`, 'm'))?.[1];
      const receipt = {
        effectiveBudgetTokens: field('effective_budget_tokens'), totalTokensBefore: field('total_estimated_tokens'), totalTokensAfter: field('total_estimated_tokens'),
        actions: { 'data/captain.md': 'unchanged', 'data/captain-shared.md': 'unchanged', 'data/learnings.md': 'unchanged' },
      };
      const result = await reset.execute('native-ready', {
        action: 'ready', nonce: prepared.details.nonce, stowComplete: true, onlyKeepingWatch: true, pendingQuestionsRecorded: true,
        stowReceipt: receipt, handoff: 'Native reset regression: no outstanding work or unanswered questions.',
      }, undefined, undefined, ctx);
      log({ kind: 'ready', error: result.isError ?? false });
      return result;
    },
  });
  pi.on('session_switch', (_event: any, ctx: any) => log({ kind: 'switched', session: ctx.sessionManager.getSessionId(), editor: ctx.ui.getEditorText() }));
}
