import {chromium} from 'playwright';
import assert from 'node:assert/strict';
import {PNG} from 'pngjs';
import {mkdir} from 'node:fs/promises';
const browser=await chromium.launch({channel:'chrome',args:['--enable-unsafe-swiftshader']});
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
 for(const skin of ['Fortune','SantaPet'])for(const [width,height] of [[620,620],[390,844],[1280,720],[188,188]]){
  const page=await browser.newPage({viewport:{width,height},isMobile:width===390});
  page.on('pageerror',console.error);page.on('console',msg=>{if(msg.type()==='error')console.error(msg.text())});
  await page.goto(new URL(`../build/${skin}.html`,import.meta.url).href);
  await page.waitForFunction(()=>window.pet,{},{timeout:12000});
  assert.equal(await page.evaluate(()=>pet.status().bones),skin==='Fortune'?23:20);
  await page.evaluate(()=>{document.body.classList.remove('preview');pet.update({state:'idle',snow:false})});
  const shot=async name=>page.screenshot({path:`${path}/${skin}-${width}-${name}.png`,omitBackground:true});
  const idle=inspect(await shot('idle'));
  if(width===620){
    await page.mouse.move(135,190);
    assert(await page.evaluate(()=>pet.status().x<-.5 && pet.status().y>0));
    await page.mouse.move(310,248);
  }
  const states=width===620?['greeting','thinking','reading','searching','coding','drawing','running','dispatch','checking','waiting','reply','paused','oops','celebrate','sleep']:['coding'];
  for(const state of states){
    await page.evaluate(state=>pet.update({state}),state);
    await page.waitForFunction(s=>pet.status().weights[s]>.995,state);
    const img=await shot(state),top=inspect(img);
    if(state==='coding')assert(top<idle-Math.min(width,height)*.052);
    if(state==='running'||state==='coding'){
      await page.waitForTimeout(260);assert(!img.equals(await shot(`${state}-move`)));
    }
  }
  await page.mouse.move(width/2,height/2);await page.mouse.down();await page.mouse.move(width/2+95,height/2);await page.mouse.up();
  assert(await page.evaluate(()=>pet.status().yaw>.5));
  inspect(await shot('turn'));console.log('PASS',skin,width,height,states.join(','));await page.close();
 }
}finally{await browser.close()}
