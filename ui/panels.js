import {createElement, Terminal, CodeXml, Triangle, Command, PlayCircle, Clock, ChevronRight,
  LockKeyhole, MessageCircle, CircleCheck, CircleAlert, Pause, Sparkles, Hand, BookOpen,
  Search, Palette, Send, ListChecks, Moon, Coffee, ExternalLink, SquareTerminal} from 'lucide';

const phases={
  idle:[Coffee,'待机'],greeting:[Hand,'收到请求'],thinking:[Sparkles,'思考中'],reading:[BookOpen,'查阅文件'],
  searching:[Search,'检索资料'],coding:[CodeXml,'编辑代码'],drawing:[Palette,'绘制插画'],running:[Terminal,'执行命令'],
  dispatch:[Send,'分派任务'],checking:[ListChecks,'整理结果'],waiting:[LockKeyhole,'等待授权'],reply:[MessageCircle,'等待回复'],
  paused:[Pause,'已中断'],oops:[CircleAlert,'出现错误'],celebrate:[CircleCheck,'已完成'],sleep:[Moon,'休眠中'],
};
const symbols={Codex:Command,Antigravity:Triangle,'Codex CLI':SquareTerminal,'agy CLI':SquareTerminal,'预览':PlayCircle};
const {invoke}=window.__TAURI__.core;
const list=document.querySelector('main'),tasks=document.body.classList.contains('tasks');
const icon=shape=>createElement(shape,{'aria-hidden':true});
function text(cls,value){
  const span=document.createElement('span');span.className=cls;span.textContent=value;return span;
}
let timer,revision=0;
function elapsed(task){
  const seconds=Math.floor(Math.max(0,(task.ended?task.updatedAt:Date.now()/1000)-task.started));
  const pad=v=>String(v).padStart(2,'0');
  return (seconds>=3600?`${Math.floor(seconds/3600)}:`:'')+`${pad(Math.floor(seconds/60)%60)}:${pad(seconds%60)}`;
}
function tick(){for(const row of list.children)row.querySelector('.time').textContent=elapsed(row.task)}
function render(task,icons){
  const {agent,phase,id,count}=task;
  const cli=agent.endsWith(' CLI'),preview=agent==='预览';
  const [shape,title]=phases[phase]||phases.idle;
  const row=document.createElement('button');row.type='button';row.className=phase;row.task=task;
  const art=text('art','');
  if(icons[agent]){const img=new Image();img.alt='';img.src=icons[agent];art.append(img)}
  else art.append(icon(symbols[agent]||Command));
  const status=text('status',title);status.prepend(icon(shape));
  const name=text('agent',count>1?`${agent} ×${count}`:agent);
  row.append(art);
  if(tasks){
    const heading=text('heading','');
    const project=text('project',task.project||'未命名项目');project.title=project.textContent;
    heading.append(project,status);
    const meta=text('meta','');
    meta.append(name,text('suffix',id?`#${id.slice(-6)}`:'未标识'),text('source',task.fromLog?'日志':'Hook'));
    const clock=text('clock','');clock.append(icon(Clock),text('time',elapsed(task)));meta.append(clock);
    const body=text('body','');body.append(heading,meta);
    row.append(body,icon(cli?Terminal:ExternalLink));
    row.title=cli?'在原终端中继续':`打开 ${agent}`;
  }else{
    row.append(name,status,icon(ChevronRight));
    row.title=preview?'动作预览':cli||count>1?'打开任务面板':`打开 ${agent}`;
  }
  row.disabled=preview;
  row.onclick=async()=>{
    const message=await invoke('select',{agent,id}).catch(()=>'无法打开任务');
    if(tasks){
      clearTimeout(timer);const footer=document.querySelector('footer');footer.textContent=message;
      timer=setTimeout(()=>footer.textContent='',3000);
    }
  };
  return row;
}

window.refresh=async()=>{
  const seq=++revision;
  const {items,icons,preview,quiet}=await invoke('activities');
  if(seq!==revision)return;
  document.body.classList.toggle('quiet',quiet);
  if(!tasks&&!items.length&&preview)items.push({agent:'预览',phase:preview});
  if(tasks){
    document.querySelector('#total').textContent=`${items.length} 个会话`;
    document.querySelector('#empty').hidden=!!items.length;
    list.hidden=!items.length;
  }
  const active=document.activeElement?.task,scroll=list.scrollTop;
  const rows=items.map(item=>render(item,icons));
  list.replaceChildren(...rows);list.scrollTop=scroll;
  if(active)rows.find(r=>r.task.agent===active.agent&&r.task.id===active.id)?.focus({preventScroll:true});
};
if(tasks)setInterval(tick,1000);
window.refresh();
