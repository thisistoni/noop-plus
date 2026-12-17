# Renders the band. Units: cm. X along the band's width, Y along the wrist (around), Z up.
import bpy, math, sys
from mathutils import Vector
out, W, H, spp = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4])
bpy.ops.wm.read_factory_settings(use_empty=True)
sc=bpy.context.scene
def mat(name,col,metal,rough):
    m=bpy.data.materials.new(name); m.use_nodes=True; b=m.node_tree.nodes['Principled BSDF']
    b.inputs['Base Color'].default_value=(*col,1); b.inputs['Metallic'].default_value=metal; b.inputs['Roughness'].default_value=rough; return m,b
steel,_=mat('steel',(.66,.68,.72),1,.2)
satin,_=mat('satin',(.80,.81,.84),1,.5)
dark,_=mat('dark',(.012,.013,.016),0,.35)
fab,fb=mat('fabric',(.016,.017,.021),0,.78)
fb.inputs['Sheen Weight'].default_value=.35; fb.inputs['Sheen Roughness'].default_value=.4
# Basket weave from UV (u across, v along in cm)
nt=fab.node_tree; N=nt.nodes; L=nt.links
def node(t,**k):
    n=N.new(t); [setattr(n,a,b) for a,b in k.items()]; return n
uv=node('ShaderNodeUVMap'); sep=node('ShaderNodeSeparateXYZ'); L.new(uv.outputs[0],sep.inputs[0])
def m(op,a,b=None,c=None):
    n=node('ShaderNodeMath',operation=op)
    for i,x in enumerate((a,b,c)):
        if x is None: continue
        if isinstance(x,(int,float)): n.inputs[i].default_value=x
        else: L.new(x,n.inputs[i])
    return n.outputs[0]
cu,cv=.165,.108
u=m('DIVIDE',sep.outputs[0],cu); v=m('DIVIDE',sep.outputs[1],cv)
row=m('FLOOR',v); odd=m('MODULO',row,2); u2=m('ADD',u,m('MULTIPLY',odd,.5))
fu=m('FRACT',u2); fv=m('FRACT',v)
bu=m('SINE',m('MULTIPLY',fu,math.pi)); bv=m('SINE',m('MULTIPLY',fv,math.pi))
h=m('MULTIPLY',m('POWER',bu,.45),m('POWER',bv,.55))
fine=m('MULTIPLY',m('SINE',m('MULTIPLY',fu,math.pi*8)),.10); h=m('ADD',h,fine)
noise=node('ShaderNodeTexNoise'); noise.inputs['Scale'].default_value=60; L.new(uv.outputs[0],noise.inputs['Vector']); h=m('ADD',h,m('MULTIPLY',noise.outputs[0],.25))
bump=node('ShaderNodeBump'); bump.inputs['Strength'].default_value=1; bump.inputs['Distance'].default_value=.045; L.new(h,bump.inputs['Height']); L.new(bump.outputs[0],fb.inputs['Normal'])
ramp=node('ShaderNodeMapRange'); ramp.inputs[1].default_value=.2; ramp.inputs[2].default_value=1.1; ramp.inputs[3].default_value=.25; ramp.inputs[4].default_value=1.5; L.new(h,ramp.inputs[0])
mix=node('ShaderNodeVectorMath',operation='SCALE'); mix.inputs[0].default_value=(.020,.021,.026); L.new(ramp.outputs[0],mix.inputs['Scale']); L.new(mix.outputs[0],fb.inputs['Base Color'])

def mesh(name,v,f,mt,uvs=None,smooth=True,bev=0,seg=4):
    me=bpy.data.meshes.new(name); me.from_pydata(v,[],f); me.update(); o=bpy.data.objects.new(name,me); sc.collection.objects.link(o); me.materials.append(mt)
    if uvs:
        l=me.uv_layers.new(); [setattr(l.data[i],'uv',uvs[lp.vertex_index]) for i,lp in enumerate(me.loops)]
    if smooth: me.polygons.foreach_set('use_smooth',[True]*len(me.polygons))
    if bev:
        b=o.modifiers.new('b','BEVEL'); b.width=bev; b.segments=seg; b.limit_method='ANGLE'; b.angle_limit=.6; b.harden_normals=False
        o.modifiers.new('n','WEIGHTED_NORMAL')
    return o
