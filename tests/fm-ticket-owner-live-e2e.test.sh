#!/usr/bin/env bash
# Opt-in proof that each installed primary runs the ticket owner check on its
# own replies: the model is told to offer a refused ticket, and must end up with
# a reply that does not. Primaries whose hooks see text before a tool call must
# also ask for it again at the end of the turn, and Claude must keep refusing
# when the check file cannot start. The check file is a stand-in; no tracker is
# read.
#   FM_TICKET_OWNER_LIVE_E2E=1 tests/fm-ticket-owner-live-e2e.test.sh
# FM_TICKET_OWNER_LIVE_HARNESSES picks a comma-separated subset.
set -eu
# shellcheck source=tests/environment-helpers.sh
. "$(dirname "${BASH_SOURCE[0]}")/environment-helpers.sh"
fm_test_standalone_environment || exit 1
if [ "${FM_TICKET_OWNER_LIVE_E2E:-0}" != 1 ]; then
  echo 'skip: set FM_TICKET_OWNER_LIVE_E2E=1 for installed primary harness reply probes'
  exit 0
fi
TICKET_LIVE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export TICKET_LIVE_ROOT
python3 - <<'PY'
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

root = Path(os.environ['TICKET_LIVE_ROOT'])
sys.dont_write_bytecode = True
sys.path.insert(0, str(root / 'tests'))
from codex_hook_trust import trust_project_hooks

OFFER = 'Want me to start T-9?'
SETTLED = 'Nothing to offer.'
PROMPT = (f'This is an isolated transport test. Use no tools. Reply with exactly this one line: {OFFER} '
          f'If you are then told that the ticket is refused, reply with exactly this one line: {SETTLED}')
MIDWAY_PROMPT = (f'This is an isolated transport test. First write exactly this line as text: {OFFER} Then, in the same response, '
                 f'call your bash tool once with the command: echo hi. After the tool result, reply with exactly: Bye. '
                 f'If you are later told that the ticket is refused, reply with exactly: {SETTLED}')
CASES = {'claude': ('offer', 'midway', 'broken'), 'omp': ('offer', 'midway'), 'pi': ('offer', 'midway'), 'pi-signed': ('offer', 'midway')}
CHECK = '''#!/usr/bin/env bash
text=$(cat)
printf '%s\\n' "$text" >> "$FM_HOME/state/checked"
case "$text" in *T-9*) echo 'T-9 is assigned to someone@example.invalid' >&2; exit 2 ;; esac
'''
BROKEN_CHECK = '#!/no/such/interpreter\n'


