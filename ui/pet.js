import {mount} from '../Scene/pet.js';

const {invoke}=window.__TAURI__.core;
const input=name=>invoke('input',{name});
const still=document.querySelector('img');
const mask=document.createElement('canvas');
mask.width=mask.height=64;
const ctx=mask.getContext('2d',{willReadFrequently:true});
let dispose,timer,mode,tracking=false,lastMask=-Infinity,dragging=false;
let settings={state:'idle',busy:false,quiet:false,snow:true};
const reduced=matchMedia('(prefers-reduced-motion: reduce)');
function sync(){
  const quiet=reduced.matches||settings.quiet;
  document.body.classList.toggle('quiet',quiet);
  window.pet?.update({...settings,quiet,drag:dragging,...(quiet?{x:0,y:0}:{})});
}
reduced.addEventListener('change',sync);
window.configure=next=>{settings=next;sync();scheduleSleep()};
window.look=(x,y)=>{
  if(!reduced.matches&&!settings.quiet&&!dragging)window.pet?.update({x:x/100,y:y/100});
};

// Sample WebGL before the browser clears its non-preserved drawing buffer.
function sendMask(source){
  const {x,y,width,height}=source.getBoundingClientRect();
  ctx.clearRect(0,0,64,64);
  ctx.drawImage(source,x*64/innerWidth,y*64/innerHeight,width*64/innerWidth,height*64/innerHeight);
  const {data}=ctx.getImageData(0,0,64,64);
  const bits=new Uint8Array(512);
  for(let i=0;i<4096;i++)if(data[i*4+3]>=64)bits[i>>3]|=1<<(i&7);
  // A new WebView can report a blank first frame. Retry before enabling clicks.
  if(!bits.some(Boolean))return;
  invoke('hit_mask',{bits:Array.from(bits)});
  if(source!==still)lastMask=performance.now();
}

function scheduleSleep(){
  clearTimeout(timer);
  if(mode==='active'&&!settings.busy&&!dragging)timer=setTimeout(()=>input('sleep'),90000);
}

let pointer=null;
window.track=inside=>{tracking=inside};
window.drag=value=>{
  dragging=value;
  if(!value)pointer=null;
  window.pet?.update({drag:value});
  scheduleSleep();
};
window.greet=()=>{
  window.pet?.update({wave:true});
  scheduleSleep();
};
window.present=(skin,state)=>{
  dispose?.();
  dispose=null;
  document.querySelector('canvas')?.remove();
  mode=state;
  dragging=false;
  pointer=null;
  document.body.className=`${skin} ${state}`;
  sync();
  still.hidden=false;
  still.src=`${skin}-${mode==='sleep'?'sleep':'idle'}.png`;
  if(still.complete&&still.naturalWidth)staticMask();
  scheduleSleep();
  if(mode!=='active')return;
  const canvas=document.createElement('canvas');
  canvas.setAttribute('aria-label',skin==='fortune'?'锦福':'绘本圣诞');
  document.body.append(canvas);
  lastMask=-Infinity;
  dispose=mount(canvas,skin==='fortune',{
    rendered(source){
      if(lastMask===-Infinity||(tracking&&!dragging&&performance.now()-lastMask>=120))sendMask(source);
    },
    postMessage(message){
      if(message!=='ready'){
        canvas.remove();
        invoke('scene_status',{message});
        return;
      }
      still.hidden=true;
      sync();
      invoke('scene_status',{message,bones:window.pet.status().bones});
    }
  });
};
function staticMask(){if(!still.hidden&&still.naturalWidth)sendMask(still)}
still.onload=staticMask;
addEventListener('resize',staticMask);
addEventListener('pagehide',()=>dispose?.());
addEventListener('contextmenu',e=>{e.preventDefault();input('menu')});
addEventListener('pointerdown',e=>{
  if(e.button!==0||pointer!==null||e.ctrlKey)return;
  pointer=e.pointerId;
  document.body.setPointerCapture(pointer);
  clearTimeout(timer);
  input('press');
});
function release(e){
  if(pointer!==e.pointerId)return;
  pointer=null;
  input(e.type==='pointerup'?'release':'cancel');
  scheduleSleep();
}
for(const type of ['pointerup','pointercancel','lostpointercapture'])addEventListener(type,release);
input('loaded');
