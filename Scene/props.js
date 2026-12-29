import * as T from 'three';
import {RoundedBoxGeometry} from 'three/addons/geometries/RoundedBoxGeometry.js';
import {mergeGeometries} from 'three/addons/utils/BufferGeometryUtils.js';

const gold=0xffcb74, cream=0xfff2da, red=0xaf1f39, spruce=0x3e7186, ink=0x243343;

export function props(root,head,FORTUNE){
  // Keep shared prop materials and sphere geometry scoped per scene so release() disposes them cleanly.
  const paints=new Map();
  const sphere=new T.SphereGeometry(1,24,14);
  function paint(color){
    if(!paints.has(color)) paints.set(color,new T.MeshStandardMaterial({color,roughness:color===gold?.34:.65,metalness:color===gold?.28:0}));
    return paints.get(color);
  }
  function mesh(parent,geo,color,x,y,z){
    const m=new T.Mesh(geo,paint(color));
    m.position.set(x,y,z); parent.add(m); return m;
  }
  function box(p,c,x,y,z,w,h,d,r=.025){
    return mesh(p,new RoundedBoxGeometry(w,h,d,2,r),c,x,y,z);
  }
  function ball(p,c,x,y,z,w,h=w,d=w){
    const m=mesh(p,sphere,c,x,y,z); m.scale.set(w,h,d); return m;
  }
  function ring(p,c,x,y,z,r,t){return mesh(p,new T.TorusGeometry(r,t,10,40),c,x,y,z)}
  function cylinder(p,c,x,y,z,top,bottom,h){return mesh(p,new T.CylinderGeometry(top,bottom,h,32),c,x,y,z)}
  function blossom(p,x,y,z,r,c){
    for(let i=0;i<5;i++){
      const a=i*Math.PI*.4;
      ball(p,c,x-r*.52*Math.sin(a),y+r*.52*Math.cos(a),z,r*.36,r*.5,r*.17).rotation.z=a;
    }
    ball(p,gold,x,y,z+r*.13,r*.245);
  }
  function flake(p,x,y,z,r,c){
    for(let i=0;i<3;i++)box(p,c,x,y,z,r,.022,.018,.008).rotation.z=Math.PI*i/3;
    ball(p,gold,x,y,z+.012,.028);
  }
  function star(p,c,x,y,z,r){
    const shape=new T.Shape();
    for(let i=0;i<10;i++){
      const a=Math.PI*i/5,l=r*(i%2?.49:1);
      shape[i?'lineTo':'moveTo'](l*Math.sin(a),l*Math.cos(a));
    }
    shape.closePath();
    return mesh(p,new T.ExtrudeGeometry(shape,{depth:.024,bevelSegments:2,bevelSize:.009,bevelThickness:.009}),c,x,y,z);
  }
  const group=(p=root)=>{ const g=new T.Group(); p.add(g); return g; };
  const glasses=group(head);
  const lids=group(head);
  glasses.position.set(-.084,.006,.013);
  lids.position.set(...(FORTUNE?[0,-.074,-.09]:[-.084,-.008,-.039]));
  if(FORTUNE)lids.scale.x=.87;
  for(const s of [-1,1]){
    const arc=new T.QuadraticBezierCurve3(new T.Vector3(.307*s-.106,.55,.694),new T.Vector3(.307*s,.451,.724),new T.Vector3(.307*s+.106,.55,.694));
    mesh(lids,new T.TubeGeometry(arc,12,.017,8,false),0x482028,0,0,0);
    ring(glasses,0x743e21,.302*s,.531,.73,.209,.019);
    ring(glasses,gold,.302*s,.531,.744,.209,.012);
    box(glasses,gold,(s<0?-.564:.614),.546,.53,.022,.022,.45).rotation.y=-s*(s<0?.29:.41);
    ball(glasses,0xfff9dc,.306*s-.147,.673,.761,.017,.03,.014).rotation.z=-.65;
  }
  box(glasses,gold,0,.56,.754,.19,.032,.028);
  const cup=group();
  cylinder(cup,spruce,0,0,0,.229,.191,.343);
  ring(cup,cream,0,.171,0,.218,.021).rotation.x=Math.PI/2;
  cylinder(cup,0x582820,0,.163,0,.207,.2,.016);
  ring(cup,spruce,.222,.01,0,.104,.034);
  flake(cup,0,0,.218,.207,cream);
  for(const [x,z] of [[-.072,-.053],[.047,.077],[.093,-.031]])box(cup,cream,x,.178,z,.077,.051,.072,.015).rotation.y=x*7;
  const steam=Array.from({length:3},()=>ball(cup,0xfff3de,0,.2,0,.035));
  const seat=group();
  cylinder(seat,0x87432c,0,.109,0,.475,.485,.189);
  cylinder(seat,0xc27a45,0,.204,0,.536,.536,.076);
  const laptop=group();
  box(laptop,FORTUNE?0xb0d4c9:0x88a6ba,0,0,0,1.42,.073,.725,.045);
  box(laptop,ink,0,.04,.015,1.23,.026,.49);
  const keys=[];
  for(let i=0;i<4;i++)for(let j=0;j<10;j++){
    const key=new T.BoxGeometry(.097,.019,.075);
    key.translate((j-4.5)*.119,.059,(i-1.5)*.104); keys.push(key);
  }
  mesh(laptop,mergeGeometries(keys),0xccdae7,0,0,0);
  for(const key of keys)key.dispose();
  const lid=group(laptop); lid.position.set(0,.04,.314); lid.rotation.x=.32;
  box(lid,FORTUNE?0xfbd999:0x253c51,0,.34,0,1.43,.704,.062,.032);
  box(lid,FORTUNE?0x20655f:0x355670,0,.34,.032,1.38,.665,.023);
  box(lid,0x78e5ec,0,.34,-.034,1.34,.615,.016);
  if(FORTUNE){
    blossom(lid,0,.34,.063,.137,cream);
    ring(lid,gold,0,.34,.057,.186,.009);
    for(const s of [-1,1]){
      box(lid,gold,s*.56,.086,.056,.15,.015,.01);
      box(lid,gold,s*.63,.151,.056,.015,.14,.01);
    }
  }else flake(lid,0,.34,.055,.32,cream);
  for(const s of [-1,1]){
    if(FORTUNE){
      const leg=group(laptop);leg.position.set(.526*s,-.55,-.133);leg.rotation.z=s*.056;
      cylinder(leg,0x702031,0,0,0,.071,.045,.899);
      cylinder(leg,gold,0,.267,0,.081,.076,.048);
      cylinder(leg,gold,0,-.393,0,.054,.059,.078);
      ball(leg,0x702031,0,-.431,0,.086,.039,.072);
    }else{
      box(laptop,0x8f4d2f,.54*s,-.53,.057,.089,.99,.098).rotation.z=s*.09;
      box(laptop,gold,.58*s,-.974,.057,.104,.06,.113);
    }
  }
  if(FORTUNE){
    box(laptop,0x702031,0,-.159,0,1.31,.124,.57,.048);
    box(laptop,gold,0,-.128,0,1.617,.054,.804,.024);
    box(laptop,0x9a2932,0,-.078,0,1.66,.088,.841,.039);
  }else box(laptop,0xb66c3a,0,-.087,0,1.63,.113,.82,.04);
  const book=group();
  for(const s of [-1,1]){
    const half=group(book); half.rotation.y=.41*s;
    box(half,spruce,.3*s,0,0,.6,.612,.077);
    box(half,cream,.295*s,0,-.06,.563,.562,.079);
    box(half,gold,.30*s,.218,.046,.438,.019,.014);
    box(half,gold,.30*s,-.218,.046,.438,.019,.014);
    star(half,gold,.3*s,0,.048,.124);
  }
  box(book,0x114755,0,0,.012,.086,.627,.073);
  const sign=group();
  box(sign,0x894331,0,-.34,0,.074,.581,.058);
  box(sign,gold,0,0,0,.67,.65,.075,.05);
  box(sign,cream,0,0,.043,.595,.579,.032);
  ring(sign,ink,0,.068,.082,.105,.03);
  box(sign,red,0,-.068,.102,.298,.216,.04);
  ball(sign,cream,0,-.062,.127,.035,.053,.012);
  const wind=Array.from({length:5},(_,i)=>box(root,i%2?gold:cream,0,0,0,.28+.06*(i%3),.029,.035));
  const bulb=group();
  ball(bulb,0xffcc34,0,0,0,.185,.202,.185);
  cylinder(bulb,0x764120,0,-.199,0,.098,.067,.112);
  for(let i=-2;i<=2;i++){
    const a=i*.83; box(bulb,gold,.302*Math.sin(a),.302*Math.cos(a),0,.028,.088,.027).rotation.z=-a;
  }
  const sparks=Array.from({length:7},(_,i)=>star(root,[gold,0x36cdbe,red][i%3],0,0,0,.077+(i%2)*.038));
  const sweat=group();
  ball(sweat,0x48c8fb,0,0,0,.098,.115,.082);
  cylinder(sweat,0x48c8fb,0,.11,0,.004,.092,.16);
  const snow=group();
  // Tiny particles use one dynamic instance buffer per finish. Their positions
  // change every frame, so a bounding sphere from the first frame is invalid.
  const particle=new T.SphereGeometry(1,12,8);
  const transform=new T.Object3D();
  const batches=(FORTUNE?[gold,0xffaeaf]:[0xf2fcff]).map(color=>{
    const indices=Array.from({length:19},(_,i)=>i).filter(i=>!FORTUNE||(i%3?0xffaeaf:gold)===color);
    const batch=new T.InstancedMesh(particle,paint(color),indices.length);
    batch.frustumCulled=false;
    batch.instanceMatrix.setUsage(T.DynamicDrawUsage);
    snow.add(batch);
    return {batch,indices};
  });
  function drift(t){
    for(const {batch,indices} of batches){
      indices.forEach((i,j)=>{
        transform.position.set(1.83*Math.sin(39*i+.16*t),3.94-((i*1.51+t*(.21+.05*(i%4)))%4.1),FORTUNE||i%4?-1:1.5);
        transform.rotation.set(t*.92+i,0,t*1.25+i);
        if(FORTUNE)transform.scale.set(.026,.052,.013);
        else transform.scale.setScalar(.015+(i%3)*.008);
        transform.updateMatrix();
        batch.setMatrixAt(j,transform.matrix);
      });
      batch.instanceMatrix.needsUpdate=true;
    }
  }
  const ground=group();
  if(FORTUNE){
    const profile=[[.01,-.09],[.86,-.09],[.927,-.075],[.97,-.032],[.99,-.005],[.977,.018],[.956,.024],[.01,.024]];
    mesh(ground,new T.LatheGeometry(profile.map(([x,y])=>new T.Vector2(x,y)),80),0x85172d,0,0,0);
    for(const [y,r,t] of [[-.063,.942,.009],[.013,.982,.014],[.026,.842,.006]])
      ring(ground,gold,0,y,0,r,t).rotation.x=Math.PI/2;
    for(const s of [-1,1]){
      const spray=group(ground);spray.position.set(.772*s,.072,.382);spray.rotation.x=-.51;
      for(let i=0;i<3;i++){
        ball(spray,i===1?0x3d9386:0x216e65,s*(i-1)*.118,.036,.005,.046,.118,.031).rotation.z=(1-i)*s*.98;
      }
      blossom(spray,s*.025,.044,.045,.106,cream);
      blossom(spray,-s*.105,.001,.075,.073,0xff7c80);
    }
  }else{
  ball(ground,0x96b4cb,0,-.073,0,1.39,.098,1.13);
  ball(ground,0xe2f0ff,0,-.037,0,1.36,.082,1.095);
  for(const s of [-1,1]){
    ball(ground,0xe0f3ff,1.04*s,-.006,-.13,.28,.067,.22);
    ball(ground,0xf6fbff,1.15*s,.038,-.16,.096,.068,.098);
    ball(ground,0xebf7ff,.92*s,.028,-.04,.109,.066,.08);
  }
  }
  // Batch only fixed decorations, before attaching the animated shadow.
  ground.updateMatrixWorld(true);
  const ornaments=new Map();
  ground.traverse(m=>{
    if(m.geometry!==sphere)return;
    if(!ornaments.has(m.material))ornaments.set(m.material,[]);
    ornaments.get(m.material).push(m);
  });
  for(const [material,parts] of ornaments){
    if(parts.length<2)continue;
    const batch=new T.InstancedMesh(sphere,material,parts.length);
    parts.forEach((part,i)=>{
      batch.setMatrixAt(i,part.matrixWorld);
      part.removeFromParent();
    });
    ground.add(batch);
  }
  const shade=ball(ground,FORTUNE?0x511322:0x9eb5c4,0,.035,0,.819,.023,.496);
  const lens=group();
  ring(lens,ink,0,0,0,.305,.043);ring(lens,gold,0,0,.036,.309,.021);
  box(lens,ink,.225,-.431,0,.084,.402,.085).rotation.z=.48;
  box(lens,cream,-.149,.143,.052,.03,.124,.02).rotation.z=-.64;
  const mail=group();
  box(mail,cream,0,0,0,.67,.422,.058);
  for(const s of [-1,1])box(mail,gold,.15*s,.101,.04,.382,.024,.012).rotation.z=.55*s;
  ball(mail,red,0,.003,.052,.064,.064,.025);
  const notes=group();
  box(notes,0x245368,0,0,0,.65,.808,.063);
  box(notes,cream,0,0,.036,.58,.73,.022);
  box(notes,gold,0,.369,.061,.293,.082,.045);
  const checks=[];
  for(const y of [.199,0,-.199]){
    box(notes,spruce,.082,y,.059,.302,.036,.012);
    const mark=group(notes);checks.push(mark);mark.position.set(-.17,y,.066);
    box(mark,0x098570,-.038,-.019,0,.045,.098,.015).rotation.z=.8;
    box(mark,0x098570,.032,.009,0,.045,.168,.015).rotation.z=-.68;
  }
  const brush=group();
  cylinder(brush,0x883128,0,.038,0,.038,.046,.763);
  cylinder(brush,gold,0,-.323,0,.053,.054,.093);
  cylinder(brush,ink,0,-.444,0,.062,.003,.183);
  const palette=group();
  ball(palette,cream,0,0,0,.31,.242,.041);
  for(const [i,c] of [red,gold,0x12988a,0x30547f].entries())ball(palette,c,(i-1.5)*.132,.113-.048*(i-1.5)**2,.046,.053,.06,.021);
  const response=group();
  box(response,0xfff6df,0,0,0,.825,.419,.105,.05);
  ball(response,cream,-.267,-.23,0,.068);
  const dots=[-1,0,1].map(s=>ball(response,red,.188*s,0,.063,.055));
  return {ground,glasses,lids,cup,steam,seat,laptop,book,sign,bulb,sparks,sweat,snow,drift,shade,lens,mail,notes,checks,brush,palette,response,dots,wind};
}
