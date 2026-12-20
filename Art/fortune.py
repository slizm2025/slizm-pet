"""Fu, a front-view portrait sculpt with articulated accessories. Run with Blender."""
import bpy
from math import sin,cos,exp,pi,tau,sqrt
from mathutils import Vector
from pathlib import Path
import numpy as np

root=Path(__file__).resolve().parent
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.context.preferences.filepaths.save_version=0
scene=bpy.context.scene
def xyz(p):return (p[0],-p[2],p[1])
def X(x):return (x-684)*.00232
def Y(y):return (1685-y)*.00232+.04
arm=bpy.data.armatures.new('Fortune')
rig=bpy.data.objects.new('Fu',arm)
scene.collection.objects.link(rig)
bpy.context.view_layer.objects.active=rig
rig.select_set(True)
bpy.ops.object.mode_set(mode='EDIT')
def bone(name,p,parent=None):
    b=arm.edit_bones.new(name);b.head=xyz(p);b.tail=b.head+Vector((0,0,.12))
    if parent:b.parent=arm.edit_bones[parent]
bone('Hips',(0,.73,0))
bone('Spine',(0,.82,0),'Hips')
bone('Head',(0,1.78,0),'Spine')
bone('Skirt',(0,1.23,0),'Spine')
bone('Scroll',(.22,1.19,.76),'Spine')
for s,side in [(-1,'L'),(1,'R')]:
    bone('Eye'+side,(s*.264,Y(737),.58),'Head')
    bone('Braid'+side,(s*.478,Y(816),.305),'Head')
    bone('Pearl'+side,(s*.862,Y(635),.18),'Head')
    bone('Arm'+side,(.313*s,1.62,0),'Spine')
    bone('Elbow'+side,(.52*s,1.24,.092),'Arm'+side)
    bone('Hand'+side,(.52*s,.925,.285),'Elbow'+side)
    bone('Leg'+side,(.24*s,.74,0),'Hips')
    bone('Knee'+side,(.24*s,.43,0),'Leg'+side)
    bone('Foot'+side,(.24*s,.18,0),'Knee'+side)
bpy.ops.object.mode_set(mode='OBJECT')
arm.display_type='STICK'
verts=[];faces=[];uv=[];colors=[];weights={};materials={}
def paint(name,hexcolor,metal=0):
    m=bpy.data.materials.new(name);materials[name]=m
    color=tuple((v/255)**2.2 for v in bytes.fromhex(hexcolor))+(1,)
    m.diffuse_color=color
    shader=m.node_tree.nodes.get('Principled BSDF')
    shader.inputs['Base Color'].default_value=color
    shader.inputs['Roughness'].default_value=.72-.4*metal
    shader.inputs['Metallic'].default_value=metal
    return m,shader
mat,shader=paint('Brocade','ffffff')
tex=mat.node_tree.nodes.new('ShaderNodeTexImage');tex.location=(-440,290)
tex.image=bpy.data.images.load(str(root/'Fortune.png'));tex.image.pack()
for out,inp in [('Color','Base Color'),('Alpha','Alpha')]:mat.node_tree.links.new(tex.outputs[out],shader.inputs[inp])
for name,color in [('Hair','2f2020'),('velvet','b10d2e'),('Silk','ffe1c4'),('wool','fff4e1'),('Blush','ffceb0'),('wine','851329'),('Rosewood','673228')]:paint(name,color)
paint('Gold','ffcb6c',.36)
paint('Coral','d6323b')
paint('Jade','2e8780',.18)
paint('Ruby','b91528',.19)
paint('Pearl','ffe0a6',.16)
paint('Neck','d99878')

def surface(b,mat,n,m,fn):
    start=len(verts)
    for i in range(m+1):
        for j in range(n+1):
            p,u,v=fn(j/n,i/m)
            weights.setdefault(b,[]).append(len(verts));verts.append(xyz(p));uv.append((u/1536,1-v/1536))
            if i<m and j<n:
                a=start+i*(n+1)+j
                faces.append((a,a+n+1,a+n+2,a+1));colors.append(mat(i) if callable(mat) else mat)

