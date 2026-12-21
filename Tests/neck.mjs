import assert from 'node:assert/strict';
import {chromium} from 'playwright';
import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';

const url=pathToFileURL(resolve(process.argv[2]??'build/Fortune.html'));
const args=['--enable-unsafe-swiftshader',...(process.platform==='win32'?['--use-gl=angle','--use-angle=swiftshader']:[])];
const browser=await chromium.launch({channel:'chrome',args});
try {
  const page=await browser.newPage({viewport:{width:500,height:500}});
  page.on('pageerror',console.error);
  await page.addInitScript(()=>{
    let queue=[],time=0;
    window.requestAnimationFrame=cb=>queue.push(cb);
    window.frame=()=>{
      time+=50;
      const jobs=queue;queue=[];
      for(const job of jobs)job(time);
    };
  });
  await page.goto(url.href);
  await page.waitForFunction(()=>window.pet,null,{polling:50});
  const result=await page.evaluate(()=>{
    // Read immediately after drawing: the transparent WebGL buffer is not preserved.
    const canvas=document.querySelector('canvas');
    const gl=canvas.getContext('webgl2');
    const strip=new Uint8Array(11*94*4);
    const gaps=[];
    let frames=0;
    for(const x of [1,-1])for(const state of ['thinking','dispatch','celebrate','idle','oops','greeting','running','sleep']){
      pet.update({state,x,y:1,dual:true,snow:false,drag:state==='idle'});
      for(let i=1;i<=30;i++){
        frame();frames++;
        // Covers the path of the chin and collar from landing through lift-off.
        gl.readPixels(245,206,11,94,gl.RGBA,gl.UNSIGNED_BYTE,strip);
        if(strip.some((a,j)=>j%4===3&&a<120))gaps.push({x,state,ms:i*50});
      }
    }
    return {frames,gaps,renderer:gl.getParameter(gl.RENDERER),size:[canvas.width,canvas.height]};
  });
  assert.equal(result.gaps.length,0,`Transparent neck frames (${result.renderer} ${result.size.join('x')}): ${JSON.stringify(result.gaps.slice(0,8))}`);
  console.log('PASS Fortune neck continuity:',result.frames,'frames');
} finally {await browser.close()}