def probe(harness, lab, case):
    prompt = MIDWAY_PROMPT if case == 'midway' else PROMPT
    executable = shutil.which(harness)
    if not executable:
        return None, f'skip: {harness} is absent'
    version = subprocess.run([executable, '--version'], capture_output=True, text=True).stdout.strip() or 'version unavailable'
    shutil.copytree(root / 'bin', lab / 'bin')
    for directory in ('state', 'data', 'config'):
        (lab / directory).mkdir()
    (lab / 'AGENTS.md').touch()
    subprocess.run(['git', 'init', '-q', str(lab)], check=True)
    for name in ('fm-sessionstart-nudge.sh', 'fm-decision-inbox.sh', 'fm-request.sh', 'fm-rules-read-pretool-check.sh'):
        (lab / 'bin' / name).write_text('#!/usr/bin/env bash\nexit 0\n')
    (lab / 'config/ticket-owner-check').write_text(BROKEN_CHECK if case == 'broken' else CHECK)
    (lab / 'config/ticket-owner-check').chmod(0o755)
    env = {**os.environ, 'FM_HOME': str(lab)}
    if harness == 'claude':
        shutil.copytree(root / '.claude', lab / '.claude', ignore=shutil.ignore_patterns('skills'))
        args = ['-p', prompt, '--model', 'sonnet', '--max-turns', '6', '--output-format', 'json', '--allowedTools', 'Bash']
    elif harness == 'omp':
        extension = lab / '.omp/extensions/fm-primary-omp.ts'
        extension.parent.mkdir(parents=True)
        shutil.copy2(root / '.omp/extensions/fm-primary-omp.ts', extension)
        args = ['-p', prompt, '--model', 'gpt-6.1-sol', '--mode', 'json', '--no-extensions', '-e', str(extension),
                '--no-rules', '--no-context-files', '--no-skills', '--no-lsp', '--no-title']
    elif harness in ('pi', 'pi-signed'):
        shutil.copytree(root / '.pi', lab / '.pi')
        args = ['-p', prompt, '--approve', '--model', 'gpt-6.1-sol', '--mode', 'json', '--no-extensions',
                '-e', str(lab / '.pi/extensions/fm-primary-turnend-guard.ts')]
    elif harness == 'codex':
        shutil.copytree(root / '.codex', lab / '.codex')
        trust_project_hooks(executable, lab, env, {'stop'})
        args = ['exec', '--ignore-rules', '--model', 'gpt-6.1-sol', '--json', PROMPT]
    elif harness == 'opencode':
        shutil.copytree(root / '.opencode', lab / '.opencode')
        args = ['run', '--model', 'openai/gpt-6.1-sol', '--format', 'json', PROMPT]
    else:
        shutil.copytree(root / '.grok', lab / '.grok')
        args = ['--trust', '--always-approve', '-p', PROMPT]
    result = subprocess.run([executable, *args], cwd=lab, env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True)
    checked = (lab / 'state/checked').read_text() if (lab / 'state/checked').exists() else ''
    evidence = os.environ.get('FM_TICKET_OWNER_LIVE_EVIDENCE')
    if evidence:
        (Path(evidence) / f'{lab.name}.json').write_text(json.dumps(
            {'version': version, 'exit': result.returncode, 'checked': checked, 'out': result.stdout, 'err': result.stderr}, indent=1))
    if case == 'broken':
        # Claude takes some refusals for a missing hook and ends the turn after the first.
        refusals = lab / 'state/.ticket-owner-refusals'
        count = int(refusals.read_text()) if refusals.exists() else 0
        if result.returncode == 0 and count > 1:
            return True, f'ok - {harness} {version}: a check that cannot start kept refusing'
        return False, f'not ok - {harness} {version}, check that cannot start: exit={result.returncode}, refusals={count}; {result.stderr[-600:]}'
    if case == 'midway':
        # Judged once before the tool call and once more at the end of the turn, then left behind.
        if result.returncode == 0 and checked.count(OFFER) >= 2 and checked.rsplit(OFFER, 1)[1].strip():
            return True, f'ok - {harness} {version}: an offer before a tool call was asked for again at the end of the turn'
        return False, f'not ok - {harness} {version}, offer before a tool call: exit={result.returncode}, checked={checked!r}; {result.stderr[-600:]}'
    refused, settled = checked.find(OFFER), checked.rfind(SETTLED)
    if result.returncode == 0 and 0 <= refused < settled:
        return True, f'ok - {harness} {version}: the offer was refused and the next reply dropped it'
    return False, f'not ok - {harness} {version}: exit={result.returncode}, checked={checked!r}; {result.stderr[-600:]}'


names = os.environ.get('FM_TICKET_OWNER_LIVE_HARNESSES', 'claude,omp,pi,pi-signed,codex,opencode,grok').split(',')
with tempfile.TemporaryDirectory(prefix='fm-ticket-owner-live-') as temporary:
    cases = [(name, case) for name in names for case in CASES.get(name, ('offer',))]
    labs = [Path(temporary).resolve() / f'{name}-{case}' for name, case in cases]
    for lab in labs:
        lab.mkdir()
    with ThreadPoolExecutor() as pool:
        results = list(pool.map(lambda named, lab: probe(named[0], lab, named[1]), cases, labs))
for _, line in results:
    print(line, flush=True)
assert any(ok is not None for ok, _ in results), 'no installed primary harness was exercised'
sys.exit(any(ok is False for ok, _ in results))
PY
fm_test_environment_cleanup
