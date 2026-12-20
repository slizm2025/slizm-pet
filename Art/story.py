"""Rebuild a soft sculpt from the original painted Santa layers. Runs in Blender."""
from pathlib import Path
from math import sin, cos, sqrt, pi, tau, exp
import bpy
import numpy as np
from mathutils import Vector

out = Path(__file__).resolve().parent
source = out.parent/'Sources'/'Resources'/'Sprites'
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.context.preferences.filepaths.save_version = 0
scene = bpy.context.scene

def xyz(p):
    x,y,z=p
    return (x,-z,y)

arm=bpy.data.armatures.new('Toy joints')
rig=bpy.data.objects.new('Santa',arm)
scene.collection.objects.link(rig)
bpy.context.view_layer.objects.active=rig
rig.select_set(True)
bpy.ops.object.mode_set(mode='EDIT')
def joint(name,p,parent=None):
    b=arm.edit_bones.new(name)
    b.head=xyz(p)
    b.tail=b.head+Vector((0,0,.14))
    if parent: b.parent=arm.edit_bones[parent]

joint('Hips',(0,.73,0))
joint('Spine',(0,.82,0),'Hips')
joint('Head',(0,1.78,0),'Spine')
joint('Cap',(.52,3.23,-.03),'Head')
joint('Tassel',(1.03,2.89,-.08),'Cap')
joint('Scarf',(.29,1.62,.42),'Spine')
for s,side in [(-1,'L'),(1,'R')]:
    joint('Eye'+side,((193 if s<0 else 258)*.009-2.115,2.319 if s<0 else 2.292,.635),'Head')
    joint('Arm'+side,(.49*s,1.48,0),'Spine')
    joint('Elbow'+side,(.68*s,1.15,.055),'Arm'+side)
    joint('Hand'+side,(.72*s,.89,.12),'Elbow'+side)
    joint('Leg'+side,(.264*s,.74,0),'Hips')
    joint('Knee'+side,(.264*s,.43,0),'Leg'+side)
    joint('Foot'+side,(.264*s,.22,0),'Knee'+side)
bpy.ops.object.mode_set(mode='OBJECT')
arm.display_type='STICK'
verts,faces,uv,colors,weights=[],[],[],[],{}
materials={}

def paint(name,hexcolor='ffffff',texture=None):
    mat=bpy.data.materials.new(name)
    materials[name]=mat
    color=tuple((v/255)**2.2 for v in bytes.fromhex(hexcolor))+(1,)
    mat.diffuse_color=color
    shader=mat.node_tree.nodes.get('Principled BSDF')
    shader.inputs['Base Color'].default_value=color
    shader.inputs['Roughness'].default_value=.46 if name=='leather' else .86
    if texture:
        image=mat.node_tree.nodes.new('ShaderNodeTexImage')
        image.image=texture
        image.location=(-440,280)
        mat.node_tree.links.new(image.outputs['Color'],shader.inputs['Base Color'])

for name,color in [('velvet','951829'),('wine','820e21'),('pants','69071d'),('leather','462921'),('sole','291d1c'),('wool','f3e5ce'),('rib','7d99a9')]:
    paint(name,color)

def grid(rows,cols,fn):
    start=len(verts)
    for i in range(rows):
        for j in range(cols):
            bone,color,p,tex=fn(i,tau*j/cols)
            weights.setdefault(bone,[]).append(len(verts))
            verts.append(xyz(p));uv.append(tex)
            if i<rows-1:
                a=start+i*cols+j
                b=start+i*cols+(j+1)%cols
                faces.append((a,a+cols,b+cols,b));colors.append(color)

