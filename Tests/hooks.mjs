import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { chmodSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

// Only test builds compiled with -D HOOK_TEST accept an isolated output directory.
const dir = mkdtempSync(join(tmpdir(), 'santa-hooks-'));
function run(binary, payload, expected) {
  return new Promise((resolve, reject) => {
    const child = spawn(`./build/test-${binary}`, [], {env: {SANTA_TEST_DIR: dir}});
    let output = '';
    child.stdout.on('data', data => output += data);
    child.on('error', reject);
    child.on('close', code => {
      if (code !== 0 || output.trim() !== expected) reject(new Error(`Hook protocol: ${code} ${output}`));
      else resolve();
    });
    child.stdin.end(JSON.stringify(payload));
  });
}
try {
  for (const name of ['state.json', 'codex.json']) {
    writeFileSync(join(dir, name), '{}');
    chmodSync(join(dir, name), 0o644);
  }
  await Promise.all(Array.from({length: 20}, (_, i) => run('codex', {
    hook_event_name: 'PreToolUse', session_id: `thread-${i}`, turn_id: 'turn',
    cwd: '/PRIVATE/Studio', prompt: 'SECRET', tool_name: 'exec_command', tool_input: {command: 'cat SECRET'},
  }, '')));
  await run('ag', {hookEventName: 'PreToolUse', conversationId: 'abcdef12-1234', workspacePaths: ['/PRIVATE/Studio'],
    toolCall: {name: 'read_file', args: {path: 'SECRET'}}}, '{"decision":"allow"}');
  await run('ag', {hookEventName: 'Stop', conversationId: 'abcdef12-1234'}, '{"decision":"stop"}');
  for (const name of ['state.json', 'codex.json']) {
    for (const file of [name, `${name}.events`]) {
      const path = join(dir, file);
      assert.equal(statSync(path).mode & 0o777, 0o600);
      assert.doesNotMatch(readFileSync(path, 'utf8'), /SECRET|PRIVATE/);
    }
    const rows = readFileSync(join(dir, `${name}.events`), 'utf8').trim().split('\n').map(line => JSON.parse(line));
    assert.equal(new Set(rows.map(row => row.session)).size, name === 'codex.json' ? 20 : 1);
    assert.equal(rows[0].project, 'Studio');
    assert.equal(rows[0].state, 'reading');
  }
  console.log('PASS: 20 concurrent writers, private metadata and both hook response protocols');
} finally {
  rmSync(dir, {recursive: true, force: true});
}
