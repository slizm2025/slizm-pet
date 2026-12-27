import {createElement, Terminal, CodeXml, Triangle, Command, PlayCircle, Clock, Layers, X,
  LockKeyhole, MessageCircleMore, CircleCheck, CircleAlert, CirclePause, Sparkles, Hand, BookOpen,
  Search, Palette, Send, ListChecks, Moon, Coffee, ExternalLink, SquareTerminal} from 'lucide';

const phases={
  idle:[Coffee,'待机'],greeting:[Hand,'收到请求'],thinking:[Sparkles,'思考中'],reading:[BookOpen,'查阅文件'],
  searching:[Search,'检索资料'],coding:[CodeXml,'编辑代码'],drawing:[Palette,'绘制插画'],running:[Terminal,'执行命令'],
  dispatch:[Send,'分派任务'],checking:[ListChecks,'整理结果'],waiting:[LockKeyhole,'等待授权'],reply:[MessageCircleMore,'等待回复'],
  paused:[CirclePause,'已中断'],oops:[CircleAlert,'出现错误'],celebrate:[CircleCheck,'已完成'],sleep:[Moon,'休眠中'],
};
const symbols={Codex:Command,Antigravity:Triangle,'Codex CLI':SquareTerminal,'agy CLI':SquareTerminal,'预览':PlayCircle};
const {invoke}=window.__TAURI__.core;
const list=document.querySelector('main'),tasks=document.body.classList.contains('tasks');
const icon=shape=>createElement(shape,{'aria-hidden':true});
function text(cls,value){
  const span=document.createElement('span');span.className=cls;span.textContent=value;return span;
}
let timer,revision=0,tailX=null,below=false;
function contourPath(w,h,rows){
  const bx=9,by=below?14:8,bw=Math.max(40,w-18),bh=Math.max(36,h-22);
  const r=Math.min(rows===1?19:17,bh/2,bw/2);
  const x0=bx,y0=by,x1=bx+bw,y1=by+bh;
  const tx=Math.min(x1-r-10,Math.max(x0+r+10,tailX??w/2));
  if(below){
    return [
      `M ${tx-10} ${y0}`,
      `C ${tx-4} ${y0} ${tx-3} ${y0-6} ${tx} ${y0-6}`,
      `C ${tx+3} ${y0-6} ${tx+4} ${y0} ${tx+10} ${y0}`,
      `L ${x1-r} ${y0} A ${r} ${r} 0 0 1 ${x1} ${y0+r}`,
      `L ${x1} ${y1-r} A ${r} ${r} 0 0 1 ${x1-r} ${y1}`,
      `L ${x0+r} ${y1} A ${r} ${r} 0 0 1 ${x0} ${y1-r}`,
      `L ${x0} ${y0+r} A ${r} ${r} 0 0 1 ${x0+r} ${y0} Z`
    ].join(' ');
  }
  return [
    `M ${tx+10} ${y1}`,
    `C ${tx+4} ${y1} ${tx+3} ${y1+6} ${tx} ${y1+6}`,
    `C ${tx-3} ${y1+6} ${tx-4} ${y1} ${tx-10} ${y1}`,
    `L ${x0+r} ${y1} A ${r} ${r} 0 0 1 ${x0} ${y1-r}`,
    `L ${x0} ${y0+r} A ${r} ${r} 0 0 1 ${x0+r} ${y0}`,
    `L ${x1-r} ${y0} A ${r} ${r} 0 0 1 ${x1} ${y0+r}`,
    `L ${x1} ${y1-r} A ${r} ${r} 0 0 1 ${x1-r} ${y1} Z`
  ].join(' ');
}
function drawShell(){
  if(tasks)return;
  const svg=document.querySelector('.chrome');
  if(!svg)return;
  const w=innerWidth||248,rows=Math.max(1,list.children.length),h=Math.max(28+34*rows,innerHeight||62);
  document.body.classList.toggle('below',below);
  svg.setAttribute('viewBox',`0 0 ${w} ${h}`);
  const d=contourPath(w,h,rows);
  for(const path of svg.querySelectorAll('path'))path.setAttribute('d',d);
}
window.placeTail=(x,isBelow)=>{tailX=x;below=!!isBelow;drawShell()};
function elapsed(task){
  const seconds=Math.floor(Math.max(0,(task.ended?task.updatedAt:Date.now()/1000)-task.started));
  const pad=v=>String(v).padStart(2,'0');
  return (seconds>=3600?`${Math.floor(seconds/3600)}:`:'')+`${pad(Math.floor(seconds/60)%60)}:${pad(seconds%60)}`;
}
function tick(){
  for(const row of list.children){
    if(row.task.ended)continue;
    const time=row.querySelector('.time'),value=elapsed(row.task);
    if(time.textContent!==value)time.textContent=value;
  }
}
function render(task,icons){
  const {agent,phase,id,count}=task;
  const cli=agent.endsWith(' CLI'),preview=agent==='预览';
  const [shape,title]=phases[phase]||phases.idle;
  const row=document.createElement('button');row.type='button';row.className=phase;row.task=task;
  row.artwork=icons[agent];
  const art=text('art','');
  if(icons[agent]){const img=new Image();img.alt='';img.src=icons[agent];art.append(img)}
  else art.append(icon(symbols[agent]||Command));
  const status=text('status',title);status.prepend(icon(shape));
  const name=text('agent','');
  name.append(text('name',agent));
  if(count>1)name.append(text('count',count>99?' 99+':` ×${count}`));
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
    row.append(name,status);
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

function matches(row,item,icons){
  const old=row.task;
  return old.phase===item.phase && old.count===item.count && row.artwork===icons[item.agent] &&
    (!tasks || (old.project===item.project && old.fromLog===item.fromLog && old.started===item.started &&
      old.ended===item.ended && (!item.ended || old.updatedAt===item.updatedAt)));
}
const key=item=>`${item.agent}:${item.id}`;
window.refresh=async()=>{
  const seq=++revision;
  const {items,icons,preview,quiet,tail,skin}=await invoke('activities');
  if(seq!==revision)return;
  if(!tasks&&tail){tailX=tail.x;below=!!tail.below}
  document.body.classList.toggle('quiet',quiet);
  if(!tasks&&!items.length&&preview)items.push({agent:'预览',phase:preview});
  if(tasks){
    const total=document.querySelector('#total'),summary=`${items.length} 个会话`;
    if(total.textContent!==summary)total.textContent=summary;
    const att=document.querySelector('#attention');
    if(att){
      const waiting=items.filter(i=>i.phase==='waiting'||i.phase==='reply').length;
      att.hidden=!items.length;
      att.classList.toggle('calm',waiting===0);
      const label=waiting>0?`${waiting} 个待处理`:'无需操作';
      if(att.textContent!==label)att.textContent=label;
    }
    const art=document.querySelector('#empty img');
    if(art&&skin&&art.getAttribute('src')!==`${skin}-idle.png`)art.src=`${skin}-idle.png`;
    document.querySelector('#empty').hidden=!!items.length;
    list.hidden=!items.length;
  }
  const current=new Map(Array.from(list.children,row=>[key(row.task),row]));
  const rows=items.map(item=>{
    const row=current.get(key(item));
    if(!row||!matches(row,item,icons))return render(item,icons);
    row.task=item;
    return row;
  });
  if(rows.length!==list.children.length || rows.some((row,i)=>row!==list.children[i])){
    const active=document.activeElement?.task,scroll=list.scrollTop;
    for(const [i,row] of rows.entries()){
      const old=list.children[i];
      if(old===row)continue;
      if(old && key(old.task)===key(row.task))old.replaceWith(row);
      else list.insertBefore(row,old??null);
    }
    while(list.children.length>rows.length)list.lastElementChild.remove();
    list.scrollTop=scroll;
    if(active)rows.find(r=>key(r.task)===key(active))?.focus({preventScroll:true});
  }
  drawShell();
};
if(tasks){
  document.querySelector('#head-icon')?.append(icon(Layers));
  const closeBtn=document.querySelector('#win-close');
  if(closeBtn){
    closeBtn.append(icon(X));
    const close=()=>invoke('close_tasks').catch(()=>{});
    closeBtn.onclick=close;
    closeBtn.onkeydown=e=>{if(e.key==='Enter'||e.key===' ')close()};
  }
  setInterval(tick,1000);
}
else addEventListener('resize',drawShell);
window.refresh();
