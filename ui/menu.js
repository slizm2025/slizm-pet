import {
  createElement, Eye, LayoutList, Music, RotateCcw, EyeOff, Power, Terminal, Command, Triangle, SquareTerminal,
} from 'lucide';

const { invoke } = window.__TAURI__.core;
const icon = shape => createElement(shape, { 'aria-hidden': true });
const symbols = { Codex: Command, Antigravity: Triangle, 'Codex CLI': SquareTerminal, 'agy CLI': SquareTerminal };
const phaseLabels = {
  idle: '待机', greeting: '挥手', thinking: '思考中', reading: '查阅文件', searching: '检索资料',
  coding: '编辑代码', drawing: '绘制插画', running: '执行命令', dispatch: '分派任务', checking: '整理结果',
  waiting: '等待授权', reply: '等待回复', paused: '已中断', oops: '出现错误', celebrate: '已完成', sleep: '打盹',
};
const motionGroups = [
  ['日常', [['idle', '待机'], ['greeting', '挥手'], ['sleep', '打盹']]],
  ['工作', [['thinking', '思考'], ['reading', '查阅'], ['searching', '检索'], ['coding', '编辑'],
    ['drawing', '绘画'], ['running', '命令'], ['dispatch', '分派'], ['checking', '整理']]],
  ['状态', [['waiting', '等待授权'], ['reply', '等待回复'], ['paused', '已中断'], ['oops', '出错'], ['celebrate', '已完成']]],
];
const closeAfter = new Set(['show', 'tasks', 'hide', 'quit']);

const btnShow = document.querySelector('#btn-show');
const btnTasks = document.querySelector('#btn-tasks');
btnShow.append(icon(Eye));
btnTasks.append(icon(LayoutList));
document.querySelector('#btn-reset').prepend(icon(RotateCcw));
document.querySelector('#btn-hide').prepend(icon(EyeOff));
document.querySelector('#btn-quit').prepend(icon(Power));

let revision = 0;

async function run(id) {
  await invoke('menu_action', { id });
  if (closeAfter.has(id) || id.startsWith('agent:')) {
    await invoke('menu_close').catch(() => {});
  } else {
    setTimeout(() => window.refreshMenu?.(), 50);
  }
}

document.addEventListener('click', e => {
  const btn = e.target.closest('[data-action]');
  if (!btn) return;
  run(btn.dataset.action);
});

btnShow.onclick = () => run('show');
btnTasks.onclick = () => run('tasks');

const tabs = document.querySelectorAll('#tabs [role="tab"]');
const panes = document.querySelectorAll('.pane');
tabs.forEach(tab => {
  tab.onclick = () => {
    const want = tab.dataset.tab;
    tabs.forEach(t => t.setAttribute('aria-selected', String(t.dataset.tab === want)));
    panes.forEach(p => { p.hidden = p.dataset.pane !== want; });
  };
});

const sizeRange = document.querySelector('#size-range');
const sizeVal = document.querySelector('#size-val');
sizeRange.oninput = () => { sizeVal.textContent = `${sizeRange.value}%`; };
sizeRange.onchange = () => run(`size:${sizeRange.value}`);

addEventListener('keydown', e => {
  if (e.key === 'Escape') invoke('menu_close').catch(() => {});
});

function makeToggle(id, title, on) {
  const row = document.createElement('button');
  row.type = 'button';
  row.className = 'toggle-row';
  row.role = 'switch';
  row.setAttribute('aria-checked', String(!!on));
  row.dataset.action = id;
  const label = document.createElement('span');
  label.className = 'toggle-title';
  label.textContent = title;
  const sw = document.createElement('span');
  sw.className = 'switch';
  row.append(label, sw);
  return row;
}

