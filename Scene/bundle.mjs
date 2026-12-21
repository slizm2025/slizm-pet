import { build } from 'esbuild';
import { readFile, mkdir, writeFile, copyFile } from 'node:fs/promises';
import { gzipSync } from 'node:zlib';
import { PNG } from 'pngjs';
import { chime } from './chime.mjs';

// The 1536px atlas is exported at 2x. Average premultiplied colors to avoid dark fringes.
function halfSize({width,height,data}) {
  if(width%2||height%2)throw Error(`Expected an even image size: ${width}x${height}`);
  const out=new PNG({width:width/2,height:height/2});
  for(let y=0;y<height;y+=2)for(let x=0;x<width;x+=2){
    const i=(y*width+x)*4,j=y*width+x*2;
    const a=i,b=i+4,c=i+width*4,d=c+4;
    const alpha=data[a+3]+data[b+3]+data[c+3]+data[d+3];
    out.data[j+3]=Math.round(alpha/4);
    for(let k=0;k<3;k++)out.data[j+k]=alpha?Math.round((data[a+k]*data[a+3]+data[b+k]*data[b+3]+
      data[c+k]*data[c+3]+data[d+k]*data[d+3])/alpha):0;
  }
  return PNG.sync.write(out);
}

// Resize just the embedded atlas in the runtime copy. Keep the Blender export intact.
function desktopModel(glb) {
  const jsonEnd=20+glb.readUInt32LE(12), bin=glb.subarray(jsonEnd+8);
  const doc=JSON.parse(glb.toString('utf8',20,jsonEnd));
  const image=doc.images.find(i=>i.name==='Fortune'&&i.mimeType==='image/png');
  if(!image||doc.buffers.length!==1)throw Error('Unexpected Fortune atlas');
  const atlas=doc.bufferViews[image.bufferView], offset=atlas.byteOffset??0;
  const png=halfSize(PNG.sync.read(bin.subarray(offset,offset+atlas.byteLength)));
  const pad=n=>(4-n%4)%4;
  const end=offset+atlas.byteLength+pad(atlas.byteLength);
  const delta=offset+png.length+pad(png.length)-end;
  for(const view of doc.bufferViews)if(view.byteOffset>=end)view.byteOffset+=delta;
  atlas.byteLength=png.length;
  doc.buffers[0].byteLength+=delta;
  const json=Buffer.from(JSON.stringify(doc));
  const header=Buffer.from(glb.subarray(0,20)), chunk=Buffer.from(glb.subarray(jsonEnd,jsonEnd+8));
  header.writeUInt32LE(json.length+pad(json.length),12);
  chunk.writeUInt32LE(bin.length+delta,0);
  const result=Buffer.concat([header,json,Buffer.alloc(pad(json.length),32),chunk,bin.subarray(0,offset),png,Buffer.alloc(pad(png.length)),bin.subarray(end)]);
  result.writeUInt32LE(result.length,8);
  return result;
}

const dist='build/tauri';
await mkdir(dist,{recursive:true});
await writeFile('build/Chime.wav', chime());
// Keep the same artwork at every Windows shell scale and in both native trays.
let icon=PNG.sync.read(await readFile('Art/FortuneIcon.png'));
if(icon.width!==1024||icon.height!==1024)throw Error('Expected a 1024px Fortune icon');
const images=[];
while(icon.width>16){
  const bytes=halfSize(icon);
  icon=PNG.sync.read(bytes);
  if(icon.width<=256)images.push({size:icon.width,bytes});
}
const tray=images.find(i=>i.size===64).bytes;
await writeFile('build/Tray.png',tray);
const ico=Buffer.alloc(6+16*images.length);
ico.writeUInt16LE(1,2);
ico.writeUInt16LE(images.length,4);
let offset=ico.length;
for(const [i,{size,bytes}] of images.entries()){
  const pos=6+16*i;
  ico[pos]=ico[pos+1]=size%256;
  ico.writeUInt16LE(1,pos+4);
  ico.writeUInt16LE(32,pos+6);
  ico.writeUInt32LE(bytes.length,pos+8);
  ico.writeUInt32LE(offset,pos+12);
  offset+=bytes.length;
}
await writeFile('build/pet.ico',Buffer.concat([ico,...images.map(i=>i.bytes)]));
const options={bundle:true,minify:true,target:'safari17',legalComments:'inline'};
const license=await readFile('node_modules/three/LICENSE','utf8');
await writeFile(`${dist}/three-LICENSE.txt`,license);
await build({...options,entryPoints:['ui/pet.js','ui/panels.js'],outdir:dist});
for(const file of ['pet.html','pet.css','tasks.html','bubble.html','panels.css'])await copyFile(`ui/${file}`,`${dist}/${file}`);
await copyFile('node_modules/lucide/LICENSE',`${dist}/lucide-LICENSE.txt`);
for(const fortune of [false,true]){
const model=await readFile(fortune?'Art/Fortune.glb':'Art/Story.glb');
const runtime=fortune?desktopModel(model):model;
const skin=fortune?'fortune':'studio';
await writeFile(`${dist}/${skin}.glb`,runtime);
for(const pose of ['idle','sleep']){
  const name=`${skin}-${pose}.png`;
  await copyFile(`Sources/Resources/Edge/${name}`,`${dist}/${name}`);
}
const packed=gzipSync(runtime,{level:9});
const {outputFiles} = await build({...options,entryPoints:['Scene/preview.js'],write:false,
  define:{FORTUNE:String(fortune)}});
const html = `<!doctype html><html lang="zh-CN"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; connect-src blob:;">
<link rel="icon" href="data:image/png;base64,${tray.toString('base64')}">
<title>SlizmPet 4.9 · ${fortune?'锦福':'绘本圣诞'}</title><style>*{margin:0}html,body,canvas{width:100%;height:100%;overflow:hidden;display:block;touch-action:none}body.preview{background:${fortune?'#375268':'#244450'};cursor:grab}body.preview:active{cursor:grabbing}</style>
<body><canvas aria-label="SlizmPet"></canvas><!--${license}--><script type="application/octet-stream" id="model">${packed.toString('base64')}</script><script>${outputFiles[0].text.replaceAll('</script','<\\/script')}</script></body></html>`;
await writeFile(`build/${fortune?'Fortune':'SlizmPet'}.html`,html);
}
