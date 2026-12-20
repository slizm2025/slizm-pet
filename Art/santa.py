"""Build the editable toy, its skeleton and the two interchange formats in Blender."""
import bpy
from math import sin, cos, pi, tau, sqrt
from mathutils import Vector
from pathlib import Path

out = Path(__file__).resolve().parent
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.context.preferences.filepaths.save_version = 0
scene = bpy.context.scene
scene.unit_settings.system = 'METRIC'

# Design coordinates: +Y up, +Z toward the viewer. Blender is Z-up.
def xyz(p):
    x, y, z = p
    return (x, -z, y)

palette = {
    'coat':'cc1e36', 'hat':'e32a3c', 'trim':'fff6df', 'fur':'fff8f0', 'curl':'f5e3d2',
    'peach':'ffb782', 'nose':'ff8a66', 'blush':'f98577', 'mouth':'601c24', 'tongue':'ff7675',
    'iris':'502518', 'pupil':'201320', 'glint':'ffffff', 'scarf':'137783', 'edge':'50c2bd',
    'pine':'157258', 'berry':'ff3746', 'brass':'ffb83a', 'belt':'472633', 'sole':'211626',
    'boot':'563038', 'mitten':'a71030', 'pants':'86203a', 'seam':'ec5461'
}
def linear(v):
    v /= 255
    return v / 12.92 if v < .04045 else ((v + .055) / 1.055)**2.4

materials = {}
for key, hx in palette.items():
    mat = bpy.data.materials.new(key)
    rgba = tuple(linear(c) for c in bytes.fromhex(hx)) + (1,)
    mat.diffuse_color = rgba
    mat.use_nodes = True
    shader = mat.node_tree.nodes.get('Principled BSDF')
    shader.inputs['Base Color'].default_value = rgba
    shader.inputs['Roughness'].default_value = .29 if key in ('brass','pupil','iris','boot','nose') else .81
    shader.inputs['Metallic'].default_value = .38 if key == 'brass' else 0
    materials[key] = mat

arm = bpy.data.armatures.new('Toy joints')
rig = bpy.data.objects.new('Santa', arm)
scene.collection.objects.link(rig)
bpy.context.view_layer.objects.active = rig
rig.select_set(True)
bpy.ops.object.mode_set(mode='EDIT')
def joint(name, pos, parent=None):
    b = arm.edit_bones.new(name)
    b.head = xyz(pos)
    b.tail = b.head + Vector((0,0,.15))
    if parent: b.parent = arm.edit_bones[parent]

joint('Hips', (0,.73,0))
joint('Spine', (0,.82,0),'Hips')
joint('Head', (0,1.78,0),'Spine')
joint('Cap', (0,2.84,0),'Head')
joint('Tassel', (.81,3.15,-.04),'Cap')
joint('Scarf', (.29,1.62,.42),'Spine')
for s, side in [(-1,'L'),(1,'R')]:
    joint('Eye'+side, (.307*s,2.33,.635),'Head')
    joint('Arm'+side, (.49*s,1.48,0),'Spine')
    joint('Elbow'+side, (.68*s,1.15,.055),'Arm'+side)
    joint('Hand'+side, (.72*s,.89,.12),'Elbow'+side)
    joint('Leg'+side, (.264*s,.74,0),'Hips')
    joint('Knee'+side, (.264*s,.43,0),'Leg'+side)
    joint('Foot'+side, (.264*s,.22,0),'Knee'+side)
bpy.ops.object.mode_set(mode='OBJECT')
arm.display_type = 'STICK'

# A single skinned mesh. Each curved piece is weighted to its articulated toy joint.
verts, faces, colors, weights = [], [], [], {}
def surface(bone, color, rows, cols, fn, loop=False, reverse=False):
    offset = len(verts)
    for i in range(rows):
        for j in range(cols):
            verts.append(xyz(fn(i,tau*j/cols)))
    weights.setdefault(bone,[]).extend(range(offset,len(verts)))
    for i in range(rows if loop else rows-1):
        for j in range(cols):
            a = offset + i*cols
            b = offset + (i+1)%rows*cols
            k = (j+1)%cols
            face = (a+j, b+j, b+k, a+k)
            faces.append(face[::-1] if reverse else face)
            colors.append(color)