# The path over the top and around the wrist: (y,z). Gently arched over the pod, then down.
def path(y0,y1,R,drop):
    P=[]; n=60
    for i in range(n+1):
        y=y0+(y1-y0)*i/n; P.append((y,-y*y/24))
    return P
def strip(P,w,t,mt,name,v0=0):
    v=[];uvs=[];f=[];s=v0; k=14
    prof=[(-w/2,0)]+[(-w/2+w*i/k,t*(1 if 0<i<k else .6)) for i in range(k+1)]+[(w/2,0)]
    m_=len(prof)
    for i,(y,z) in enumerate(P):
        a=P[max(0,i-1)]; b=P[min(len(P)-1,i+1)]; d=math.hypot(b[0]-a[0],b[1]-a[1]); ny,nz=-(b[1]-a[1])/d,(b[0]-a[0])/d
        if i: s+=math.hypot(y-P[i-1][0],z-P[i-1][1])
        for x,h_ in prof: v.append((x,y+ny*h_,z+nz*h_)); uvs.append((x+5,s+5))
    for i in range(len(P)-1):
        for j in range(m_-1): a=i*m_+j; f.append((a,a+1,a+m_+1,a+m_))
    return mesh(name,v,f,mt,uvs)
def arc(y,z,a0,a1,R,n=70):     # continues from a point in direction a0 (angle below horizontal), bending to a1
    P=[]; 
    for i in range(1,n+1):
        a=a0+(a1-a0)*i/n; st=R*(a1-a0)/n; y+=math.cos(a)*st; z-=math.sin(a)*st; P.append((y,z))
    return P
w=2.45; y0,y1=-1.72,1.62
top=path(y0+.50,y1,0,0)
e=top[-1]; a0=math.atan(2*e[0]/24)
over=top+arc(e[0],e[1],a0,a0+.75,.75,20)
e2=over[-1]; over+=arc(e2[0],e2[1],a0+.75,math.pi+.15,2.35)
strip(over,w,.11,fab,'over')
# The other end goes under the bar
yb=y0+.10; zb=-yb*yb/24-.42
back=[(-y,z) for y,z in ([(-yb-.5,zb+.05),(-yb-.25,zb+.02),(-yb,zb-.02)]+arc(-yb,zb-.02,.30,1.0,.8,20))]
e3=back[-1]; back+=[(-y,z) for y,z in arc(-e3[0],e3[1],1.0,math.pi+.05,2.2)]
strip(back[::-1],w,.11,fab,'back')
# Pod
def box(x0,x1,y0,y1,z0,z1): return [(x,y,z) for x in(x0,x1) for y in(y0,y1) for z in(z0,z1)],[(0,1,3,2),(4,6,7,5),(0,4,5,1),(2,3,7,6),(0,2,6,4),(1,5,7,3)]
v,f=box(-1.28,1.28,y0+.12,y1-.02,-.72,-.17); mesh('pod',v,f,dark,bev=.12)
# Crossbar: a gently arched plate with a rounded front
v=[];f=[];prof=[]
ya,yb=y0,y0+.50
for i in range(13): y=yb-(yb-ya-.10)*i/12; prof.append((y,-y*y/24+.125))
zt=prof[-1][1]
for i in range(1,11): a=math.pi/2*i/10; prof.append((ya+.10-.10*math.sin(a)-.0,zt-.14+.14*math.cos(a)))
prof+=[(ya+.02,zt-.34),(ya+.10,zt-.42),(yb,zt-.40)]
n=len(prof); X=[-1.27,1.27]
for x in X: v+=[(x,y,z) for y,z in prof]
f=[tuple(range(n)),tuple(range(2*n-1,n-1,-1))]+[(i,i+n,(i+1)%n+n,(i+1)%n) for i in range(n)]
mesh('bar',v,f,satin,bev=.02)
# Side rails: a long flat pill, seen from the side
def rail(s):
    yl,yr,hh=y0-.13,y1+.16,.235; v=[];P=[]
    for i in range(25): a=math.pi/2+math.pi*i/24; P.append((yl+hh+hh*math.cos(a),hh*math.sin(a)))
    for i in range(1,24): y=yl+hh+(yr-yl-2*hh)*i/24; P.append((y,-hh))
    for i in range(25): a=-math.pi/2+math.pi*i/24; P.append((yr-hh+hh*math.cos(a),hh*math.sin(a)))
    for i in range(1,24): y=yr-hh-(yr-yl-2*hh)*i/24; P.append((y,hh))
    P=[(y,z-y*y/24-.06) for y,z in P]; n=len(P)
    for x in(1.275*s,1.425*s): v+=[(x,y,z) for y,z in P]
    o=list(range(n)); a=tuple(o if s<0 else o[::-1]); b=tuple((i+n) for i in (o[::-1] if s<0 else o))
    f=[a,b]+[(i,(i+1)%n,(i+1)%n+n,i+n) if s>0 else (i+n,(i+1)%n+n,(i+1)%n,i) for i in o]
    mesh('rail%d'%s,v,f,steel,bev=.055,seg=6)
    # the matte spot where the finger goes
    v=[];cy=y0+.42; 
    for i in range(48): a=2*math.pi*i/48; ca,sa=math.cos(a),math.sin(a); ex=.46*math.copysign(abs(ca)**.75,ca); ez=.150*math.copysign(abs(sa)**.85,sa); y=cy+ex; v.append((1.4265*s,y,ez-y*y/24-.06))
    mesh('spot%d'%s,v,[tuple(range(48) if s>0 else range(47,-1,-1))],satin,smooth=False)
