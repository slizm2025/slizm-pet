import { build } from 'esbuild';
import { readFile, mkdir, writeFile } from 'node:fs/promises';

for(const fortune of [false,true]){
const {outputFiles} = await build({entryPoints: ['Scene/pet.js'], bundle:true, write:false,
  alias:{'pet-model':fortune?'./Art/Fortune.glb':'./Art/Story.glb'},define:{FORTUNE:String(fortune)},
  minify:true, target:'safari17', loader:{'.glb':'binary'}, legalComments:'inline'});
const license = await readFile('node_modules/three/LICENSE','utf8');
const html = `<!doctype html><html lang="zh-CN"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; connect-src blob:;">
<title>slizm-pet 4.7 · ${fortune?'锦福':'绘本圣诞'}</title><style>*{margin:0}html,body,canvas{width:100%;height:100%;overflow:hidden;display:block;touch-action:none}body.preview{background:${fortune?'#375268':'#244450'};cursor:grab}body.preview:active{cursor:grabbing}</style>
<body><canvas aria-label="slizm-pet"></canvas><!--${license}--><script>${outputFiles[0].text.replaceAll('</script','<\\/script')}</script></body></html>`;
await mkdir('build',{recursive:true});
await writeFile(`build/${fortune?'Fortune':'SantaPet'}.html`,html);
}