def bulb(bone, color, p, size, tilt=0, n=16):
    x,y,z=p
    w,h,d=size
    m = n//2
    def point(i,t):
        a = (i/m-.5)*(pi-.0001)
        u,v = w*cos(a)*cos(t), h*sin(a)
        return (x+u*cos(tilt)-v*sin(tilt), y+u*sin(tilt)+v*cos(tilt), z+d*cos(a)*sin(t))
    surface(bone,color,m+1,n,point)

def loft(bone, color, rings, n=32, pleat=0):
    def point(i,t):
        x,y,z,w,d=rings[i]
        k=1+pleat*cos(11*t+.32*i)
        return (x+w*cos(t)*k,y,z+d*sin(t)*k)
    surface(bone,color,len(rings),n,point)

def band(bone,color,y,w,d,r,h,z=0):
    def point(i,t):
        a=tau*i/12
        return ((w+r*cos(a))*cos(t), y+h*sin(a), z+(d+r*cos(a))*sin(t))
    surface(bone,color,12,40,point,True)

# Swept, tapered curves for whiskers, brows and the bent tip of the cap.
def sweep(bone,color,path,n=14):
    def point(i,t):
        x,y,z,w,d=path[i]
        a,b = path[max(0,i-1)],path[min(i+1,len(path)-1)]
        u,v=b[0]-a[0],b[1]-a[1]
        l=sqrt(u*u+v*v)
        return (x+w*v/l*cos(t), y-w*u/l*cos(t), z+d*sin(t))
    surface(bone,color,len(path),n,point)

loft('Spine','coat',[(0,y,0,w,d) for y,w,d in [(.61,.001,.001),(.62,.48,.41),(.68,.6,.5),(.85,.64,.54),(1.08,.62,.52),(1.36,.56,.44),(1.52,.49,.38),(1.64,.28,.26),(1.66,.001,.001)]])
band('Spine','trim',.68,.534,.45,.105,.098)
band('Spine','belt',.924,.595,.506,.056,.099)
for s in [-1,1]:
    bulb('Spine','brass',(0,.925+s*.084,.565),(.152,.025,.028))
    bulb('Spine','brass',(.126*s,.925,.565),(.025,.09,.028))
bulb('Spine','brass',(.066,.925,.59),(.072,.015,.016))
for y,z in [(1.15,.507),(1.34,.451)]:
    bulb('Spine','brass',(0,y,z),(.051,.052,.034))
band('Spine','scarf',1.59,.465,.414,.143,.159)
band('Spine','edge',1.526,.516,.463,.076,.032)
bulb('Scarf','scarf',(.36,1.369,.509),(.159,.319,.083),.21)
for i in range(5):
    bulb('Scarf','edge',(.306+i*.048,1.081+i*.009,.523),(.023,.062,.035),.22,10)
for i in range(2):
    bulb('Scarf','edge',(.404-i*.011,1.156+i*.052,.564),(.125,.018,.018),.21)

bulb('Head','peach',(0,2.325,0),(.802,.728,.676),n=44)
bulb('Head','curl',(0,2.01,.183),(.729,.495,.548),n=32)
bulb('Head','fur',(0,1.898,.409),(.56,.386,.356),n=32)
for s,side in [(-1,'L'),(1,'R')]:
    bulb('Head','peach',(.765*s,2.233,0),(.137,.17,.12))
    bulb('Head','blush',(.813*s,2.227,.085),(.054,.081,.031))
    for i in range(4):
        bulb('Head','curl',((.721-.029*i)*s,2.53-i*.135,.177),(.133,.181,.155),-.3*s)
    for i in range(4):
        a=(i+1)*.327
        bulb('Head','fur',(.671*s*sin(a),2.092-.381*cos(a),.53-.22*sin(a)**2),(.154,.202,.191),-.54*s*sin(a))
    bulb('Head','blush',(.465*s,2.151,.526),(.123,.073,.052),s*.1)
    eye='Eye'+side
    x=.307*s
    bulb(eye,'iris',(x,2.328,.615),(.112,.145,.074),n=24)
    bulb(eye,'pupil',(x-.004*s,2.346,.648),(.087,.111,.052),n=22)
    bulb(eye,'glint',(x-.032,2.398,.695),(.035,.038,.018))
    bulb(eye,'glint',(x+.038,2.295,.697),(.014,.014,.007),n=10)
    sweep('Head','fur',[(s*u,y,z,r,r) for u,y,z,r in [(.172,2.55,.627,.008),(.216,2.583,.63,.045),(.295,2.604,.606,.054),(.373,2.59,.576,.046),(.463,2.54,.541,.004)]])
    sweep('Head','trim',[(s*u,y,z,r,r*.94) for u,y,z,r in [(.0,2.071,.735,.03),(.082,2.068,.771,.101),(.191,2.024,.763,.114),(.309,2.016,.732,.085),(.407,2.05,.669,.052),(.467,2.114,.628,.003)]],22)
    a,e,h='Arm'+side,'Elbow'+side,'Hand'+side
    bulb(a,'coat',(.593*s,1.315,.021),(.173,.281,.192),.52*s,22)
    bulb(e,'coat',(.702*s,1.06,.075),(.166,.243,.171),.16*s,20)
    bulb(e,'trim',(.712*s,.96,.10),(.189,.099,.19),.15*s,20)
    bulb(h,'mitten',(.726*s,.823,.143),(.144,.168,.159),.09*s,20)
    bulb(h,'seam',(.632*s,.855,.255),(.072,.089,.079),.32*s)
    x=.264*s
    bulb('Leg'+side,'pants',(x,.565,0),(.204,.266,.221),n=20)
    bulb('Knee'+side,'boot',(x,.335,0),(.188,.166,.188),n=20)
    bulb('Knee'+side,'belt',(x,.387,0),(.202,.075,.202),n=20)
    bulb('Foot'+side,'boot',(x,.187,.089),(.209,.161,.284),n=24)
    bulb('Foot'+side,'sole',(x,.083,.092),(.215,.069,.285),n=24)

