import assert from 'node:assert/strict';
import {mixer,legs,celebration,writing,typing} from '../Scene/motion.js';

function close(a,b){assert(Math.abs(a-b)<1e-8,`${a} != ${b}`)}
function rapidChanges(fps){
  const m=mixer(['idle','coding','checking','running']);
  for(const state of ['coding','running','checking','coding','idle']){
    for(let i=0;i<fps/10;i++){
      m.step(state,1/fps);
      const weights=Object.values(m.weights);
      close(weights.reduce((a,b)=>a+b),1);
      assert(weights.every(w=>w>=0&&w<=1));
    }
  }
  return Object.values(m.weights);
}
const slow=rapidChanges(20);
rapidChanges(60).forEach((w,i)=>close(w,slow[i]));

for(const fortune of [true,false])for(let i=0;i<120;i++){
  const beat=i*Math.PI/60,depth=.033+.022*Math.cos(2*beat);
  const s=Math.sin(beat)>0?-1:1;
  const a=.31,b=fortune?.25:.21;
  const {thigh,knee}=legs(a,b,0,1,beat,s,depth,fortune);
  close(a*Math.cos(thigh)+b*Math.cos(thigh+knee),a+b-depth);
}
assert(celebration(.16).dip>0&&celebration(.5).jump>0&&celebration(.76).dip>0);
for(let i=7;i<=80;i++)close(celebration(i/10).jump,0);
for(const s of [-1,1])close(typing(2.75,s).press,0);
for(const [i,t] of [.7,1.44,2.18].entries()){
  close(writing(t).row,i);
  close(writing(t).marks.reduce((a,b)=>a+b),i+1);
}
assert.deepEqual(writing(3.039),writing(0));
console.log('PASS transitions, planted feet, landing, typing and checklist');
