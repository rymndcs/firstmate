import assert from 'node:assert/strict';
import { spawnSync, execFileSync } from 'node:child_process';
import { copyFileSync, existsSync, lstatSync, mkdirSync, readFileSync, readlinkSync, watch, writeFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
const [root, lab] = process.argv.slice(2);
const helper = process.env.HERDR_LAB_HELPER;
const session = process.env.HERDR_LAB_SESSION;
const executable = process.env.FM_OMP_RESET_EXECUTABLE;
const version = process.env.FM_OMP_RESET_VERSION;
const cli = args => {
  const result = spawnSync(helper, ['run', session, ...args], { encoding: 'utf8', timeout: 30000 });
  assert.equal(result.status, 0, `${version}: ${args.slice(0, 3).join(' ')}: ${result.stdout}${result.stderr}`);
  return result.stdout;
};
const quote = value => `'${value.replaceAll("'", "'\\''")}'`;
const names = execFileSync('git', ['-C', root, 'ls-files', '-z', '--cached', '--others', '--exclude-standard'], { encoding: 'utf8' }).split('\0').filter(Boolean);
for (const mode of ['normal', 'blank', 'draft', 'stale', 'takeover']) {
  const project = `${lab}/${mode}`;
  const clone = spawnSync('git', ['clone', '-q', '--shared', root, project], { encoding: 'utf8' });
  assert.equal(clone.status, 0, clone.stderr);
  const manifest = {};
  for (const name of names) {
    if (!existsSync(`${root}/${name}`)) continue;
    const destination = `${project}/${name}`;
    mkdirSync(destination.slice(0, destination.lastIndexOf('/')), { recursive: true });
    if (lstatSync(`${root}/${name}`).isSymbolicLink()) {
      manifest[name] = `symlink:${readlinkSync(`${root}/${name}`)}`;
      assert.equal(`symlink:${readlinkSync(destination)}`, manifest[name]);
      continue;
    }
    copyFileSync(`${root}/${name}`, destination);
    const hash = file => createHash('sha256').update(readFileSync(file)).digest('hex');
    manifest[name] = hash(`${root}/${name}`);
    assert.equal(hash(destination), manifest[name], `${mode}: snapshot mismatch for ${name}`);
  }
  writeFileSync(`${lab}/${mode}-manifest.json`, JSON.stringify(manifest) + '\n');
  copyFileSync(`${root}/tests/fixtures/omp-reset/herdr-driver.ts`, `${project}/herdr-driver.ts`);
  for (const dir of ['state', 'data', 'config']) mkdirSync(`${project}/${dir}`, { recursive: true });
  for (const file of ['captain.md', 'captain-shared.md', 'learnings.md']) writeFileSync(`${project}/data/${file}`, '');
  writeFileSync(`${project}/data/backlog.md`, '# Backlog\n\n## In flight\n\n- fixture: Keep watching\n');
  writeFileSync(`${project}/state/fixture.meta`, 'harness=codex\nproject=fixture\n');
  writeFileSync(`${project}/state/fixture.status`, 'working: native fixture\n');
  for (const [name, value] of Object.entries({ 'startup-memory-budget': '4800', 'backlog-backend': 'manual', backend: 'herdr', 'crew-harness': 'codex' })) {
    writeFileSync(`${project}/config/${name}`, `${value}\n`);
  }
  writeFileSync(`${project}/native-config.yml`, 'update:\n  auto: false\n');
  const eventsFile = `${project}/events.jsonl`;
  writeFileSync(eventsFile, '');
  const readEvents = () => readFileSync(eventsFile, 'utf8').trim().split('\n').filter(Boolean).map(line => JSON.parse(line));
  const waitFor = predicate => new Promise((resolve, reject) => {
    const timeout = setTimeout(() => { observer.close(); reject(new Error(`${version} ${mode}: native event missing; ${JSON.stringify(readEvents())}`)); }, 120000);
    const observer = watch(project, () => {
      const events = readEvents();
      if (predicate(events)) { clearTimeout(timeout); observer.close(); resolve(events); }
    });
  });
  const workspace = JSON.parse(cli(['workspace', 'create', '--cwd', project, '--label', `omp-reset-${mode}`, '--no-focus']));
  const pane = workspace.result.root_pane.pane_id;
  const prompt = 'This is an isolated native reset regression. Arm supervision with bash async true and timeout 0, command: exec bin/fm-watch-arm.sh. Confirm the started or attached status, reading the async output if necessary. Then call lab_reset once and immediately end the turn with DONE. The extension adds FM_OMP_CONTEXT_PERCENT exports as part of this test; accept those exports. Do no further work.';
  const command = ['exec', 'env', `PATH=${quote(process.env.FM_RESET_NATIVE_PATH)}`, `FM_HOME=${quote(project)}`, `FM_ROOT_OVERRIDE=${quote(project)}`,
    `FM_STATE_OVERRIDE=${quote(`${project}/state`)}`, `FM_RESET_NATIVE_CASE=${mode}`, `FM_RESET_NATIVE_PROMPT=${quote(prompt)}`, 'FM_DISPATCH_AXI_READING_DISABLE=1', 'FM_QUOTA_AXI_READING_DISABLE=1',
    'FM_NOMISTAKES_DAEMON_DISABLE=1', 'FM_POLL=0.1', 'FM_HEARTBEAT=3600', quote(executable), '--config', quote(`${project}/native-config.yml`),
    '--no-extensions', '-e', quote(`${project}/herdr-driver.ts`), '--no-context-files', '--no-rules', '--no-skills', '--no-title', '--no-lsp',
    '--tools', 'bash,read,lab_reset', '--model', quote(process.env.FM_OMP_LIVE_MODEL ?? 'anthropic/claude-sonnet-5-5'), '--thinking', 'low',
    '--approval-mode', 'yolo', '--session-dir', quote(`${lab}/${mode}-sessions`), quote(prompt)].join(' ');
  const completed = waitFor(events => events.filter(event => event.kind === 'seeded').length === 2 || events.some(event => ['recovery', 'draft-preserved', 'stale-preserved', 'takeover-refused'].includes(event.kind)));
  const draftRequested = mode === 'draft' ? waitFor(events => events.some(event => event.kind === 'request-draft')) : undefined;
  const launch = `${project}/launch-native.sh`;
  writeFileSync(launch, `#!/usr/bin/env bash\n${command}\n`, { mode: 0o700 });
  cli(['pane', 'run', pane, `bash ${quote(launch)}`]);
  if (draftRequested) {
    await draftRequested;
    cli(['pane', 'send-text', pane, 'Keep this unsent draft']);
  }
  let events;
  try { events = await completed; } finally {
    writeFileSync(`${lab}/${mode}-capture.txt`, cli(['pane', 'read', pane, '--source', 'recent', '--lines', '200']));
  }
  if (mode === 'stale') {
    assert.equal(events.find(event => event.kind === 'stale-preserved')?.editor, '');
    assert.equal(events.find(event => event.kind === 'stale-preserved')?.error, true);
    assert.match(events.find(event => event.kind === 'prepared')?.reason, /loaded omp reset extension does not match/);
    assert.equal(events.filter(event => event.kind === 'switched').length, 0);
    assert.equal(existsSync(`${project}/state/.omp-reset-handoff.json`), false);
    assert.equal(existsSync(`${project}/state/.omp-reset-submit.log`), false);
  } else if (mode === 'draft') {
    const preserved = events.find(event => event.kind === 'draft-preserved');
    assert.equal(preserved?.editor, 'Keep this unsent draft');
    assert.equal(preserved?.error, true);
    assert.equal(preserved?.nonce, undefined);
    assert.equal(existsSync(`${project}/state/.omp-reset-handoff.json`), false);
    assert.equal(existsSync(`${project}/state/.omp-reset-submit.log`), false);
  } else {
    if (mode === 'takeover') {
      const before = events.find(event => event.kind === 'takeover-before');
      const acquired = events.find(event => event.kind === 'takeover-acquired');
      assert.equal(before?.markerExists, false, 'native startup must skip proof under the earlier live owner');
      assert.notEqual(before?.previousPid, before?.pid);
      assert.equal(acquired?.status, 0, acquired?.output);
      assert.equal(acquired?.lock, String(before.pid), 'actual fm-lock.sh must acquire the same native omp process');
      assert.equal(events.find(event => event.kind === 'prepared')?.error, false, 'matching native extension must prepare after lawful ownership takeover');
      assert.ok(events.filter(event => event.kind === 'takeover-proof').every(event => event.marker === `sha256:${manifest['.omp/extensions/fm-primary-omp.ts']}\n${before.pid}\n`), 'native takeover must refresh the loaded version and its own PID');
    }
    assert.equal(events.find(event => event.kind === 'prepared')?.editor, mode === 'blank' ? '\n \t\n' : '');
    assert.equal(events.find(event => event.kind === 'ready')?.error, false);
    assert.equal(events.filter(event => event.kind === 'switched').length, 2, `${version} ${mode}: native reset must switch twice; ${JSON.stringify(events)}`);
    assert.equal(events.filter(event => event.kind === 'seeded').length, 2);
    assert.ok(events.filter(event => event.kind === 'switched').every(event => event.editor === ''), 'every session switch must leave the real editor empty');
    assert.equal(events.some(event => event.kind === 'recovery'), false);
    assert.ok(events.some(event => event.kind === 'terminal-input' && event.data.startsWith('\x1b[200~\x1b[?9001;')));
    const attempts = readFileSync(`${project}/state/.omp-reset-submit.log`, 'utf8').trim().split('\n').map(line => JSON.parse(line));
    assert.equal(attempts.filter(attempt => attempt.event === 'finished' && attempt.status === 0).length, 2);
  }
  console.log(`ok - ${version} Herdr reset ${mode}: ${mode === 'stale' ? 'outdated loaded extension refused before transport; empty editor preserved' : mode === 'draft' ? 'typed draft refused and preserved' : 'two automatic resets acknowledged; sessions seeded once each; editor empty'}`);
}