rail(1);rail(-1)
bpy.ops.object.select_all(action='DESELECT')
# Light: big soft boxes, black room
def area(loc,size,power,to=(0,0,-.3),col=(1,1,1),sy=None):
    d=bpy.data.lights.new('a','AREA'); d.energy=power; d.size=size; d.color=col
    if sy: d.shape='RECTANGLE'; d.size_y=sy
    o=bpy.data.objects.new('a',d); o.visible_camera=False; sc.collection.objects.link(o); o.location=loc; o.rotation_euler=(Vector(to)-Vector(loc)).to_track_quat('-Z','Y').to_euler()
area((-4,-3,7),3,420,sy=6)
area((7,-2,3),1.6,300,sy=6,col=(.82,.90,1))
area((5.2,8.6,-5.0),3.2,62,sy=7,to=(1.4,0,0),col=(.92,.96,1))
area((1,8,5),5,420,col=(.75,.85,1))
area((3,-9,2.5),6,120,sy=1)
wd=bpy.data.worlds.new('w'); sc.world=wd; wd.use_nodes=True; wd.node_tree.nodes['Background'].inputs[0].default_value=(.5,.6,.8,1); wd.node_tree.nodes['Background'].inputs[1].default_value=.05
cam=bpy.data.cameras.new('c'); co=bpy.data.objects.new('c',cam); sc.collection.objects.link(co); sc.camera=co
co.location=(7.2,-12.2,8.8); co.rotation_euler=(Vector((-.15,.2,-1.72))-co.location).to_track_quat('-Z','Y').to_euler(); cam.lens=90
sc.render.engine='CYCLES'; sc.cycles.samples=spp; sc.cycles.use_denoising=True
try:
    p=bpy.context.preferences.addons['cycles'].preferences; p.compute_device_type='METAL'; p.get_devices(); [setattr(d,'use',True) for d in p.devices]; sc.cycles.device='GPU'
except Exception as x: print('cpu',x)
sc.render.resolution_x=W; sc.render.resolution_y=H; sc.render.film_transparent=True; sc.render.image_settings.color_mode='RGBA'; sc.view_settings.view_transform='AgX'; sc.view_settings.look='AgX - Medium High Contrast'
sc.render.filepath=out; bpy.ops.render.render(write_still=True)
from bpy_extras.object_utils import world_to_camera_view as wc
for s in(1,-1):
    y=y0+.42; q=wc(sc,co,Vector((1.43*s,y,-y*y/24-.06))); print('SPOT',s,round(q.x,4),round(1-q.y,4))
