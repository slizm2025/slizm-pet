const {sin,cos,max,min,exp,acos,atan2,hypot}=Math;
export const clamp=(x,a=0,b=1)=>max(a,min(b,x));
export function smooth(x) { x=clamp(x);return x*x*(3-2*x) }
export function pulse(t,a,b,c,d){return smooth((t-a)/(b-a))*smooth((d-t)/(d-c))}

// A critically damped blend keeps both position and velocity continuous across rapid hooks.
// Outgoing clips keep their own clock until their contribution has faded away.
export function mixer(modes){
  const weights={},speed={},age={};
  for(const key of modes){weights[key]=+(key==='idle');speed[key]=age[key]=0}
  return {weights,age,step(state,dt){
    const rate=18,decay=exp(-rate*dt);
    for(const key of modes){
      const goal=+(key===state),x=weights[key]-goal,v=speed[key],k=v+rate*x;
      weights[key]=goal+(x+k*dt)*decay;
      speed[key]=(v-rate*k*dt)*decay;
      age[key]=goal||weights[key]>.001?age[key]+dt:0;
    }
  }};
}

// Feet follow an ankle path, not independent joint oscillations. Keep the support
// ankle on the floor as the hips descend, including halfway through standing up.
export function legs(a,b,seated,pace,beat,s,depth,fortune){
  const swing=max(0,s*sin(beat)),lift=pace*swing*swing;
  const forward=(fortune?.468:.48)*seated+.207*lift*(.7-.65*s*cos(beat));
  const down=a+b-depth-.145*lift;
  const d=clamp(hypot(down,forward),Math.abs(a-b)+.0001,a+b);
  const knee=acos(clamp((d*d-a*a-b*b)/(2*a*b),-1,1));
  const thigh=-atan2(forward,down)-atan2(b*sin(knee),a+b*cos(knee));
  return {thigh,knee,tilt:(fortune?-.16:-.7)*seated+.32*lift*s*cos(beat)};
}

export function celebration(t){
  const dip=.072*pulse(t,0,.17,.19,.33)+.054*pulse(t,.66,.76,.785,1.06);
  const flight=clamp((t-.33)/.33);
  return {dip,jump:.194*4*flight*(1-flight),cheer:pulse(t,.15,.425,.67,1.24)};
}

export function writing(t){
  // Stop on each row, lift the tip, then carry it back to the top of the list.
  const cycle=t%3.04;
  const row=smooth((cycle-.77)/.29)+smooth((cycle-1.51)/.29)-2*smooth((cycle-2.42)/.51);
  const draw=pulse(cycle,.22,.36,2.22,2.44);
  const tick=(cycle-.32)%.74;
  const flick=pulse(tick,0,.16,.23,.39)*draw;
  return {row,flick,lift:1-draw,marks:[0,1,2].map(i=>pulse(cycle,.5+.74*i,.65+.74*i,2.5,2.93))};
}

export function dispatching(t){
  const cycle=t%2.82;
  return {reach:pulse(cycle,.36,.98,1.23,1.97),flight:smooth((cycle-.84)/1.28),
          shown:pulse(cycle,0,.29,1.77,2.12)};
}

// Uneven bursts and a short pause to read the screen between phrases.
export function typing(t,s){
  const cycle=t%3.26,rest=pulse(cycle,2.31,2.58,2.93,3.23);
  const phase=t*15.8+.53*sin(4.4*t)+s*1.38;
  const press=(.5+.5*sin(phase))**2*(1-rest);
  return {press,rest,drift:sin(3.9*t+.75*s)*(1-rest)};
}
