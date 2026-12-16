import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

const home = process.env.FM_HOME;
const primary = Number(readFileSync(`${home}/state/.lock`, 'utf8').trim());
assert.notEqual(primary, process.pid);
assert.notEqual(primary, process.ppid, 'the witness must be a sibling, not a descendant of the primary');
process.kill(primary, 0);
const { default: extension } = await import(pathToFileURL(`${home}/.omp/extensions/fm-primary-omp.ts`));
const chain = new Proxy(() => chain, { get: () => chain });
const handlers = new Map();
extension({
  zod: chain,
  on(name, fn) { const all = handlers.get(name) ?? []; all.push(fn); handlers.set(name, all); },
  registerTool() {}, registerCommand() {}, sendMessage() {},
});
const ctx = {
  agent: { kind: 'main' }, mode: 'tui',
  sessionManager: { getSessionId: () => 'foreign-main-session' },
  getContextUsage: () => ({ percent: 1 }),
  ui: { onTerminalInput: () => () => {} },
};
const phase = process.argv[2];
assert.ok(['session_start', 'session_switch', 'tool_call'].includes(phase));
const event = phase === 'tool_call' ? { toolName: 'bash', toolCallId: 'foreign-call', input: { command: 'printf foreign' } } : {};
for (const fn of handlers.get(phase) ?? []) await fn(event, ctx);
console.log(`foreign main ${process.pid} emitted ${phase} while live primary ${primary} held the home lock`);
