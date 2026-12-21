import {copyFile, mkdir, readdir, writeFile} from 'node:fs/promises';
import {join} from 'node:path';

// Stage files only. Never write to a client's actual configuration.
const win=process.platform==='win32';
if(!win&&process.platform!=='darwin')throw Error('Package on macOS or Windows');
const dir='build/SlizmPet-Preview';
const hookDir=join(dir,'hooks');
const plugin=join(hookDir,'santa-pet');
const ext=win?'.exe':'';
const writeJSON=(file,data)=>writeFile(file,JSON.stringify(data,null,2)+'\n');
await mkdir(join(plugin,'bin'),{recursive:true});
const bundle=process.env.CARGO_TARGET_DIR||'target';
for(const [type,extension] of win?[['msi','.msi'],['nsis','.exe']]:[['dmg','.dmg']]){
  const path=join(bundle,'release','bundle',type);
  const files=(await readdir(path)).filter(file=>file.endsWith(extension));
  if(files.length!==1)throw Error(`Expected one ${extension} in ${path}`);
  await copyFile(join(path,files[0]),join(dir,files[0]));
}
const binaries=process.env.SLIZMPET_HOOK_DIR||join(bundle,'hooks');
const codex=`santa-codex-hook${ext}`, ag=`santa-hook${ext}`;
await copyFile(join(binaries,codex),join(hookDir,codex));
await copyFile(join(binaries,ag),join(plugin,'bin',ag));
const command={type:'command',command:`"${win?'C:/Users/YOUR_NAME':'$HOME'}/.codex/santa-pet/${codex}"`,timeout:2};
const events=['UserPromptSubmit','PreToolUse','PermissionRequest','PostToolUse','Stop','Interrupt'];
await writeJSON(join(hookDir,'codex-hooks.example.json'),{hooks:Object.fromEntries(events.map(key=>[key,[{hooks:[command]}]]))});
const action={type:'command',command:`./bin/${ag}`,timeout:5};
const tool={matcher:'*',hooks:[action]};
await writeJSON(join(plugin,'plugin.json'),{name:'santa-pet',displayName:'SlizmPet',description:'同步本地任务状态到 SlizmPet。'});
await writeJSON(join(plugin,'hooks.json'),{'santa-pet':{enabled:true,SessionStart:[action],PreInvocation:[action],PreToolUse:[tool],PostToolUse:[tool],PostInvocation:[action],Stop:[action]}});
await copyFile('INSTALL.md',join(dir,'INSTALL.md'));
console.log(`Packaged ${dir}`);