window.refreshMenu = async () => {
  const seq = ++revision;
  const data = await invoke('menu_state');
  if (seq !== revision || !data) return;
  const { settings: s, preview, hookMessage, rows, taskCount, icons, tones, volumes } = data;
  document.body.classList.toggle('quiet', !!s.quiet);
  document.querySelector('#avatar').src = s.studio ? 'studio-idle.png' : 'fortune-idle.png';
  const sub = preview
    ? `动作预览 · ${phaseLabels[preview] || preview}`
    : taskCount > 0
      ? `${taskCount} 个活跃会话`
      : `${s.studio ? '绘本圣诞' : '锦福'} · 待机中`;
  document.querySelector('#subtitle').textContent = sub;

  btnTasks.querySelector('.badge-dot')?.remove();
  if (taskCount > 0) {
    const dot = document.createElement('span');
    dot.className = 'badge-dot';
    btnTasks.append(dot);
  }

  const liveCard = document.querySelector('#live-card');
  const liveList = document.querySelector('#live-list');
  liveCard.hidden = !rows.length;
  document.querySelector('#live-count').textContent = `${taskCount} 个`;
  liveList.replaceChildren(...rows.map(r => {
    const b = document.createElement('button');
    b.type = 'button';
    b.className = `live-row ${r.phase}`;
    b.dataset.action = `agent:${r.agent}`;
    if (icons[r.agent]) {
      const img = new Image();
      img.alt = '';
      img.src = icons[r.agent];
      b.append(img);
    } else {
      b.append(icon(symbols[r.agent] || Terminal));
    }
    const name = document.createElement('span');
    name.className = 'live-name';
    name.textContent = r.count > 1 ? `${r.agent} ×${r.count}` : r.agent;
    const st = document.createElement('span');
    st.className = 'live-status';
    st.textContent = phaseLabels[r.phase] || r.phase;
    b.append(name, st);
    return b;
  }));

  document.querySelectorAll('#skin-seg button').forEach(b => {
    const active = (b.dataset.action === 'studio') === !!s.studio;
    b.classList.toggle('active', active);
    b.setAttribute('aria-checked', String(active));
  });
  sizeRange.value = String(s.size);
  sizeVal.textContent = `${s.size}%`;

  document.querySelector('#toggle-list').replaceChildren(
    makeToggle('dock', '拖到左右边缘收起', s.dock),
    makeToggle('snow', s.studio ? '飘雪' : '飘落花瓣', s.snow),
    makeToggle('quiet', '减少动态效果', s.quiet),
    makeToggle('bubble', '任务期间显示气泡', s.bubble),
    makeToggle('logs', 'Codex 本地日志兜底', s.logs),
    makeToggle('ag-logs', 'Antigravity 本地日志兜底', s.ag_logs),
  );

  const msg = document.querySelector('#hook-msg');
  msg.hidden = !hookMessage;
  msg.textContent = hookMessage || '';

  document.querySelector('#sound-toggle').replaceChildren(
    makeToggle('sounds', '启用声音通知', s.sounds),
  );
  document.querySelector('#tone-grid').replaceChildren(...tones.map(([id, title]) => {
    const b = document.createElement('button');
    b.type = 'button';
    b.className = `tone-btn${s.tone === id ? ' active' : ''}`;
    b.dataset.action = `tone:${id}`;
    b.append(icon(Music), document.createTextNode(title));
    return b;
  }));
  document.querySelector('#vol-val').textContent = `${s.volume}%`;
  document.querySelector('#vol-seg').replaceChildren(...volumes.map(v => {
    const b = document.createElement('button');
    b.type = 'button';
    b.className = s.volume === v ? 'active' : '';
    b.dataset.action = `volume:${v}`;
    b.textContent = `${v}%`;
    return b;
  }));

  document.querySelector('#preview-bar').hidden = !preview;
  document.querySelector('#motion-groups').replaceChildren(...motionGroups.map(([gTitle, items]) => {
    const group = document.createElement('div');
    group.className = 'motion-group';
    const gt = document.createElement('div');
    gt.className = 'motion-group-title';
    gt.textContent = gTitle;
    const chips = document.createElement('div');
    chips.className = 'motion-chips';
    for (const [id, label] of items) {
      const c = document.createElement('button');
      c.type = 'button';
      c.className = `chip${preview === id ? ' active' : ''}`;
      c.dataset.action = `phase:${id}`;
      c.textContent = label;
      chips.append(c);
    }
    group.append(gt, chips);
    return group;
  }));
};

window.refreshMenu();
