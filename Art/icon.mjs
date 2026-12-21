// Refresh the shared application artwork on macOS after building the current scene.
import { chromium } from 'playwright';
import { mkdir, writeFile } from 'node:fs/promises';
import { execFileSync } from 'node:child_process';

const browser = await chromium.launch({channel:'chrome', args:['--enable-unsafe-swiftshader']});
try {
  const page = await browser.newPage({viewport:{width:1240,height:1240}, deviceScaleFactor:2});
  await page.addInitScript(() => { window.hostBridge = {postMessage() {}}; });
  await page.goto(new URL('../build/Fortune.html', import.meta.url).href);
  await page.waitForFunction(() => window.pet?.status().bones === 23);
  const before = await page.evaluate(() => {
    pet.update({state:'idle',snow:false,quiet:true});
    return pet.status().time;
  });
  await page.waitForFunction(t => pet.status().time > t, before);
  const shot = await page.screenshot({omitBackground:true});
  const png = await page.evaluate(async data => {
    const img = new Image();
    img.src = 'data:image/png;base64,' + data;
    await img.decode();
    const canvas = document.createElement('canvas');
    canvas.width = canvas.height = 1024;
    const ctx = canvas.getContext('2d');
    ctx.scale(2,2);
    ctx.beginPath();
    ctx.roundRect(26,26,460,460,108);
    ctx.shadowColor = '#4d171640';
    ctx.shadowBlur = 20;
    ctx.shadowOffsetY = 9;
    const bg = ctx.createLinearGradient(0,26,0,486);
    bg.addColorStop(0,'#fff1ce');
    bg.addColorStop(1,'#ffa275');
    ctx.fillStyle = bg;
    ctx.fill();
    ctx.shadowColor = 'transparent';
    ctx.clip();
    ctx.lineWidth = 7;
    ctx.strokeStyle = '#fff7dd99';
    ctx.stroke();
    ctx.imageSmoothingQuality = 'high';
    ctx.drawImage(img, 120*4, 90*4, 390*4, 390*4, 26,26,460,460);
    return canvas.toDataURL().split(',')[1];
  }, shot.toString('base64'));
  await writeFile('Art/FortuneIcon.png', Buffer.from(png,'base64'));
} finally { await browser.close(); }

const dir = 'build/SlizmPet.iconset';
await mkdir(dir,{recursive:true});
for (const size of [16,32,128,256,512]) for (const scale of [1,2]) {
  const out = `${dir}/icon_${size}x${size}${scale===2?'@2x':''}.png`;
  execFileSync('sips',['-Z',String(size*scale),'Art/FortuneIcon.png','--out',out]);
}
execFileSync('iconutil',['-c','icns',dir,'-o','Sources/Resources/SlizmPet.icns']);
