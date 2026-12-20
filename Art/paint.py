"""Extract the supplied portrait into a single UV sheet for fortune.py."""
from pathlib import Path
import cv2 as cv
import numpy as np
from PIL import Image

root=Path(__file__).resolve().parent
src=np.array(Image.open(root/'Reference.jpg').convert('RGB').resize((1368,1824),Image.Resampling.LANCZOS))
atlas=np.zeros((1536,1536,4),np.uint8)
red,green,blue=src.astype(float).transpose(2,0,1)
alpha=np.uint8(np.clip((45-(blue-red))*14,0,255))
def mask(poly):
    return cv.fillPoly(np.zeros_like(alpha),[np.array(poly,np.int32)],255)
def stamp(u,v,image,a=255):
    h,w=image.shape[:2]
    atlas[v:v+h,u:u+w,:3]=image
    atlas[v:v+h,u:u+w,3]=a

# Glazed cheeks, warm irises and a small three-petal forehead ornament.
yy,xx=np.indices(alpha.shape)
for s in [-1,1]:
    glow=np.exp(-((xx-684-s*151)/56)**2-((yy-807)/32)**2)[:,:,None]
    src[:]=np.clip(src+(14,-18,-12)*glow,0,255)
    cx=684+s*112
    iris=np.exp(-((xx-cx)/31)**2-((yy-759)/14)**2)[:,:,None]
    src[:]=np.clip(src+(39,20,5)*iris,0,255)
    cv.circle(src,(cx-11,720),10,(255,249,229),-1,cv.LINE_AA)
    cv.circle(src,(cx+20,749),5,(255,242,202),-1,cv.LINE_AA)
    cv.ellipse(src,(684+s*12,610),(5,10),s*48,0,360,(190,46,38),-1,cv.LINE_AA)
cv.ellipse(src,(684,598),(6,13),0,0,360,(183,24,31),-1,cv.LINE_AA)
cv.circle(src,(684,624),4,(213,135,49),-1,cv.LINE_AA)

# Keep the eyes on a separate UV island. Fill in the face beneath the moving lids.
eyes=np.zeros_like(alpha)
for side in [-1,1]:
    cv.ellipse(eyes,(684+side*117,735),(65,57),0,0,360,255,-1)
    cv.ellipse(eyes,(684+side*171,719),(29,22),0,0,360,255,-1)
eyes=cv.GaussianBlur(eyes,(11,11),2)
face=cv.inpaint(src,cv.dilate(eyes,np.ones((7,7),np.uint8)),12,cv.INPAINT_NS)
blur=cv.GaussianBlur(face,(61,61),14)
mix=cv.GaussianBlur(cv.dilate(eyes,np.ones((9,9),np.uint8)),(31,31),7)[:,:,None]/255
face=np.uint8(blur*mix+face*(1-mix))
line=[(245,150),(245,640),(302,641),(337,671),(337,772),(372,781),(372,810),(415,811),(411,772),(432,793),(449,807),(467,812),(482,812),
      (496,839),(507,855),(523,869),(547,884),(587,899),(640,911),(684,916)]
cut=mask(line+[(1368-x,y) for x,y in line[-2::-1]])
head=np.minimum(alpha,cut)[150:925,245:1123]
# The 3D velvet knots replace the original single bun, except on the flat menu icon.
sculpt=head.copy()
# Mirror the exposed right-hand loop together with the hair, keeping both gold arcs intact.
patch=mask([(245,150),(684,150),(684,273),(631,283),(600,309),(530,321),(472,339),(378,365),(342,428),(245,428)])>0
face[patch]=face[:,::-1][patch]
patch=patch[150:925,245:1123]
sculpt[patch]=head[:,::-1][patch]
stamp(0,0,face[150:925,245:1123],sculpt)
stamp(900,0,src[665:805,475:893],eyes[665:805,475:893])
braid=mask([(430,790),(479,793),(554,881),(525,919),(530,943),(525,953),(536,965),
    (537,990),(532,1005),(548,1025),(544,1048),(536,1059),(545,1070),(546,1082),(560,1094),
    (571,1121),(571,1149),(563,1140),(559,1163),(546,1180),(540,1181),(537,1159),(527,1163),
    (506,1136),(500,1113),(506,1093),(499,1084),(500,1074),(476,1058),(469,1046),(471,1028),
    (455,1021),(445,1005),(444,989),(449,979),(431,965),(425,938),(437,916),(407,896),(403,797)])
stamp(900,160,src[790:1190,400:580],np.minimum(alpha,braid)[790:1190,400:580])

# Rectify the brocade independently of the roller bars and the fingers.
warp=cv.getPerspectiveTransform(np.float32([[836,985],[989,1107],[769,1381],[618,1261]]),
                                np.float32([[0,0],[239,0],[239,439],[0,439]]))
