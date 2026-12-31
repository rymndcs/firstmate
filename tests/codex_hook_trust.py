"""Isolated Codex configuration for live hook probes: trusts one lab's project hooks, never the real user's."""
import json
import os
from pathlib import Path
import subprocess


def codex_inventory(executable, lab, env):
    server = subprocess.Popen([executable, 'app-server', '--stdio'], cwd=lab, env=env,
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)

    def request(identifier, method, params):
        server.stdin.write(json.dumps(dict(id=identifier, method=method, params=params)) + '\n')
        server.stdin.flush()
        for line in server.stdout:
            value = json.loads(line)
            if value.get('id') == identifier:
                if 'error' in value:
                    raise RuntimeError(value['error'])
                return value['result']
        raise RuntimeError('Codex app-server ended before replying')

    try:
        request(0, 'initialize', dict(clientInfo=dict(name='firstmate-live', version='1.0'),
                                      capabilities=dict(experimentalApi=True)))
        server.stdin.write('{"method":"initialized"}\n')
        server.stdin.flush()
        return request(1, 'hooks/list', dict(cwds=[str(lab)]))
    finally:
        server.stdin.close()
        server.wait(timeout=30)


def trust_project_hooks(executable, lab, env, expected):
    """Point env at a private CODEX_HOME that trusts every hook the lab's .codex declares."""
    config_dir = lab / 'user-config'
    config_dir.mkdir()
    auth = Path(os.environ.get('CODEX_HOME', Path.home() / '.codex')) / 'auth.json'
    if auth.is_file():
        (config_dir / 'auth.json').symlink_to(auth)
    env['CODEX_HOME'] = str(config_dir)
    config = '[projects.' + json.dumps(str(lab)) + ']\ntrust_level = "trusted"\n'
    (config_dir / 'config.toml').write_text(config)
    inventory = codex_inventory(executable, lab, env)
    hooks = [hook for entry in inventory['data'] for hook in entry['hooks'] if hook['source'] == 'project']
    assert expected <= {hook['eventName'] for hook in hooks}, inventory
    config += '\n'.join('[hooks.state.' + json.dumps(hook['key']) + ']\ntrusted_hash = ' +
                        json.dumps(hook['currentHash']) + '\n' for hook in hooks)
    (config_dir / 'config.toml').write_text(config)
    trusted = codex_inventory(executable, lab, env)
    trusted_hooks = {hook['key']: hook for entry in trusted['data'] for hook in entry['hooks']}
    assert all(trusted_hooks[hook['key']]['trustStatus'] == 'trusted' for hook in hooks), trusted
    return {'discovered': inventory, 'trusted': trusted}