def oval(b,mat,p,r,angle=0,n=16):
    def sample(u,v):
        a=(.5-v)*(pi-.001);t=(u-.5)*tau
        x=r[0]*sin(t)*cos(a);y=r[1]*sin(a)
        return (p[0]+x*cos(angle)-y*sin(angle),p[1]+y*cos(angle)+x*sin(angle),p[2]+r[2]*cos(t)*cos(a)),0,0
    surface(b,mat,n,n//2,sample)

def gem(b,mat,p,r):
    oval(b,mat,p,(r,r,r),n=10 if r<.042 else 16)

def flower(b,x,y,z,r):
    for i in range(5):
        a=tau*i/5
        oval(b,'Pearl',(x-r*sin(a),y+r*cos(a),z),(.64*r,.91*r,.45*r),a,n=10)
    gem(b,'Ruby',(x,y,z+.4*r),.63*r)

def cord(b,mat,path,r,n=24):
    # Follow a curved seam in the front plane without twisting the circular section.
    def sample(u,v):
        p=Vector(path(v))
        axis=(Vector(path(min(1,v+.001)))-Vector(path(max(0,v-.001)))).normalized()
        across=Vector((0,0,1)).cross(axis).normalized()
        return p+r*(sin(tau*u)*across+cos(tau*u)*axis.cross(across)),0,0
    surface(b,mat,8,n,sample)

# Turn a garment profile around the axis between two joints, including the lining.
def sleeve(b,start,end,profile):
    axis=Vector(end)-Vector(start)
    across=Vector((0,0,1)).cross(axis).normalized()
    front=axis.cross(across).normalized()
    def sample(u,v):
        i=round(v*(len(profile)-1));t,r,_=profile[i]
        p=Vector(start)+axis*t+r*(sin(tau*u)*across+cos(tau*u)*front)
        return p,0,0
    surface(b,lambda i:profile[i][2],28,len(profile)-1,sample)

def relief(x,y):
    def bump(cx,cy,w,h):return exp(-((x-cx)/w)**2-((y-cy)/h)**2)
    d=.535*sqrt(max(.02,1-((x-684)/394)**2-((y-588)/412)**2))
    return (d+.124*bump(684,741,216,186)+.053*bump(684,795,25,26)
            +.087*bump(684,330,136,86)+.056*bump(684,477,277,70)
            +sum(.09*bump(684+s*139,804,80,68)+.11*bump(684+s*243,412,74,80) for s in [-1,1]))

def portrait(b,rect,pos,depth,mirror=False):
    x,y,w,h=rect;a,c=pos
    def sample(u,v):
        px=x+w*u;py=y+h*v
        return (X(px),Y(py),depth(px,py)),a+(w-2)*(1-u if mirror else u)+1,c+(h-2)*v+1
    surface(b,'Brocade',max(10,w//8),max(10,h//8),sample)

# A continuous throat overlaps both the collar and the head relief. The top
# follows the jaw, the bottom stays inside the coat, and the middle bends.
neckStart=len(verts)
def throat(u,v):
    a=tau*u
    r=.162+.11*(1-v)**2+.04*v**4
    return (r*sin(a),2.11-.448*v,.046+.84*r*cos(a)),0,0
surface('Spine','Neck',32,12,throat)
oval('Head','Hair',(0,2.605,-.083),(.68,.711,.57),n=36)
portrait('Head',(245,150,878,775),(0,0),relief)
for x,y,r in [(684,376,.039),(437,413,.089),(931,413,.089)]:
    z=relief(x,y)
    oval('Head','Ruby',(X(x),Y(y),z),(r,r,.59*r),n=20)
    gem('Head','Pearl',(X(x)-.31*r,Y(y)+.34*r,z+.54*r),.19*r)
for s,side in [(-1,'L'),(1,'R')]:
    # Paired velvet hair knots sit behind the filigree of the original crown.
    oval('Head','velvet',(s*.396,3.33,.036),(.247,.229,.205),s*.35,n=32)
    for k in [-1,1]:
        cord('Head','Gold',lambda t:(s*(.396+.218*cos(2.28*t-.91)),3.33+.194*sin(2.28*t-.91)+k*.011,.146),.009)
    flower('Head',s*.559,3.41,.229,.067)
    gem('Head','Gold',(s*.559,3.41,.28),.019)
    l=475 if s<0 else 684
    portrait('Eye'+side,(l,665,209,140),(900+l-475,0),lambda x,y:relief(x,y)+.016)
    braid='Braid'+side
    for i,(x,y,w,h,z) in enumerate([(479,857,54,64,.268),(475,946,41,39,.28),(492,994,37,45,.304),(507,1040,34,36,.345),(534,1125,25,44,.378)]):
        oval(braid,'Hair',(s*abs(X(x)),Y(y),z),(w*.00232,h*.00232,.088),s*(-.18 if i%2 else .29))
    portrait(braid,(400 if s<0 else 788,790,180,400),(900,160),
        lambda x,y:.297+.156*min(1,(y-790)/276)+.057*cos((abs(x-684)-194)/45),s>0)
    flower(braid,s*.372,Y(1074),.514,.039)
    pearl='Pearl'+side
    x=s*.86
    oval(pearl,'Gold',(x,Y(665),.237),(.012,.076,.012),n=10)
    gem(pearl,'Gold',(x,Y(679),.247),.046)
    for j in [-1,0,1]:
        length=.22 if j else .342
        oval(pearl,'Gold',(x+j*.042,Y(690)-length/2,.247),(.007,length*.55,.007),n=8)
        for i in range(6 if not j else 4):
            gem(pearl,'Pearl' if i%2 else 'Gold',(x+j*.042,Y(704)-.052*i,.251),.021)
        if j:gem(pearl,'Gold',(x+j*.042,Y(690)-length,.25),.026)
    oval(pearl,'Ruby',(x,Y(690)-.36,.25),(.043,.075,.044))
    gem(pearl,'Gold',(x,Y(690)-.432,.25),.022)

# Brocade jacket, pleated underskirt, parted outer robe and embroidered apron.
def jacket(u,v):
    a=(u-.5)*tau
    y=907+249*v
    w=float(np.interp(y,[907,952,1035,1156],[89,144,153,144]))
    x=(w+4)*sin(a)
    tx=x if cos(a)>0 else 116+12*cos(9*a)
    return (x*.00232,Y(y),w*.00205*cos(a)),280+tx,y-104
surface('Spine','Brocade',60,28,jacket)
# Layer a short, curved cape over the shoulders, with a padded trim and jade clasp.
def cape(a,v):
    r=.22+.266*sin(v*1.45)
    return (r*sin(a),1.834-.268*v-.089*cos(a)*v+.025*v*sin(a)**2,r*.816*cos(a))
surface('Spine','velvet',64,10,lambda u,v:(cape((u-.5)*tau,v),0,0))
for v,r,mat in [(.645,.018,'Gold'),(.996,.065,'wool')]:
    cord('Spine',mat,lambda t:cape((t-.5)*pi*1.15,v),r,40)
oval('Spine','wool',(0,1.742,.187),(.272,.136,.153),n=32)
for s in [-1,1]:
    cord('Spine','wool',lambda t:(s*(.006+.229*t),1.591+.107*t+.062*t*t,.361-.13*t*t),.067,18)
    oval('Spine','Gold',(s*.06,1.503,.447),(.074,.023,.027),s*.27)
flower('Spine',0,1.513,.465,.039)
def skirt(u,v,layer):
    a=(u-.5)*tau
    r=.319+.31*v+.04*sin(pi*v)
    y=1.28-1.084*v
    if layer=='outer':
        a=.46+(tau-.92)*u
        r+=.048+.021*cos(14*a)*v
        y+=v**3*(.122+.102*sin(a)**2)
        tex=(254+592*(1-abs(2*u-1)),1084+392*v)
    elif layer=='apron':
        a=(u-.5)*(1.23-.41*v)
        y+=v**3*(.018+.026*sin(a)**2)
        r+=.035+.014*cos(3*pi*u)*v
        tex=(13+214*u,1081+430*v)
    else:
        r+=.019*cos(24*a)*v
        y+=.085*sin(a)**2*v**4
        tex=(0,0)
    return (r*sin(a),y,r*.88*cos(a)),*tex
surface('Skirt','Coral',144,16,lambda u,v:skirt(u,v,'inner'))
for v0,v1 in [(.877,.902),(.923,.932)]:
    def piping(u,v):
        (x,y,z),_,_=skirt(u,v0+(v1-v0)*v,'inner')
        return (x*1.006,y,z*1.006),0,0
    surface('Skirt','Gold',144,1,piping)
surface('Skirt','Brocade',96,24,lambda u,v:skirt(u,v,'outer'))
surface('Skirt','Brocade',20,22,lambda u,v:skirt(u,v,'apron'))
for s in [-1,1]:
    oval('Spine','Gold',(.088*s,1.28,.352),(.106,.049,.038),s*.35)
    def sash(u,v):
        x=s*(.054+.109*v)+(u-.5)*.081
        return (x,1.278-.584*v+.045*s*(u-.5)*v,.374+.121*v+.021*sin(v*pi)),942+122*u,802+28*v
    surface('Skirt','Brocade',6,12,sash)
oval('Spine','Gold',(0,1.277,.394),(.082,.073,.048))
gem('Spine','Jade',(0,1.277,.422),.055)
for i in range(5):gem('Skirt','Gold',(0,1.197-.046*i,.39+.009*i),.024)
gem('Skirt','Jade',(0,.936,.452),.056)
for i in range(-3,4):oval('Skirt','Gold',(i*.012,.798,.489),(.009,.094,.008),.051*i,n=8)
for s,side in [(-1,'L'),(1,'R')]:
    a,e,h='Arm'+side,'Elbow'+side,'Hand'+side
    shoulder=(.313*s,1.62,0);elbow=(.52*s,1.24,.092);wrist=(.52*s,.925,.285)
    sleeve(a,shoulder,elbow,[(-.23,.008,'velvet'),(-.13,.123,'velvet'),(.16,.169,'velvet'),(.48,.193,'Gold'),(.53,.196,'velvet'),(.6,.196,'wool'),(.66,.211,'wool'),(.78,.217,'wool'),(.88,.209,'wool'),(.93,.183,'wool'),(.88,.141,'wool')])
    oval(e,'velvet',elbow,(.157,.157,.157))
    sleeve(e,elbow,wrist,[(0,.156,'velvet'),(.22,.176,'velvet'),(.38,.177,'velvet'),(.54,.159,'Gold'),(.595,.161,'wine'),(.703,.166,'Gold'),(.75,.173,'wool'),(.79,.187,'wool'),(.878,.192,'wool'),(.94,.173,'wool'),(.963,.142,'wool'),(.946,.104,'Silk'),(.77,.086,'Silk')])
    # One rounded palm with shallow knuckles, not four parallel ridges.
    oval(h,'Blush',(.519*s,.91,.332),(.108,.106,.105),s*.2,n=24)
    for j in range(3):
        oval(h,'Blush',((.483-.012*j)*s,.862+j*.034,.369),(.063,.046,.059),s*.35,n=14)
    oval(h,'Blush',(.445*s,.966,.376),(.063,.042,.058),s*.54)
    x=.24*s
    oval('Leg'+side,'wine',(x,.573,0),(.128,.224,.148))
    oval('Knee'+side,'wool',(x,.324,0),(.14,.182,.14))
    shoe='Foot'+side
    oval(shoe,'velvet',(x,.149,.084),(.16,.127,.226))
    oval(shoe,'Gold',(x,.082,.093),(.161,.036,.226))
    oval(shoe,'Rosewood',(x,.057,.093),(.157,.033,.221))
    flower(shoe,x,.183,.292,.04)

surface('Scroll','Brocade',16,24,lambda u,v:((.22+(u-.5)*.505,1.19+(.5-v)*.861,.76+.043*sin(pi*v)+.012*sin(pi*u)),1191+238*u,161+438*v))
for s in [-1,1]:
    y=1.19+s*.43
    sleeve('Scroll',(-.078,y,.76),(.518,y,.76),[(0,.012,'Rosewood'),(.02,.055,'Rosewood'),(.06,.058,'Gold'),(.09,.058,'Gold'),(.1,.041,'Gold'),(.9,.041,'Gold'),(.91,.058,'Gold'),(.94,.058,'Rosewood'),(.98,.055,'Rosewood'),(1,.012,'Rosewood')])
    for end in [-1,1]:gem('Scroll','Jade',(.22+.296*end,y,.76),.032)

mesh=bpy.data.meshes.new('Embroidered silk')
mesh.from_pydata(verts,[],faces);mesh.update()
layer=mesh.uv_layers.new(name='Paint')
layer.data.foreach_set('uv',np.array(uv,dtype=np.float32)[np.array(faces).flatten()].ravel())
toy=bpy.data.objects.new('Fortune',mesh);scene.collection.objects.link(toy)
for m in materials.values():mesh.materials.append(m)
ids={k:i for i,k in enumerate(materials)}
mesh.polygons.foreach_set('material_index',[ids[k] for k in colors])
mesh.polygons.foreach_set('use_smooth',[True]*len(faces))
for name,indices in weights.items():toy.vertex_groups.new(name=name).add(indices,1,'REPLACE')
for row in range(13):
    ring=list(range(neckStart+row*33,neckStart+(row+1)*33))
    t=row/12
    spine=t*t*(3-2*t)
    toy.vertex_groups['Spine'].add(ring,spine,'REPLACE')
    toy.vertex_groups['Head'].add(ring,1-spine,'REPLACE')
toy.modifiers.new('Joints','ARMATURE').object=rig;toy.parent=rig
rig.select_set(False);bpy.context.view_layer.objects.active=toy
for area in bpy.context.screen.areas:
    if area.type=='VIEW_3D':
        space=area.spaces.active;space.shading.color_type='TEXTURE';space.shading.light='FLAT'
        space.overlay.show_overlays=False;space.region_3d.view_distance=6.2
        space.region_3d.view_location=(0,0,1.8);space.region_3d.view_rotation=(.731,.682,0,0)
bpy.ops.export_scene.gltf(filepath=str(root/'Fortune.glb'),export_format='GLB',export_animations=False,export_skins=True,export_yup=True)
# Keep the GLB in its rest pose for Three.js, but open the sculpt holding the scroll.
from mathutils import Matrix
def pose(name,p,angle=0):
    b=rig.pose.bones[name]
    b.matrix=Matrix.Translation(xyz(p)) @ Matrix.Rotation(-angle,4,'Y') @ b.bone.matrix_local.to_3x3().to_4x4()
    bpy.context.view_layer.update()
pose('Scroll',(.125,1.167,.615),-.62)
for s,side in [(-1,'L'),(1,'R')]:
    wrist=Vector((-.247,.906,.621) if s<0 else (.474,1.476,.621))
    arm_bone=rig.pose.bones['Arm'+side];elbow=rig.pose.bones['Elbow'+side];hand=rig.pose.bones['Hand'+side]
    origin=arm_bone.head.copy();target=Vector(xyz(wrist));axis=(target-origin).normalized()
    pole=Vector((s,.36,-.68));pole=(pole-axis*pole.dot(axis)).normalized()
    a=(elbow.head-origin).length;b=(hand.head-elbow.head).length;d=min((target-origin).length,a+b-.001)
    along=(d*d+a*a-b*b)/(2*d)
    mid=origin+axis*along+pole*sqrt(max(0,a*a-along*along))
    for joint,child,goal in [(arm_bone,elbow,mid),(elbow,hand,target)]:
        rot=(child.head-joint.head).rotation_difference(goal-joint.head)
        joint.matrix=Matrix.Translation(joint.head) @ rot.to_matrix().to_4x4() @ joint.matrix.to_3x3().to_4x4()
        bpy.context.view_layer.update()
    pose('Hand'+side,wrist)
bpy.ops.wm.save_as_mainfile(filepath=str(root/'Fortune.blend'))
print(len(verts),'vertices',len(arm.bones),'bones')