paper=cv.warpPerspective(src,warp,(240,440)).astype(float)
v,u=np.indices((440,240))
ink=np.clip((paper[:,:,1]-55)/90,0,1)[:,:,None]
silk=np.array([182,21,32])+np.cos((u-110)*.014)[:,:,None]*[30,17,6]
silk-=np.exp(-np.minimum(v,439-v)/19)[:,:,None]*[57,15,10]
foil=np.array([251,199,99])+np.cos(v*.036+u*.014)[:,:,None]*[6,26,42]
paper=np.uint8(np.clip(silk*(1-ink)+foil*ink,0,255))
for i in [8,15]:cv.rectangle(paper,(i,i),(239-i,439-i),(248,195,103),2,cv.LINE_AA)
for y0 in [67,371]:
    for x0 in [54,186]:
        cv.ellipse(paper,(x0,y0),(21,17),0,0,360,(224,74,49),2,cv.LINE_AA)
    cv.line(paper,(55,y0+17),(185,y0+17),(224,74,49),2,cv.LINE_AA)
    cv.ellipse(paper,(120,y0+3),(22,22),0,180,360,(224,74,49),2,cv.LINE_AA)
stamp(1190,160,paper)

# Reconstruct only the jacket. Separate fabric panels are wrapped around the skirt mesh.
y,x=np.indices((280,560));y+=880;dx=x-280
sx=684-abs(dx)
flank=abs(dx)>102
sx[flank]=np.int32(581-(abs(dx[flank])-102)*.21)
sx[(y>1070)&(y<1124)]=np.maximum(sx[(y>1070)&(y<1124)],580)
robe=src[y,sx]
robe[(y>1124)&(y<1160)&(abs(dx)>110)]=src[y[(y>1124)&(y<1160)&(abs(dx)>110)],577]
stamp(0,776,robe)
# Repeat the floral borders over fine silk; keep the thread grain at a consistent scale.
rng=np.random.default_rng(22)
def textile(width,height,color):
    y,x=np.indices((height,width))
    grain=rng.normal(0,3,x.shape)+2*np.sin(2.2*x+.32*y)
    return np.clip(np.array(color)+grain[:,:,None],0,255).astype(np.uint8)
def plum(fabric,x,y,r,petal,heart):
    for a in np.arange(5)*np.pi*.4+.25:
        c=(x+int(r*.57*np.cos(a)),y+int(r*.57*np.sin(a)))
        cv.ellipse(fabric,c,(round(.51*r),round(.41*r)),np.degrees(a),0,360,petal,-1,cv.LINE_AA)
    cv.circle(fabric,(x,y),max(2,round(.23*r)),heart,-1,cv.LINE_AA)
def branch(fabric,x,y,petal):
    gold=(214,144,62)
    for points in [[(0,0),(38,-42),(74,-57),(110,-109),(137,-120)],[(38,-42),(43,-96),(26,-121)],[(74,-57),(124,-60),(162,-85)]]:
        cv.polylines(fabric,[np.int32(points)+(x,y)],False,gold,4,cv.LINE_AA)
    for dx,dy,r in [(37,-60,23),(28,-122,12),(98,-96,19),(137,-120,9),(137,-68,13),(74,-41,10)]:
        plum(fabric,x+dx,y+dy,r,petal,(255,208,95))
apron=textile(216,432,[255,227,179])
branch(apron,25,386,(186,29,46))
for i,w in [(6,10),(18,3)]:cv.rectangle(apron,(i,i),(215-i,431-i),(200,138,57),w,cv.LINE_AA)
for x in range(28,204,36):cv.ellipse(apron,(x,406),(18,14),0,180,360,(206,133,53),3,cv.LINE_AA)
stamp(12,1080,apron)
velvet=textile(600,400,[180,17,40])
for j in range(0,600,100):
    for i in range(0,400,100):
        plum(velvet,j+50,i+50,23,(194,28,44),(224,92,50))
branch(velvet,34,339,(255,212,149))
for x in range(0,601,60):
    for r in [30,21]:cv.ellipse(velvet,(x,370),(r,r),0,180,360,(239,158,70),3,cv.LINE_AA)
for y,h in [(365,4),(376,12)]:velvet[y:y+h]=textile(600,h,[255,196,93])
velvet[:,4:16]=[246,176,76]
velvet[:,22:25]=[255,219,138]
fold=np.linspace(.46,np.pi,600)
sheen=.93+.14*np.cos(14*fold)+.09*np.sin(14*fold)-.12*np.cos(28*fold+.7)**4
velvet=np.uint8(np.clip(velvet*sheen[None,:,None],0,255))
stamp(250,1080,velvet)
stamp(940,800,src[1031:1064,619:751])
Image.fromarray(atlas).save(root/'Fortune.png')
icon=Image.fromarray(np.dstack((src[150:925,245:1123],head)))
icon.resize((288,256),Image.Resampling.LANCZOS).save(root/'FortuneIcon.png')
