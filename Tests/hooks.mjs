import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

// Rust test builds use a separate target directory so a production binary can never be picked up accidentally.
const rust=process.argv.includes('--rust'), win=process.platform==='win32';
const dir = mkdtempSync(join(tmpdir(), 'santa-hooks-'));
function run(binary, payload, expected, env={}) {
  return new Promise((resolve, reject) => {
    const executable=rust?`./build/isolated/debug/santa-${binary==='codex'?'codex-':''}hook${win?'.exe':''}`:`./build/test-${binary}`;
    const child = spawn(executable, [], {env: {SystemRoot:process.env.SystemRoot, HOME:dir,USERPROFILE:dir,SANTA_TEST_DIR:dir,...env}});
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
      if(!win)assert.equal(statSync(path).mode & 0o777, 0o600);
      assert.doesNotMatch(readFileSync(path, 'utf8'), /SECRET|PRIVATE/);
    }
    const rows = readFileSync(join(dir, `${name}.events`), 'utf8').trim().split('\n').map(line => JSON.parse(line));
    assert.equal(new Set(rows.map(row => row.session)).size, name === 'codex.json' ? 20 : 1);
    assert.equal(rows[0].project, 'Studio');
    assert.equal(rows[0].state, 'reading');
  }
  console.log('PASS: 20 concurrent writers, private metadata and both hook response protocols');
  const snapshot=name=>JSON.parse(readFileSync(join(dir, `${name}.json`),'utf8'));
  for(const [folder,client] of [['antigravity','desktop'],['antigravity-cli','cli']]){
    const base=join(dir,folder,'conversations');
    mkdirSync(base,{recursive:true});
    writeFileSync(join(base,`${client}.db`),'SECRET');
    await run('ag',{hookEventName:'PreInvocation',conversationId:client},'{}');
    assert.equal(snapshot('state').client,client);
    await run('codex',{hook_event_name:'Stop',session_id:'same'},'',{SLIZMPET_CLIENT:client});
    assert.equal(snapshot('codex').client,client);
  }
  await run('ag',{hookEventName:'Stop',conversationId:'cli'},'{"decision":"stop"}',{SLIZMPET_CLIENT:'desktop'});
  assert.equal(snapshot('state').client,'desktop');
  console.log('PASS: desktop/CLI stores, explicit override, Codex client tags');
  if(rust){
    const log=join(dir,'codex.json.events');
    writeFileSync(log,' '.repeat(256*1024));
    for(const command of ['Get-Content','Select-String','dir','C:\\bin\\rg.exe']){
      await run('codex',{hook_event_name:'PreToolUse',cwd:'C:\\PRIVATE\\Studio\\',tool_name:'shell',tool_input:{command:`${command} SECRET`},session_id:'../bad'},'');
      const row=snapshot('codex');
      assert.equal(row.project,'Studio');assert.equal(row.state,'reading');assert.equal(row.session,undefined);
    }
    assert.equal(statSync(`${log}.previous`).size,256*1024);
    assert.doesNotMatch(readFileSync(log,'utf8'),/SECRET|PRIVATE/);
    console.log('PASS: rotation, Windows paths and commands, invalid identifiers');
  }
} finally {
  rmSync(dir, {recursive: true, force: true});
}