def oval(bone,color,pos,size,angle=0,n=24):
    x,y,z=pos;w,h,d=size
    def point(i,t):
        a=(i/(n//2)-.5)*(pi-.0001)
        u,v=w*cos(a)*cos(t),h*sin(a)
        p=(x+u*cos(angle)-v*sin(angle),y+u*sin(angle)+v*cos(angle),z+d*cos(a)*sin(t))
        return bone,color,p,(t/tau,i/(n//2))
    grid(n//2+1,n,point)

def load(name):
    image=bpy.data.images.load(str(source/(name+'.png')))
    image.pack()
    paint(name,texture=image)
    return np.array(image.pixels[:]).reshape(512,512,4)[::-1,:,3]

# Rows of the cutout define the horizontal sections of a closed volume. The
# head's front relief adds separate depth for the nose, cheeks and moustache.
def head_depth(x,y):
    def peak(cx,cy,w,h): return exp(-((x-cx)/w)**2-((y-cy)/h)**2)
    return (.64*sqrt(max(0,1-((x-239)/86)**2-((y-202)/125)**2))
        +.079*peak(225,242,54,41)+.137*peak(222,227,14,12)
        +.053*peak(194,240,27,11)+.053*peak(246,240,27,11))

def skin(name,bone,y0,y1,cx,base,unit,depth,offset=0):
    alpha=load(name)
    spans=[]
    for y in range(y1,y0-1,-1):
        xx=np.where(alpha[y]>.77)[0]
        if len(xx)>2: spans.append((float(xx[0]),float(xx[-1]),y))
    profile=np.array(spans)
    if name in ('face','coat','tail'):
        for side in range(2):
            profile[:,side]=np.convolve(np.pad(profile[:,side],4,mode='edge'),np.ones(9)/9,mode='valid')
    def point(i,t):
        l,r,y=spans[i]
        edge=.05 if i in [0,len(spans)-1] else 1
        ll,rr=profile[i,:2]
        x=(ll+rr)/2+cos(t)*(rr-ll)*edge/2
        d=min(depth,(r-l)*unit*.49)*edge
        front=sin(t)>=0
        z=d*sin(t)
        texX=(l+r)/2+cos(t)*(r-l)*.99/2;texY=y
        if name=='face':
            if front:
                mix=min(1,max(0,(y-158)/36),max(0,(290-y)/16))
                z+=mix*min(1,3*sin(t))*(head_depth(x,y)-z)
            elif 174<y<278:
                # Hair at the back, sampled from the painted temple and beard.
                texX=178+cos(t)*13;texY=263+sin(t)*6+(y-215)*.11
            # Project the lower curls beyond the knitted collar, tapering to a point.
            taper=min(1,max(0,(y-255)/50))
            z+=taper**2*(.59-.50*z)
        if name=='coat':
            if not front: texX=268+cos(t)*22
            if 202<x<246 and 297<y<312 and front: texX,texY=258+(x-224)*.6,319+(y-297)*.65
            if 245<x<294 and 306<y<359 and front: joint='Scarf'
            else: joint=bone
        elif name=='tail': joint='Tassel' if y>160 else 'Cap'
        else: joint=bone
        if name.startswith('eye'):
            z=head_depth(x,y)+.018+.012*max(0,sin(t))
            if not front: z-=.056
        return joint,name,((x-cx)*unit,base-y*unit,z+offset),((texX+.5)/512,1-(texY+.5)/512)
    grid(len(spans),64 if name in ('face','coat') else 32,point)

skin('face','Head',64,305,235,4.191,.009,.721)
skin('eyeL','EyeL',191,225,235,4.191,.009,.018)
skin('eyeR','EyeR',194,229,235,4.191,.009,.018)
skin('tail','Cap',65,216,235,4.191,.009,.227,-.07)
skin('coat','Spine',276,431,235,3.77,.0074,.493)
for s,side in [(-1,'L'),(1,'R')]:
    a,e,h='Arm'+side,'Elbow'+side,'Hand'+side
    oval(a,'velvet',(.593*s,1.315,.021),(.173,.281,.188),.52*s)
    oval(e,'velvet',(.702*s,1.06,.075),(.161,.242,.169),.16*s)
    oval(e,'wool',(.712*s,.96,.10),(.189,.098,.191),.15*s)
    oval(h,'wine',(.726*s,.823,.143),(.144,.168,.159),.09*s)
    oval(h,'wine',(.632*s,.855,.255),(.072,.089,.079),.32*s)
    x=.264*s
    oval('Leg'+side,'pants',(x,.565,0),(.204,.266,.221))
    oval('Knee'+side,'leather',(x,.335,0),(.188,.166,.188))
    oval('Knee'+side,'sole',(x,.387,0),(.202,.05,.202))
    oval('Foot'+side,'leather',(x,.187,.089),(.209,.161,.284))
    oval('Foot'+side,'sole',(x,.083,.092),(.215,.064,.285))

mesh=bpy.data.meshes.new('Storybook')
mesh.from_pydata(verts,[],faces)
mesh.update()
layer=mesh.uv_layers.new(name='Paint')
layer.data.foreach_set('uv',np.array(uv,dtype=np.float32)[np.array(faces).flatten()].ravel())
toy=bpy.data.objects.new('Nicholas',mesh)
scene.collection.objects.link(toy)
for m in materials.values():mesh.materials.append(m)
ids={k:i for i,k in enumerate(materials)}
mesh.polygons.foreach_set('material_index',[ids[k] for k in colors])
mesh.polygons.foreach_set('use_smooth',[True]*len(faces))
for name,indices in weights.items(): toy.vertex_groups.new(name=name).add(indices,1,'REPLACE')
toy.modifiers.new('Toy joints','ARMATURE').object=rig
toy.parent=rig
rig.select_set(False)
bpy.context.view_layer.objects.active=toy
for area in bpy.context.screen.areas:
    if area.type == 'VIEW_3D':
        space=area.spaces.active
        space.shading.color_type='TEXTURE'
        space.shading.light='FLAT'
        space.overlay.show_overlays=False
        space.region_3d.view_distance=6.4
        space.region_3d.view_location=(0,0,1.8)
        space.region_3d.view_rotation=(.731,.682,0,0)
bpy.ops.wm.save_as_mainfile(filepath=str(out/'Story.blend'))
bpy.ops.export_scene.gltf(filepath=str(out/'Story.glb'),export_format='GLB',export_animations=False,export_skins=True,export_yup=True)
bpy.ops.wm.usd_export(filepath=str(out/'Story.usdz'),export_armatures=True,export_animation=False,convert_orientation=True,export_global_up_selection='Y',export_global_forward_selection='NEGATIVE_Z')
print(len(verts),'vertices',len(arm.bones),'bones')
