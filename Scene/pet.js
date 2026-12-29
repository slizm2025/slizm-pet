import * as T from 'three';
import {GLTFLoader} from 'three/addons/loaders/GLTFLoader.js';
import {props} from './props.js';
import {clamp,smooth,pulse,mixer,legs,celebration,writing,dispatching,typing} from './motion.js';

const modes=['idle','greeting','thinking','reading','searching','coding','drawing','running','dispatch','checking','waiting','reply','paused','oops','celebrate','sleep'];
const {sin,cos,PI,abs,max,min}=Math;
const vec=(...args)=>new T.Vector3(...args);
const sides=[['L',-1],['R',1]];

// Warp the painted irises in atlas pixels, pinning the eyelids and outer corners.
function trackIrises(material,fortune,gaze){
  material.onBeforeCompile=shader=>{
    shader.uniforms.irisGaze={value:gaze};
    const map=T.ShaderChunk.map_fragment.replace('vMapUv','eyeUv');
    shader.fragmentShader='uniform vec2 irisGaze;\n'+shader.fragmentShader.replace('#include <map_fragment>',`
      const float atlas=${fortune?'1536.0':'512.0'};
      vec2 px=vMapUv*atlas;
      vec2 center=${fortune?'px.x<1109.0?vec2(997.,72.):vec2(1221.,72.)':'px.x<224.0?vec2(195.,210.):vec2(255.,213.)'};
      vec2 d=(px-center)/${fortune?'vec2(53.,41.)':'vec2(12.,11.)'};
      float weight=1.0-smoothstep(.40,1.0,length(d));
      vec2 eyeUv=vMapUv-weight*irisGaze*${fortune?'vec2(9.,-6.)':'vec2(2.2,-1.6)'}/atlas;
      ${map}`);
  };
  material.customProgramCacheKey=()=>fortune?'iris-fortune':'iris-story';
}

async function loadToy(fortune,signal){
  const node=document.getElementById('model');
  if(!node){
    const response=await fetch(fortune?'fortune.glb':'studio.glb',{signal});
    if(!response.ok)throw Error(`Model load failed: ${response.status}`);
    return (await new GLTFLoader().parseAsync(await response.arrayBuffer(), '')).scene;
  }
  const bytes=Uint8Array.fromBase64?Uint8Array.fromBase64(node.textContent):Uint8Array.from(atob(node.textContent),c=>c.charCodeAt(0));
  node.remove();node.textContent='';
  const stream=new Blob([bytes]).stream().pipeThrough(new DecompressionStream('gzip'));
  const buffer=await new Response(stream).arrayBuffer();
  return (await new GLTFLoader().parseAsync(buffer,'')).scene;
}

// Solve in spine space, keeping the elbow out to the side of the belly.
const dir=vec(),pole=vec(),elbow=vec(),axis=vec(),unit=vec(),inverse=new T.Quaternion();
function reach(upper,lower,hand,target,side){
  dir.subVectors(target,upper.position);
  const a=lower.position.length(), b=hand.position.length();
  const dist=clamp(dir.length(),abs(a-b)+.001,a+b-.001);
  dir.normalize();
  const along=(dist*dist+a*a-b*b)/(2*dist);
  pole.set(side,-.68,-.36);
  pole.addScaledVector(dir,-pole.dot(dir)).normalize();
  elbow.copy(dir).multiplyScalar(along).addScaledVector(pole,Math.sqrt(max(0,a*a-along*along)));
  upper.quaternion.setFromUnitVectors(axis.copy(lower.position).normalize(),unit.copy(elbow).normalize());
  const wrist=dir.multiplyScalar(dist).sub(elbow).applyQuaternion(inverse.copy(upper.quaternion).invert());
  lower.quaternion.setFromUnitVectors(axis.copy(hand.position).normalize(),wrist.normalize());
  hand.quaternion.copy(upper.quaternion).multiply(lower.quaternion).invert();
}

