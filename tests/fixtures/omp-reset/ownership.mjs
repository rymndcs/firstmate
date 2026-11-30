import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { spawn, spawnSync } from 'node:child_process';
import { once } from 'node:events';
import { appendFileSync, existsSync, readFileSync, writeFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

const root = process.env.FM_HOME;
const scenario = process.argv[2];
const env = { ...process.env, OMPCODE: '1', FM_SUPERVISOR_TARGET: '%42', FM_SUPERVISOR_BACKEND: 'tmux' };
Object.assign(process.env, env);
const marker = `${root}/state/.omp-extension-loaded`;
const file = `${root}/.omp/extensions/fm-primary-omp.ts`;
const loadedVersion = `sha256:${createHash('sha256').update(readFileSync(file)).digest('hex')}`;
const other = spawn('bash', ['-c', 'exec -a codex cat'], { stdio: ['pipe', 'ignore', 'inherit'] });
await once(other, 'spawn');
try {
  writeFileSync(`${root}/state/.lock`, `${other.pid}\n`);
  const foreignMarker = `${loadedVersion}\n${other.pid}\n`;
  if (scenario === 'foreign') writeFileSync(marker, foreignMarker);
  const { default: primary } = await import(pathToFileURL(file));
  const handlers = new Map(), tools = new Map();
  const chain = new Proxy(() => chain, { get: () => chain });
  primary({
    zod: chain,
    on(name, fn) { const all = handlers.get(name) ?? []; all.push(fn); handlers.set(name, all); },
    registerTool(tool) { tools.set(tool.name, tool); }, registerCommand() {}, sendMessage() {},
  });
  const ctx = {
    agent: { kind: 'main' }, mode: 'tui', getContextUsage: () => ({ percent: 60 }),
    sessionManager: { getSessionId: () => 'takeover', getSessionFile: () => `${root}/old.jsonl` },
    hasPendingMessages: () => false, getAsyncJobSnapshot: () => null,
    ui: { onTerminalInput: () => () => {}, getEditorText: () => '', notify() {} }, setTimeout() {},
  };
  const emit = async (name, event, context = ctx) => {
    for (const fn of handlers.get(name) ?? []) await fn(event, context);
  };
  await emit('session_start', {});
  if (scenario === 'foreign') assert.equal(readFileSync(marker, 'utf8'), foreignMarker);
  else assert.equal(existsSync(marker), false, 'startup must skip proof while another live process owns the lock');
  console.log(`ok - ${scenario}: startup skipped this process's loaded proof under a live foreign owner`);
  if (scenario !== 'foreign') {
    const exited = once(other, 'exit');
    other.stdin.end();
    await exited;
    const acquired = spawnSync(`${root}/bin/fm-lock.sh`, [], { env, encoding: 'utf8' });
    assert.equal(acquired.status, 0, acquired.stderr);
    assert.equal(readFileSync(`${root}/state/.lock`, 'utf8').trim(), String(process.pid), 'actual fm-lock.sh must acquire this same process');
    console.log(acquired.stdout.trim());
  }
  if (scenario === 'stale') appendFileSync(file, '\n');
  await emit('tool_result', { toolName: 'bash', toolCallId: 'arm', details: { async: { state: 'running', jobId: 'watcher' } } },
    { ...ctx, getAsyncJobSnapshot: () => ({ running: [{ id: 'watcher' }] }) });
  writeFileSync(`${root}/state/.omp-watch-arm-result`, 'takeover\narm\nwatcher: started pid=42 (beacon fresh)\n');
  for (let attempt = 0; attempt < 2; attempt++) {
    const result = await tools.get('firstmate_watch_reset').execute(`takeover-${attempt}`, { action: 'prepare' }, undefined, undefined, ctx);
    if (scenario === 'matching') {
      assert.equal(result.isError, undefined, `matching loaded extension must prepare after lawful ownership takeover: ${result.content[0].text}`);
      assert.ok(result.details.nonce);
      assert.equal(readFileSync(marker, 'utf8'), `${loadedVersion}\n${process.pid}\n`);
    } else {
      assert.equal(result.isError, true, `${scenario} receiver must refuse readiness`);
      assert.match(result.content[0].text, scenario === 'foreign' ? /does not hold the home session lock/ : /loaded omp reset extension does not match/);
      if (scenario === 'foreign') assert.equal(readFileSync(marker, 'utf8'), foreignMarker, 'a foreign receiver must not replace its owner proof');
      else assert.equal(readFileSync(marker, 'utf8'), `${loadedVersion}\n${process.pid}\n`, 'old loaded code must attest its captured version, never the changed disk bytes');
    }
  }
  const recovered = spawnSync(`${root}/bin/fm-omp-reset-submit.sh`, ['recover-check', String(process.pid)], { env, encoding: 'utf8' });
  assert.equal(recovered.status, scenario === 'foreign' ? 1 : 0, recovered.stderr);
  assert.equal(existsSync(`${root}/state/.omp-reset-submit.log`), false, 'prepare must not send terminal bytes');
  console.log(`ok - ownership-${scenario}: repeated prepare ${scenario === 'matching' ? 'accepted' : 'refused'}; loaded proof and recovery ownership preserved`);
} finally {
  if (other.exitCode === null) {
    const exited = once(other, 'exit');
    other.stdin.end();
    await exited;
  }
}
