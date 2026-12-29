import {chromium} from 'playwright';
import assert from 'node:assert/strict';
import {PNG} from 'pngjs';
import {mkdir} from 'node:fs/promises';
import {fileURLToPath} from 'node:url';
const args=['--enable-unsafe-swiftshader',...(process.platform==='win32'?['--use-gl=angle','--use-angle=swiftshader']:[])];
const browser=await chromium.launch({channel:'chrome',args});
const path='build/checks';await mkdir(path,{recursive:true});
function inspect(raw){
  const {width,height,data}=PNG.sync.read(raw);
  let left=width,top=height,right=0,bottom=0,n=0;
  for(let i=0;i<data.length;i+=4){
    if(data[i+3]<120)continue;
    const x=(i/4)%width,y=Math.floor(i/4/width);
    left=Math.min(x,left);right=Math.max(right,x);top=Math.min(y,top);bottom=Math.max(bottom,y);n++;
  }
  assert(n>Math.min(width,height)**2*.095 && left>0 && top>0 && right<width-1 && bottom<height-1,JSON.stringify({left,top,right,bottom,n}));
  return top;
}
try{
 for(const skin of ['Fortune','SlizmPet'])for(const [width,height] of [[620,620],[390,844],[1280,720],[188,188]]){
  const page=await browser.newPage({viewport:{width,height},isMobile:width===390});
  page.on('pageerror',console.error);page.on('console',msg=>{if(msg.type()==='error')console.error(msg.text())});
  await page.goto(new URL(`../build/${skin}.html`,import.meta.url).href);
  assert.match(await page.title(),/^SlizmPet /);
  assert.equal(await page.locator('canvas').getAttribute('aria-label'),'SlizmPet');
  await page.waitForFunction(()=>window.pet,{},{timeout:12000});
  assert.equal(await page.evaluate(()=>pet.status().bones),skin==='Fortune'?23:20);
  const before=await page.evaluate(()=>{document.body.classList.remove('preview');pet.update({state:'idle',snow:false});return pet.status().time});
  await page.waitForFunction(t=>pet.status().time>t,before);
  const shot=async name=>page.screenshot({path:`${path}/${skin}-${width}-${name}.png`,omitBackground:true});
  const idle=inspect(await shot('idle'));
  if(width===620){
    await page.mouse.move(135,190);
    assert(await page.evaluate(()=>pet.status().x<-.5 && pet.status().y>0));
    await page.waitForFunction(()=>pet.status().iris[0]<-.7 && pet.status().iris[1]>.3);
    inspect(await shot('look-left'));
    await page.mouse.move(485,395);
    await page.waitForFunction(()=>pet.status().iris[0]>.7 && pet.status().iris[1]<-.3);
    inspect(await shot('look-right'));
    await page.evaluate(()=>pet.update({quiet:true}));
    await page.waitForFunction(()=>pet.status().iris.every(v=>v===0));
    await page.evaluate(()=>pet.update({quiet:false}));
    await page.waitForFunction(()=>pet.status().iris[0]>.7);
    await page.evaluate(()=>pet.update({drag:true}));
    await page.waitForFunction(()=>Math.abs(pet.status().iris[0])<.01);
    await page.evaluate(()=>pet.update({drag:false}));
    await page.waitForFunction(()=>pet.status().iris[0]>.7);
  }
  const allStates=['idle','greeting','thinking','reading','searching','coding','drawing','running','dispatch','checking','waiting','reply','paused','oops','celebrate','sleep'];
  const states=width===620?allStates.slice(1):['coding'];
  for(const state of states){
    await page.evaluate(state=>pet.update({state}),state);
    await page.waitForFunction(s=>pet.status().weights[s]>.995,state);
    assert(await page.evaluate(()=>pet.status().iris.every(v=>Math.abs(v)<.006)));
    if(width===620 && state==='greeting')await page.mouse.move(310,291);
    const img=await shot(state),top=inspect(img);
    if(state==='coding')assert(top<idle-Math.min(width,height)*.052);
    if(state==='running'||state==='coding'){
      await page.waitForTimeout(260);assert(!img.equals(await shot(`${state}-move`)));
    }
  }
  if(width===188){
    for(const state of allStates){
      await page.evaluate(s=>pet.update({state:s,quiet:true,x:1,y:1}),state);
      await page.waitForFunction(s=>pet.status().weights[s]>.995,state);
      assert(await page.evaluate(()=>pet.status().iris.every(v=>v===0)));
      inspect(await page.screenshot({omitBackground:true}));
    }
    await page.evaluate(()=>pet.update({state:'idle',quiet:false,x:0,y:0}));
    await page.waitForFunction(()=>pet.status().weights.idle>.995);
  }
  await page.mouse.move(width/2,height/2);await page.mouse.down();await page.mouse.move(width/2+95,height/2);await page.mouse.up();
  assert(await page.evaluate(()=>pet.status().yaw>.5));
  inspect(await shot('turn'));
  assert(await page.evaluate(()=>{
    const gl=document.querySelector('canvas').getContext('webgl2'),old=pet;
    old.dispose();old.dispose();old.update({visible:true});
    return !window.pet && gl.isContextLost();
  }));
  console.log('PASS',skin,width,height,states.join(','));await page.close();
 }
 for(const tauri of [false,true]){
  const page=await browser.newPage({viewport:{width:188,height:188}});
  await page.addInitScript(tauri=>{
    window.messages=[];
    window.webkit={messageHandlers:{slizmpet:{postMessage:value=>messages.push(`swift:${value}`)}}};
    if(tauri)window.hostBridge={postMessage:value=>messages.push(`tauri:${value}`)};
  },tauri);
  await page.goto(new URL('../build/Fortune.html',import.meta.url).href);
  await page.waitForFunction(()=>messages.length);
  assert.deepEqual(await page.evaluate(()=>[messages,document.body.className]),[[tauri?'tauri:ready':'swift:ready'],'']);
  assert(await page.evaluate(()=>{
    pet.update({visible:false});
    const hidden=pet.status().time;
    pet.update({state:'running'});
    if(pet.status().time!==hidden)return false;
    pet.update({visible:true});
    return pet.status().time>hidden && pet.status().weights.running>0;
  }));
  await page.evaluate(()=>pet.update({quiet:true,state:'coding'}));
  await page.waitForFunction(()=>pet.status().weights.coding>.99999);
  await page.waitForTimeout(800);
  const parked=await page.evaluate(()=>pet.status().time);
  await page.waitForTimeout(450);
  assert.equal(await page.evaluate(()=>pet.status().time),parked);
  await page.setViewportSize({width:212,height:212});
  await page.waitForFunction(t=>pet.status().time>t,parked);
  inspect(await page.screenshot({omitBackground:true}));
  await page.evaluate(()=>pet.update({state:'waiting'}));
  await page.waitForFunction(()=>pet.status().weights.waiting>.995);
  await page.evaluate(()=>pet.update({quiet:false,state:'idle'}));
  await page.waitForFunction(()=>pet.status().weights.idle>.995);
  await page.close();
 }
 console.log('PASS native host priority, reduced-motion parking, resize, wake and WebGL disposal');
 const shell=await browser.newPage({viewport:{width:188,height:188}});
 const errors=[];
 shell.on('pageerror',err=>errors.push(err.message));
 await shell.route('https://pet.test/*',route=>{
   const name=new URL(route.request().url()).pathname.slice(1);
   return route.fulfill({path:fileURLToPath(new URL(`../build/tauri/${name}`,import.meta.url))});
 });
 await shell.addInitScript(()=>{
   window.log=[];
   window.__TAURI__={core:{invoke:async(cmd,args)=>{
     if(cmd==='hit_mask')window.bits=args.bits;
     else if(cmd==='scene_status')log.push(args.message);
     else log.push(args.name);
   }}};
 });
 await shell.goto('https://pet.test/pet.html');
 await shell.evaluate(()=>{
   present('fortune','active');
   present('studio','active');
 });
 await shell.waitForFunction(()=>window.pet?.status().bones===20);
 await shell.evaluate(()=>{configure({state:'waiting',busy:true,dual:true,quiet:false,snow:false});look(35,-45)});
 assert.deepEqual(await shell.evaluate(()=>{const {state,dual,x,y,snow}=pet.status();return [state,dual,x,y,snow]}),['waiting',true,.35,-.45,false]);
 await shell.evaluate(()=>configure({state:'idle',busy:false,dual:false,quiet:true,snow:false}));
 assert.equal(await shell.evaluate(()=>pet.status().x),0);
 await shell.waitForFunction(()=>window.bits?.length===512 && bits[260]&1);
 assert.equal(await shell.evaluate(()=>bits[0]),0);
 inspect(await shell.screenshot({omitBackground:true}));
 await shell.waitForFunction(()=>pet.status().weights.idle>.99999);
 await shell.waitForTimeout(1300);
 await shell.evaluate(()=>{
   window.loss=document.querySelector('canvas').getContext('webgl2').getExtension('WEBGL_lose_context');
   loss.loseContext();
 });
 await shell.waitForFunction(()=>!document.images[0].hidden && log.at(-1)==='context-lost',null,{timeout:4000});
 inspect(await shell.screenshot({omitBackground:true}));
 await shell.evaluate(()=>configure({state:'reading',busy:true,quiet:true,snow:false}));
 await shell.evaluate(()=>loss.restoreContext());
 await shell.waitForFunction(()=>document.images[0].hidden && log.at(-1)==='ready' && pet.status().weights.reading>.995);
 inspect(await shell.screenshot({omitBackground:true}));
 await shell.mouse.click(94,94);
 await shell.mouse.click(94,94,{button:'right'});
 await shell.evaluate(()=>present('studio','sleep'));
 await shell.waitForFunction(()=>!window.pet && document.images[0].naturalWidth===394);
 assert.equal(await shell.locator('canvas').count(),0);
 inspect(await shell.screenshot({omitBackground:true}));
 await shell.setViewportSize({width:72,height:84});
 await shell.evaluate(()=>present('fortune','edge'));
 await shell.waitForFunction(()=>document.images[0].naturalWidth===302);
 inspect(await shell.screenshot({omitBackground:true}));
 await shell.setViewportSize({width:188,height:188});
 await shell.evaluate(()=>present('fortune','active'));
 await shell.waitForFunction(()=>window.pet?.status().bones===23);
 assert.deepEqual(await shell.evaluate(()=>log),['loaded','ready','context-lost','ready','press','release','menu','ready']);
 assert.deepEqual(errors,[]);
 console.log('PASS shell: cancelled load, hit mask, context recovery, pointer capture, menu, sleep, edge and wake');
}finally{await browser.close()}
