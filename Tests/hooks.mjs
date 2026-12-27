import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, symlinkSync, writeFileSync } from 'node:fs';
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

  // Verify parity across both hooks for all key phase classifications.
  for (const [tool, state, label] of [
    ['create_image', 'coding', '绘制插画中'],
    ['replace_file_content', 'coding', '打包代码礼物'],
    ['view_file', 'reading', '翻阅文件'],
    ['view_image', 'reading', '查阅资料'],
    ['browse_marketplace', 'reading', '逛插件市场'],
    ['web_search', 'reading', '联网查阅'],
    ['post_message', 'running', '派发小精灵'],
    ['create_schedule', 'coding', '安排定时任务'],
    ['ask_question', 'idle', '等你回复哦'],
  ]) {
    await run('ag', {hookEventName: 'PreToolUse', conversationId: 'parity', toolCall: {name: tool}}, '{"decision":"allow"}');
    const row = snapshot('state');
    assert.equal(row.state, state, `ag ${tool} state`);
    assert.equal(row.label, label, `ag ${tool} label`);
  }
  await run('ag', {hookEventName: 'PermissionRequest', conversationId: 'parity'}, '{}');
  assert.equal(snapshot('state').state, 'idle');
  assert.equal(snapshot('state').label, '等待授权');
  await run('ag', {hookEventName: 'Stop', conversationId: 'parity', terminationReason: 'USER_CANCELED', error: '   '}, '{"decision":"stop"}');
  assert.equal(snapshot('state').state, 'idle');
  assert.equal(snapshot('state').label, '已暂停，喝口可可');
  for (const [tool, state, label] of [
    ['generate_image', 'coding', '绘制插画中'],
    ['view_image', 'reading', '查阅资料'],
    ['spawn_agent', 'running', '分派子任务'],
    ['request_user_input', 'idle', '等待回复'],
  ]) {
    await run('codex', {hook_event_name: 'PreToolUse', session_id: 'parity', tool_name: tool}, '');
    const row = snapshot('codex');
    assert.equal(row.state, state, `codex ${tool} state`);
    assert.equal(row.label, label, `codex ${tool} label`);
  }
  await run('codex', {hook_event_name: 'PermissionRequest', session_id: 'parity'}, '');
  assert.equal(snapshot('codex').state, 'idle');
  assert.equal(snapshot('codex').label, '等待授权');
  await run('codex', {hook_event_name: 'Interrupt', session_id: 'parity'}, '');
  assert.equal(snapshot('codex').state, 'idle');
  assert.equal(snapshot('codex').label, '已中断');
  console.log('PASS: 16-phase tool & lifecycle parity across Antigravity and Codex hooks');

  // Ephemeral Codex Desktop internal background threads (e.g. Ambient Suggestions) must be ignored.
  await run('codex', {hook_event_name: 'PreToolUse', session_id: 'real-chat', cwd: '/PRIVATE/Studio', transcript_path: '/PRIVATE/rollout.jsonl', tool_name: 'apply_patch'}, '', {SLIZMPET_CLIENT: 'desktop'});
  assert.equal(snapshot('codex').session, 'real-chat');
  for (const payload of [
    {hook_event_name: 'UserPromptSubmit', session_id: 'ephemeral-null', cwd: '/PRIVATE/Studio', transcript_path: null},
    {hook_event_name: 'UserPromptSubmit', session_id: 'ephemeral-root', cwd: '/'},
    {hook_event_name: 'UserPromptSubmit', session_id: 'ephemeral-empty', cwd: ''},
    {hook_event_name: 'UserPromptSubmit', session_id: 'ephemeral-ambient', cwd: '/Users/me/.codex/ambient-suggestions/abc'},
  ]) {
    await run('codex', payload, '', {SLIZMPET_CLIENT: 'desktop'});
    assert.equal(snapshot('codex').session, 'real-chat', `should ignore ${payload.session_id}`);
  }
  // Codex CLI ephemeral sessions with a real workspace still report normally.
  await run('codex', {hook_event_name: 'UserPromptSubmit', session_id: 'cli-ephemeral', cwd: '/PRIVATE/Studio', transcript_path: null}, '', {SLIZMPET_CLIENT: 'cli'});
  assert.equal(snapshot('codex').session, 'cli-ephemeral');
  console.log('PASS: filter Codex Desktop ephemeral background threads while preserving CLI');
  {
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
    if(!win){
      const lock=`${log}.lock`,before=readFileSync(log),last=snapshot('codex');
      rmSync(lock);
      symlinkSync(log,lock);
      await run('codex',{hook_event_name:'Stop',session_id:'unlocked'},'');
      assert.deepEqual(readFileSync(log),before);
      assert.deepEqual(snapshot('codex'),last);
      console.log('PASS: no unlocked journal or snapshot writes on lock failure');
    }
  }
} finally {
  rmSync(dir, {recursive: true, force: true});
}
