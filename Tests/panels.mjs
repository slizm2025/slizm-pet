import assert from 'node:assert/strict';
import {chromium} from 'playwright';
import {mkdir} from 'node:fs/promises';
import {fileURLToPath} from 'node:url';

const browser=await chromium.launch({channel:'chrome'});
await mkdir('build/checks',{recursive:true});
const now=Date.now()/1000;
const items=['Codex','agy CLI','Antigravity','Codex CLI'].map((agent,i)=>({
  agent,id:`11111111-2222-3333-4444-555555f4cde${i}`,count:1,
  project:['SlizmPet','Studio','Winter Garden','very-long-project-'.repeat(4)][i],
  phase:['waiting','reply','coding','celebrate'][i],started:now-[73,22,4344,80][i],updatedAt:now,
  ended:i===3,fromLog:i===3
}));
try{
  for(const [type,width,height] of [['tasks',410,390],['tasks',340,250],['bubble',244,154]]){
    const page=await browser.newPage({viewport:{width,height},reducedMotion:'reduce'});
    const errors=[];
    page.on('pageerror',err=>errors.push(err.message));
    await page.route('https://pet.test/*',route=>route.fulfill({path:fileURLToPath(new URL(`../build/tauri/${new URL(route.request().url()).pathname.slice(1)}`,import.meta.url))}));
    await page.addInitScript(items=>{
      window.data={items,icons:{}};window.clicks=[];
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
      await page.screenshot({path:`build/checks/${type}-${width}-${colorScheme}.png`,omitBackground:true});
    }
    await page.getByText('agy CLI',{exact:true}).click();
    assert.deepEqual(await page.evaluate(()=>clicks),[{agent:'agy CLI',id:items[1].id}]);
    if(type==='tasks'){
      assert.equal(await page.locator('.time').last().textContent(),'01:20');
      assert.equal(await page.locator('footer').textContent(),'请在原终端继续');
      await page.evaluate(()=>{data.items=[];return refresh()});
      assert(await page.locator('#empty').isVisible());
    }else{
      await page.evaluate(()=>{data.items[2].count=24;return refresh()});
      assert(await page.getByText('Antigravity ×24').isVisible());
      assert(await page.evaluate(()=>document.querySelector('main').scrollHeight===144));
      await page.evaluate(()=>{data.items=[];data.preview='drawing';return refresh()});
      assert(await page.locator('button').isDisabled());
    }
    assert.deepEqual(errors,[]);await page.close();
    console.log(`PASS ${type} ${width}: layout, themes, selection and refresh`);
  }
}finally{await browser.close()}
