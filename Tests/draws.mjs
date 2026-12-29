import assert from 'node:assert/strict';
import {chromium} from 'playwright';
import {mkdir} from 'node:fs/promises';

// Compare the same idle frame with and without particles, independent of GPU speed.
const args=['--enable-unsafe-swiftshader',...(process.platform==='win32'?['--use-gl=angle','--use-angle=swiftshader']:[])];
const browser=await chromium.launch({channel:'chrome',args});
try{
  await mkdir('build/checks',{recursive:true});
  for(const skin of ['Fortune','SlizmPet']){
    const page=await browser.newPage({viewport:{width:376,height:376}});
    await page.addInitScript(()=>{
      let next;
      window.requestAnimationFrame=fn=>{next=fn;return 1};
      window.step=ms=>next(ms);
    });
    await page.goto(new URL(`../build/${skin}.html`,import.meta.url).href);
    await page.waitForFunction(()=>window.pet,null,{polling:50});
    const stats=await page.evaluate(()=>{
      const gl=document.querySelector('canvas').getContext('webgl2');
      let calls,triangles;
      for(const name of ['drawArrays','drawElements','drawArraysInstanced','drawElementsInstanced']){
        const draw=gl[name].bind(gl);
        gl[name]=(...args)=>{
          calls++;
          const count=args[name.startsWith('drawArrays')?2:1];
          triangles+=count/3*(name.endsWith('Instanced')?args.at(-1):1);
          draw(...args);
        };
      }
      function frame(snow,ms){
        calls=triangles=0;
        pet.update({snow});step(ms);
        return {calls,triangles};
      }
      const off=frame(false,50),on=frame(true,100);
      return {off,on};
    });
    console.log(skin,stats);
    await page.screenshot({path:`build/checks/${skin}-particles.png`,omitBackground:true});
    assert(stats.off.calls>0 && stats.off.calls<=36);
    assert.equal(stats.on.calls-stats.off.calls,skin==='Fortune'?2:1);
    const extra=stats.on.triangles-stats.off.triangles;
    assert(extra>0 && extra<=19*168);
    await page.close();
  }
}finally{await browser.close()}
