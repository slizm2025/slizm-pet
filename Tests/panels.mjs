import assert from 'node:assert/strict';
import {chromium} from 'playwright';
import {mkdir} from 'node:fs/promises';
import {fileURLToPath} from 'node:url';

const browser=await chromium.launch({channel:'chrome'});
await mkdir('build/checks',{recursive:true});
const now=Date.now()/1000;
const allPhases=['idle','greeting','thinking','reading','searching','coding','drawing','running','dispatch','checking','waiting','reply','paused','oops','celebrate','sleep'];
const items=['Codex','agy CLI','Antigravity','Codex CLI'].map((agent,i)=>({
  agent,id:`11111111-2222-3333-4444-555555f4cde${i}`,count:1,
  project:['SlizmPet','Studio','Winter Garden','very-long-project-'.repeat(4)][i],
  phase:['waiting','reply','coding','celebrate'][i],started:now-[73,22,4344,80][i],updatedAt:now,
  ended:i===3,fromLog:i===3
}));
try{
  for(const [type,width,height] of [['tasks',410,390],['tasks',340,250],['bubble',248,164]]){
    const page=await browser.newPage({viewport:{width,height},reducedMotion:'reduce'});
    const errors=[];
    page.on('pageerror',err=>errors.push(err.message));
    await page.route('https://pet.test/*',route=>route.fulfill({path:fileURLToPath(new URL(`../build/tauri/${new URL(route.request().url()).pathname.slice(1)}`,import.meta.url))}));
    await page.addInitScript(items=>{
      window.data={items,icons:{},skin:'fortune'};window.clicks=[];
      window.__TAURI__={core:{invoke:async(cmd,args)=>{
        if(cmd==='activities')return structuredClone(window.data);
        if(cmd==='select'){clicks.push(args);return '请在原终端继续'}
      }}};
    },items);
    await page.goto(`https://pet.test/${type}.html`);
    await page.locator('button').last().waitFor();
    assert.equal(await page.locator('button').count(),4);
    assert.equal(await page.evaluate(()=>Array.from(document.querySelectorAll('button,.meta,.heading')).every(el=>el.scrollWidth<=el.clientWidth)),true);
    for(const colorScheme of ['light','dark']){
      await page.emulateMedia({colorScheme});
      for(const cls of ['.waiting','.reply']){
        const bg=await page.locator(cls).first().evaluate(el=>getComputedStyle(el).backgroundColor);
        assert.notEqual(bg,'rgba(0, 0, 0, 0)',`${type} ${cls} missing ${colorScheme} highlight`);
      }
      await page.screenshot({path:`build/checks/${type}-${width}-${colorScheme}.png`,omitBackground:true});
    }
    await page.getByText('agy CLI',{exact:true}).click();
    assert.deepEqual(await page.evaluate(()=>clicks),[{agent:'agy CLI',id:items[1].id}]);
    assert(await page.evaluate(async()=>{
      const list=document.querySelector('main'),old=Array.from(list.children);
      old[1].focus();
      for(let i=0;i<100;i++){
        data.items[0].updatedAt+=.03;
        await refresh();
      }
      if(old.some((node,i)=>node!==list.children[i]))return false;
      data.items.reverse();await refresh();
      if(list.children[2]!==old[1]||document.activeElement!==old[1])return false;
      data.items.reverse();await refresh();
      return document.activeElement===old[1];
    }));
    if(type==='tasks'){
      assert.equal(await page.locator('#attention').textContent(),'2 个待处理');
      assert.equal(await page.locator('.time').last().textContent(),'01:20');
      assert.equal(await page.locator('footer').textContent(),'请在原终端继续');
      await page.evaluate(phases=>{
        data.items=phases.map((phase,i)=>({agent:['Codex','agy CLI','Antigravity','Codex CLI'][i%4],id:`p-${i}`,count:1,project:`Proj ${phase}`,phase,started:Date.now()/1000-i*10,updatedAt:Date.now()/1000,ended:false,fromLog:false}));
        return refresh();
      },allPhases);
      assert.equal(await page.locator('button').count(),16);
      assert.equal(await page.evaluate(()=>Array.from(document.querySelectorAll('button')).every(b=>b.querySelector('.status svg')&&b.querySelector('.status').textContent.trim().length>0&&b.scrollWidth<=b.clientWidth)),true);
      await page.evaluate(()=>{data.items=[];data.skin='studio';return refresh()});
      assert(await page.locator('#empty').isVisible());
      assert(await page.locator('#attention').isHidden());
      assert.match(await page.locator('#empty img').getAttribute('src'),/studio-idle\.png$/);
    }else{
      await page.evaluate(()=>{data.items[2].count=24;return refresh()});
      assert(await page.getByText('Antigravity ×24').isVisible());
      assert.equal(await page.evaluate(()=>Array.from(document.querySelectorAll('button')).every(el=>el.scrollWidth<=el.clientWidth)),true);
      assert(await page.evaluate(()=>document.querySelector('main').scrollHeight===136));
      for(const phase of allPhases){
        await page.evaluate(p=>{data.items=[];data.preview=p;return refresh()},phase);
        assert(await page.locator(`button.${phase}`).isDisabled());
        assert.equal(await page.evaluate(()=>document.querySelector('button').scrollWidth<=document.querySelector('button').clientWidth),true);
      }
    }
    assert.deepEqual(errors,[]);await page.close();
    console.log(`PASS ${type} ${width}: layout, themes, selection and refresh`);
  }
}finally{await browser.close()}