bulb('Head','mouth',(0,1.949,.758),(.151,.096,.038))
bulb('Head','tongue',(0,1.901,.787),(.083,.031,.015))
bulb('Head','nose',(0,2.174,.728),(.156,.118,.142),n=26)
bulb('Head','nose',(-.035,2.192,.824),(.075,.041,.036))

loft('Cap','hat',[(0,2.68,0,.77,.678),(0,2.85,0,.815,.69),(.013,3.02,-.01,.765,.629),(.062,3.178,-.023,.669,.553),(.143,3.311,-.04,.555,.46),(.239,3.412,-.055,.43,.348),(.293,3.483,-.055,.297,.238),(.309,3.514,-.051,.128,.127),(.319,3.523,-.05,.002,.002)],56,.024)
sweep('Cap','coat',[(.18,3.166,-.044,.314,.319),(.375,3.242,-.041,.261,.293),(.581,3.224,-.04,.227,.25),(.726,3.155,-.04,.177,.198),(.817,3.031,-.04,.121,.147),(.895,2.85,-.04,.059,.069)],24)
band('Head','trim',2.799,.716,.62,.143,.168)
for i in range(32):
    a=tau*i/32
    bulb('Head','trim',(.727*cos(a),2.791+.009*sin(7*a),.636*sin(a)),(.139,.161,.139),n=12)
bulb('Tassel','fur',(.915,2.793,-.04),(.207,.222,.218),n=22)
for i in range(9):
    a=tau*i/9
    bulb('Tassel','fur',(.915+.158*cos(a),2.793+.162*sin(a),-.003),(.071,.077,.076),n=10)
for i in range(3):
    bulb('Head','pine',(-.609+.102*i,2.888+.052*sin(i*2),.561+.064*i),(.073,.159,.038),.951-i*.81)
for x,y in [(-.589,2.817),(-.487,2.824),(-.534,2.747)]:
    bulb('Head','berry',(x,y,.659),(.063,.063,.061))

mesh=bpy.data.meshes.new('Patchwork')
mesh.from_pydata(verts, [], faces)
mesh.update()
toy=bpy.data.objects.new('Nicholas',mesh)
scene.collection.objects.link(toy)
for m in materials.values(): mesh.materials.append(m)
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
        space.shading.color_type='MATERIAL'
        space.overlay.show_overlays=False
        space.region_3d.view_distance=6.4
        space.region_3d.view_location=(0,0,1.8)
        space.region_3d.view_rotation=(.766,.643,0,0)
bpy.ops.wm.save_as_mainfile(filepath=str(out/'Santa.blend'))
bpy.ops.export_scene.gltf(filepath=str(out/'Santa.glb'), export_format='GLB', export_animations=False, export_skins=True, export_yup=True)
bpy.ops.wm.usd_export(filepath=str(out/'Santa.usdz'),export_armatures=True,export_animation=False,convert_orientation=True,export_global_up_selection='Y',export_global_forward_selection='NEGATIVE_Z')
print(len(verts),'vertices',len(arm.bones),'bones')