function release(root){
  const resources=new Set();
  root.traverse(obj=>{
    if(obj.isInstancedMesh)resources.add(obj);
    if(obj.geometry)resources.add(obj.geometry);
    if(obj.skeleton)resources.add(obj.skeleton);
    for(const material of [].concat(obj.material??[])){
      if(resources.has(material))continue;
      resources.add(material);
      for(const value of Object.values(material))if(value?.isTexture)resources.add(value);
    }
  });
  for(const resource of resources){
    resource.dispose();
    if(resource.isTexture)resource.image?.close?.();
  }
  root.clear();
}

export function mount(canvas,FORTUNE,hostBridge=window.hostBridge??window.webkit?.messageHandlers?.slizmpet){
  const config={state:'idle',dual:false,quiet:false,snow:true,visible:true,drag:false,x:0,y:0};
  let gesture=-10,time=0,elapsed=0,yaw=0,automatic=!hostBridge;
  const motion=mixer(modes),{weights,age}=motion;
  const controller=new AbortController();
  const {signal}=controller;
  let renderer,next=0,lost=false;
  const scene=new T.Scene();
  function dispose(){
    if(signal.aborted)return;
    controller.abort();
    cancelAnimationFrame(next);
    canvas.onpointerdown=canvas.onpointermove=canvas.onpointerleave=null;
    canvas.onpointerup=canvas.onpointercancel=canvas.ondblclick=null;
    release(scene);
    renderer?.dispose();
    renderer?.forceContextLoss();
    if(window.pet?.dispose===dispose)delete window.pet;
  }
  start().catch(err=>{
    if(signal.aborted)return;
    dispose();console.error(err);hostBridge?.postMessage('error: '+err.message);
  });
  return dispose;

async function start(){
  renderer=new T.WebGLRenderer({canvas,alpha:true,antialias:true,powerPreference:'low-power'});
  const camera=new T.OrthographicCamera(-2,2,2,-2,.1,40);
  camera.position.set(0,3.32,12);camera.lookAt(0,1.78,0);
  function resize(){
    const w=innerWidth||188,h=innerHeight||188, scale=2.32/min(w,h);
    Object.assign(camera,{left:-w*scale,right:w*scale,top:h*scale,bottom:-h*scale});
    camera.updateProjectionMatrix();renderer.setPixelRatio(min(devicePixelRatio,2));renderer.setSize(w,h,false);
    // Resizing clears the drawing buffer even when reduced motion is parked.
    if(window.pet?.dispose===dispose && config.visible && !next)next=requestAnimationFrame(tick);
  }
  resize();addEventListener('resize',resize,{signal});
  scene.add(new T.HemisphereLight(0xfff7ef,0xdac8e8,1.33));
  for(const [x,y,z,c,power] of [[-4,7,4,0xfff2dc,2.12],[4,2,2,0xd1eaff,.83],[1,4,-4,0xfff4da,2.6]]){
    const lamp=new T.DirectionalLight(c,power);lamp.position.set(x,y,z);scene.add(lamp);
  }
  const stage=new T.Group();scene.add(stage);
  const toy=await loadToy(FORTUNE,signal);
  if(signal.aborted){release(toy);return}
  stage.add(toy);
  const iris=new T.Vector2();
  let painted=0;
  const joints={};toy.traverse(m=>{
    if(m.isBone) joints[m.name]=m;
    if(m.isSkinnedMesh){
      m.frustumCulled=false;
      m.material.side=T.FrontSide;
      const oldMaterial=m.material;
      if(oldMaterial.map){
        painted++;
        if(FORTUNE)oldMaterial.map.wrapS=oldMaterial.map.wrapT=T.ClampToEdgeWrapping;
        oldMaterial.map.anisotropy=4;
        const eyes=FORTUNE||['eyeL','eyeR'].includes(oldMaterial.name);
        m.material=new T.MeshBasicMaterial({map:oldMaterial.map,alphaTest:.46,side:T.DoubleSide});
        if(eyes)trackIrises(m.material,FORTUNE,iris);
        oldMaterial.dispose();
      }else if(FORTUNE && ['Ruby','Jade','Gold','Pearl'].includes(oldMaterial.name)){
        const metal=oldMaterial.name==='Gold';
        m.material=new T.MeshPhysicalMaterial({color:oldMaterial.color,metalness:metal?.34:.06,
          clearcoat:.52,clearcoatRoughness:.24,roughness:metal?.38:.29});
        oldMaterial.dispose();
      }else if(['velvet','wool','wine','pants','Silk','Coral'].includes(oldMaterial.name)){
        const wool=oldMaterial.name==='wool';
        m.material=new T.MeshPhysicalMaterial({color:oldMaterial.color,roughness:.95,sheen:.42,
          sheenColor:wool?0xfff3df:0xda8d91,sheenRoughness:.83});
        oldMaterial.dispose();
        // High-frequency thread variation stays anchored to the moving garment.
        m.material.onBeforeCompile=shader=>{
          shader.vertexShader='varying vec3 cloth;\n'+shader.vertexShader.replace('#include <begin_vertex>','#include <begin_vertex>\ncloth=position;');
          shader.fragmentShader='varying vec3 cloth;\n'+shader.fragmentShader.replace('#include <color_fragment>',`#include <color_fragment>
            vec3 grain=fract(floor(cloth*118.0)*vec3(.1031,.103,.0973));
            grain+=dot(grain,grain.yxz+33.33);
            float fiber=fract((grain.x+grain.y)*grain.z);
            diffuseColor.rgb*=${FORTUNE?'.97+.06':'.94+.12'}*fiber;
            ${FORTUNE&&wool?`// Contact shading below the chin, in the collar's bind pose.
              float underChin=smoothstep(1.60,1.855,cloth.y)*(1.0-smoothstep(.17,.33,abs(cloth.x)));
              diffuseColor.rgb*=mix(vec3(1.),vec3(.57,.39,.31),underChin);`:''}`);
        };
        if(FORTUNE)m.material.customProgramCacheKey=()=>wool?'collar':'silk';
      }
    }
  });
  if(Object.keys(joints).length!==(FORTUNE?23:20))throw Error('Missing armature');
  if(painted!==(FORTUNE?1:5))throw Error('Missing painted layers');
  const {Hips,Spine,Head,Cap,Tassel,Scarf}=joints;
  const headRest=Head.position.clone(),throat=vec(0,.06,.245),anchor=vec();
  const grip=vec(),offset=vec(),hand=vec(),neutral=vec();
  const p=props(stage,Head,FORTUNE);
  // Held objects share the same coordinate frame as the wrist targets.
  Spine.add(p.book,p.lens,p.sign,p.palette,p.notes,p.brush,p.mail);
  const show=(obj,v)=>{obj.visible=v>.015;obj.scale.setScalar(max(.001,smooth(v)))};
  let last=0,nod=0,dragging=null,gazeX=0,gazeY=0,held=0,dual=0;
  let nextBlink=2.64,blinkIndex=0,look=0,tilt=0,roll=0;
  function update(opts){
    if(signal.aborted)return;
    if(opts.state && !modes.includes(opts.state))return;
    if((opts.state && config.state!==opts.state) || (opts.quiet!==undefined && config.quiet!==opts.quiet))elapsed=0;
    if(opts.wave && time-gesture>1.18)gesture=time;
    const resume=opts.visible && !config.visible;
    Object.assign(config,opts);
    if(!config.visible){
      cancelAnimationFrame(next);next=0;
      return;
    }
    if(lost)return;
    // WebKit can defer callbacks queued before docking. Paint the latest pose
    // on reveal, then let the normal frame loop take over.
    if(resume){
      const now=performance.now();
      animate(clamp((now-last)/1000,0,.2));last=now;
      if(settled())return;
    }
    if(!next)next=requestAnimationFrame(tick);
  }
  function animate(dt){
    elapsed+=dt;time+=dt;
    if(automatic && elapsed>4.2)update({state:modes[(modes.indexOf(config.state)+1)%modes.length]});
    const w=weights, q=config.quiet, energy=q?0:1;
    motion.step(config.state,dt);
    const {idle,thinking,reading,coding,running,waiting,celebrate,oops,sleep,greeting,searching,drawing,dispatch,checking,reply,paused}=w;
    const rest=idle+sleep+paused, work=thinking+reading+coding+running+searching+drawing+dispatch+checking, pace=energy*running;
    const ease=1-Math.exp(-dt*12);
    held+=(+config.drag-held)*ease;
    const drag=held*energy;
    dual+=(+config.dual-dual)*ease;
    const t=time,beat=age.running*7.65,march=sin(beat)*pace;
    const click=pulse(t-gesture,0,.28,.9,1.27)*energy;
    const greetTime=age.greeting%2.4;
    const wave=max(click,greeting*(q?1:pulse(greetTime,0,.31,1.01,1.56)));
    const waveTime=click>0?t-gesture:greetTime;
    const sweep=energy*sin(11.4*waveTime-2.5)*pulse(waveTime,.16,.38,.93,1.35);
    const idea=thinking*pulse(age.thinking%4.8,.26,1.15,1.88,3.24)*energy;
    const sip=FORTUNE?0:idle*energy*smooth((sin(t*1.19-1.84)-.56)*2.6);
    const breathe=energy*(.79*sin(t*2.03)+.21*sin(t*3.15+.48));
    const finish=celebration(age.celebrate),cheer=finish.cheer*celebrate*energy;
    const jump=finish.jump*celebrate*energy;
    const seated=rest*(1-drag);
    const scan=energy*sin(t*2.3),stroke=energy*sin(age.drawing*4.4);
    const letter=dispatching(age.dispatch),send=energy*letter.reach;
    const pen=writing(age.checking),row=q?1:pen.row;
    const readScreen=typing(age.coding,1).rest*energy;
    const bow=energy*(.055*checking*pen.flick+.115*greeting*pulse(greetTime,.05,.32,.37,.75));
    const lean=energy*(.068*thinking*sin(t*1.8)+.073*reading*sin(t*2.1)+.058*dual*work*sin(t*3));
    const facing=.015-(FORTUNE?.59:.78)*coding-.39*running+.153*dispatch-.15*drawing;
    stage.rotation.y=yaw+facing;
    p.ground.rotation.y=-facing;
    const depth=(FORTUNE?.348:.384)*seated+pace*(.033+.022*cos(2*beat))+celebrate*energy*finish.dip;
    Hips.position.set(0,(FORTUNE?.738:.768)-depth+jump+.13*drag,0);
    gazeX+=(config.x-gazeX)*ease;
    gazeY+=(config.y-gazeY)*ease;
    const attention=idle*energy*(1-drag)*(1-click)*(1-sip);
    const glance=attention*gazeX;
    Spine.rotation.set((.042-.049*readScreen)*coding+.075*reading+.09*sleep+.055*checking+.085*running+bow,
      lean-.093*march,.049*march+.012*breathe-.11*drag+.064*dispatch*send+.043*wave-.018*glance);
    Spine.scale.y=1+breathe*.013;
    const awake=max(0,1-sleep-paused);
    const turn=gazeX*energy*awake;
    const follow=dt===0?1:1-Math.exp(-dt*13);
    const targetY=(FORTUNE?0:.066)+turn*.17+lean*.72+.065*energy*idle*sin(t*.87)+(.29+.08*readScreen)*coding+.12*searching*scan+.22*dispatch*send-.14*drawing+.13*reply*scan;
    const targetX=-.096+.2*sleep+.177*reading+(.135-.11*readScreen)*coding+.12*oops-.15*sip-.16*idea-.115*gazeY*energy*awake+.019*breathe+bow+.17*(drawing+paused)+(.08+.065*row)*checking-.17*dispatch*send-.112*cheer;
    const targetZ=.16*sleep-.07*idle+.14*idea-.21*oops+.064*wave+.105*searching-.14*reply+.06*drawing*stroke-.112*paused;
    look+=(targetY-look)*follow;tilt+=(targetX-tilt)*follow;roll+=(targetZ-roll)*follow;
    Head.rotation.set(clamp(tilt+.026*march,-.306,.32),look,roll+.029*march,'YXZ');
    if(FORTUNE){
      // Rotate around the throat, rather than lifting the chin away from the collar.
      anchor.copy(throat).applyQuaternion(Head.quaternion).sub(throat);
      Head.position.copy(headRest);
      Head.position.x-=anchor.x*.64;
      Head.position.y-=.024+max(0,anchor.y)*.82;
    }
    if(t>nextBlink+.21)nextBlink+=[3.83,2.44,4.61,3.12][blinkIndex++%4];
    const blink=pulse(t-nextBlink,0,.068,.098,.208)*energy;
    const closed=max(blink,sleep,sip*.9,smooth((jump-.12)/.047),paused*.95);
    iris.set(glance,gazeY*attention).multiplyScalar(1-closed);
    p.lids.visible=closed>.78;
    for(const side of ['L','R']){
      const eye=joints['Eye'+side];
      eye.scale.y=max(.001,1-closed);eye.position.z=p.lids.visible?.3:FORTUNE?.58:.635;
    }
    nod+=(Head.rotation.z-nod)*(1-Math.exp(-dt*6));
    const scroll=(idle+celebrate)*(1-click)*(1-drag);
    if(FORTUNE){
      joints.Skirt.scale.y=1-.414*seated-.09*pace-.055*march*march;
      joints.Skirt.rotation.z=.043*march;
      joints.Scroll.rotation.z=-.62+.53*celebrate+.029*breathe+.075*cheer;
      joints.Scroll.position.set(.125+.58*celebrate,.347+.314*celebrate+.013*breathe+.085*cheer,.615);
      show(joints.Scroll,scroll);
      for(const [side,s] of sides){
        joints['Braid'+side].rotation.z=(nod-Head.rotation.z)*.78+.086*pace*sin(beat-.55)+.022*breathe+s*(.035+.124*march*march+.52*jump+.09*work);
        joints['Pearl'+side].rotation.z=(nod-Head.rotation.z)*1.64+.15*pace*sin(beat-.92)+.038*breathe-.55*Head.rotation.z;
      }
    }else{
      Cap.rotation.z=(nod-Head.rotation.z)*.38+.02*march;
      Tassel.rotation.z=(nod-Head.rotation.z)*1.45+.17*march+.053*breathe+.35*jump;
      Scarf.rotation.z=.016*march+.004*breathe;
    }
    show(p.glasses,FORTUNE?0:work+waiting);
    p.glasses.rotation.z=-.038;
    show(p.cup,FORTUNE?0:idle);p.cup.position.set(-.048*sip,1.177-.393*seated+.442*sip,.723+.209*sip);p.cup.rotation.x=-.4*sip;
    show(p.seat,FORTUNE?0:seated);
    p.steam.forEach((dot,i)=>{
      const f=(t+i/3)%1;
      dot.position.set(.056*sin(7*f),.2+.246*f,0);dot.scale.setScalar(.032*sin(PI*f)*(1-sip)*energy);
    });
    show(p.book,reading);p.book.position.set(0,.395+.023*breathe,.823);p.book.rotation.set(.19,.046*scan,.024*scan);
    show(p.laptop,coding);p.laptop.position.set(0,1.005*p.laptop.scale.y,.873);
    show(p.bulb,thinking);p.bulb.position.set(-1.379,2.95+.18*idea,.117);
    const drop=age.oops%1.64;
    show(p.sweat,oops*(q?1:pulse(drop,0,.26,.83,1.12)));p.sweat.position.set(-1.005,2.65-.23*energy*smooth(drop),.29);
    show(p.sign,waiting);p.sign.position.set(1.049,1.026+.034*breathe,.294);
    p.wind.forEach((line,i)=>{
      const f=q?[.3,.62,.42,.72,.5][i]:(t*1.7+i*.38)%1;
      show(line,running*sin(f*PI));line.position.set(.63+.92*f,.42+i*.267,.3);
      line.rotation.z=.084;
    });
    show(p.response,reply);p.response.position.set(FORTUNE?1.44:1.54,(FORTUNE?2.94:3.16)+.06*breathe,.72);
    p.dots.forEach((dot,i)=>dot.position.y=.045*energy*sin(t*5-i*1.7));
    show(p.lens,searching);p.lens.position.set(.31+.158*scan,1.295+.045*breathe,.779);p.lens.rotation.z=.134*scan;
    const flight=letter.flight*energy;
    show(p.mail,dispatch*(q?1:letter.shown));
    p.mail.position.set(.581+.211*send+.972*flight,.654+.254*send+1.45*flight+.196*sin(PI*flight),.68-.19*send);
    p.mail.rotation.z=.1+.12*send+.28*flight;
    show(p.notes,checking);p.notes.position.set(-.106,.385,.638);p.notes.rotation.z=.081;
    p.checks.forEach((mark,i)=>show(mark,q?1:pen.marks[i]));
    // Work backwards from the tip, so each mark is made on the paper before the wrist lifts.
    const flick=energy*pen.flick,liftPen=energy*pen.lift;
    const angle=-.92+.105*flick,brushMix=checking/max(.00001,drawing+checking);
    grip.set(-.17+.074*flick,.199*(1-row)+.045*flick,.083).applyQuaternion(p.notes.quaternion).add(p.notes.position);
    grip.add(offset.set(-.535*sin(angle)+.055*liftPen,.535*cos(angle)+.06*liftPen,.041*liftPen));
    show(p.brush,drawing+checking);p.brush.rotation.z=T.MathUtils.lerp(-.87-.18*stroke,angle,brushMix);
    p.brush.position.set(.316+.11*stroke,.661+.085*energy*cos(age.drawing*8.8),.733);
    p.brush.position.lerp(grip,brushMix);
    show(p.palette,drawing);p.palette.position.set(-.349,.374+.026*breathe,.7);
    p.shade.scale.x=.84+.22*rest-jump;
    p.snow.visible=config.snow&&!q;
    if(p.snow.visible)p.drift(t);
    p.sparks.forEach((star,i)=>{
      const a=(i-3)*.5;show(star,celebrate*(q?1:smooth((age.celebrate-.21-.035*abs(i-3))/.33)));
      star.position.set(((FORTUNE?1.68:1.78)+.084*cheer)*sin(a),2.02+1.76*cos(a)+.062*energy*sin(i+t*3),-.32);
      star.rotation.z=.33*sin(i+t*4*energy);
    });
    for(const [side,s] of sides){
      const foot=joints['Foot'+side],kneeJoint=joints['Knee'+side];
      const {thigh,knee,tilt:toe}=legs(-kneeJoint.position.y,-foot.position.y,seated,pace,beat,s,depth,FORTUNE);
      joints['Leg'+side].rotation.set(thigh+.15*drag,0,s*.16*seated);
      kneeJoint.rotation.x=knee;
      foot.rotation.x=-thigh-knee+toe-.16*drag;

      // Sum target positions in one coordinate space before solving the elbow. Repeated
      // lerps would pull the hands back toward the rest pose midway between clips.
      neutral.set(.686*s,.115,.164);hand.copy(neutral);
      const go=(v,x,y,z)=>{
        hand.x+=v*(s*x-neutral.x);hand.y+=v*(y-neutral.y);hand.z+=v*(z-neutral.z);
      };
      if(FORTUNE){
        const hold=offset.set(.151*s,.427*s,.008).applyQuaternion(joints.Scroll.quaternion).add(joints.Scroll.position);
        go(idle,s*hold.x,hold.y,hold.z);
      }else go(idle,.303,.41+.334*sip,.616+.09*sip);
      go(sleep,.452,.113+.015*breathe,.422);
      go(thinking,s<0?.215:.678,s<0?.904+.034*idea:.186+.08*idea,s<0?.551:.248);
      go(reading,.531,p.book.position.y+.023*s*scan,.566-.025*s*scan);
      const key=typing(age.coding,s);
      go(coding,.404+.064*energy*key.drift,.475-.106*energy*key.press+.022*readScreen,.645+.039*energy*key.drift);
      go(running,.691-.064*s*march,.421-.213*s*march,.398-.186*s*march);
      if(FORTUNE && s>0)go(celebrate,.504,.615+.085*cheer,.562);
      else go(celebrate,.906,.786+.348*cheer+.047*breathe,.242);
      go(oops,.742,.851,.456);
      go(paused,FORTUNE?.12:.185,FORTUNE?.366:.34,.527);
      go(reply,.182,.605+.034*breathe,.51);
      if(s===1){
        go(checking+drawing,p.brush.position.x+.02,p.brush.position.y+.02,p.brush.position.z-.047);
        go(searching,.532+.21*scan,.859+.045*breathe,.69);
        go(dispatch,.535+.301*send,.537+.363*send,.582-.186*send);
        go(waiting,1.003,.617+.034*breathe,.283);
        hand.lerp(offset.set(.962+.132*sweep,1.071+.052*sweep*sweep,.316),wave);
      }else{
        go(checking,.433,.296,.593);
        go(drawing,.478,p.palette.position.y-.084,.608);
      }
      hand.lerp(offset.set(1.026*s,.384,.073),drag);
      reach(joints['Arm'+side],joints['Elbow'+side],joints['Hand'+side],hand,s);
      if(FORTUNE){
        joints['Hand'+side].rotateZ(-.52*idle*(1-click)+.29*s*running+(s>0?wave*(.86-.43*sweep)-.26*(drawing+checking):0));
        joints['Hand'+side].rotateX(-.18*coding*(1+energy*key.press));
        foot.rotation.y=s*(.08+.15*seated);
      }
    }
    renderer.render(scene,camera);
    hostBridge?.rendered?.(canvas,settled());
  }
  // Let the mixer and head follow finish, then stop scheduling frames entirely.
  function settled(){return config.quiet && !automatic && elapsed>=1.2}
  function tick(ms){
    next=0;if(lost||!config.visible)return;
    const calm=!config.drag&&['idle','sleep'].includes(config.state)&&elapsed>1&&time-gesture>1.5;
    const fps=calm?(config.state==='sleep'?10:22):40;
    if(settled() || ms-last>=1000/fps-1){animate(clamp((ms-last)/1000,0,.2));last=ms}
    if(settled())return;
    if(!next)next=requestAnimationFrame(tick);
  }
  if(!hostBridge){
    document.body.classList.add('preview');
    canvas.onpointerdown=e=>{dragging=[e.clientX,yaw];canvas.setPointerCapture(e.pointerId)};
    canvas.onpointermove=e=>{
      if(dragging){yaw=clamp(dragging[1]+(e.clientX-dragging[0])*.006,-.43,.67);if(!next)next=requestAnimationFrame(tick)}
      else if(e.pointerType==='mouse')update({x:clamp((e.clientX-innerWidth/2)*3/innerHeight,-1,1),y:clamp((innerHeight*.47-e.clientY)*3/innerHeight,-1,1)});
    };
    canvas.onpointerleave=()=>update({x:0,y:0});
    canvas.onpointerup=e=>{if(dragging&&abs(e.clientX-dragging[0])<4){automatic=false;update({state:modes[(modes.indexOf(config.state)+1)%modes.length]})}dragging=null};
    canvas.onpointercancel=()=>dragging=null;
    canvas.ondblclick=()=>{automatic=true;yaw=0;update({})};
  }
  window.pet={dispose,update:opts=>{automatic=false;update(opts)},status:()=>({...config,iris:iris.toArray(),weights:{...weights},time,yaw,bones:Object.keys(joints).length})};
  function suspend(){
    if(lost)return;
    lost=true;
    cancelAnimationFrame(next);next=0;
    hostBridge?.postMessage('context-lost');
  }
  function ready(){
    lost=false;
    // Three has rebuilt its context. Redraw even a parked reduced-motion pose.
    if(config.visible){
      animate(0);
      if(!next&&!settled())next=requestAnimationFrame(tick);
    }
    hostBridge?.postMessage('ready');
  }
  canvas.addEventListener('webglcontextlost',suspend,{signal});
  canvas.addEventListener('webglcontextrestored',ready,{signal});
  if(renderer.getContext().isContextLost())suspend();else ready();
}
}
