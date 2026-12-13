import math
V=dict(H0=(520,240),H1=(631,272),H2=(710,361),H3=(728,479),H4=(685,579),O1=(640,668),O2=(560,742),TP=(452,795),
I1=(488,722),I2=(510,652),H5=(441,645),H6=(348,570),H7=(310,457),H8=(338,345),H9=(415,268),
T0=(470,315),T1=(590,330),T2=(612,445),T3=(525,505),T4=(415,440),R1=(578,590))
F=[("H0 H1 T1 T0","#E44A45"),("H9 H0 T0","#F0605A"),("H8 H9 T0 T4","#E5524C"),("H7 H8 T4","#D63E3B"),
("H6 H7 T4","#C1302F"),("I2 H5 H6 T4 T3","#9E2226"),("H1 H2 T2 T1","#C92D31"),("H2 H3 T2","#A92327"),
("H3 H4 R1 T2","#8A1A1F"),("H4 O1 O2 TP R1","#621015"),("T2 R1 TP I1 I2 T3","#A3232A"),("T0 T1 T2 T3 T4","#CB2C30")]
pts=lambda s:" ".join("%d,%d"%V[k] for k in s.split())
OUT=pts("H0 H1 H2 H3 H4 O1 O2 TP I1 I2 H5 H6 H7 H8 H9")
TABLE=pts("T0 T1 T2 T3 T4")

def squircle(cx=512,cy=512,a=412,n=5.0,steps=360):
    p=[]
    for i in range(steps):
        t=2*math.pi*i/steps; c,s=math.cos(t),math.sin(t)
        x=cx+a*math.copysign(abs(c)**(2/n),c); y=cy+a*math.copysign(abs(s)**(2/n),s)
        p.append(f"{x:.2f},{y:.2f}")
    return "M"+" L".join(p)+" Z"
SQ=squircle()

DEFS='''<linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#2B1D1F"/><stop offset="1" stop-color="#100A0B"/></linearGradient>
<radialGradient id="glow" cx="0.5" cy="0.5" r="0.5"><stop offset="0" stop-color="#CB2C30" stop-opacity="0.42"/><stop offset="1" stop-color="#CB2C30" stop-opacity="0"/></radialGradient>
<linearGradient id="sheen" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#FFFFFF" stop-opacity="0.38"/><stop offset="0.5" stop-color="#FFFFFF" stop-opacity="0"/></linearGradient>
<linearGradient id="deep" x1="0" y1="0" x2="1" y2="1"><stop offset="0.45" stop-color="#2A0306" stop-opacity="0"/><stop offset="1" stop-color="#2A0306" stop-opacity="0.22"/></linearGradient>
<linearGradient id="rim" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#FFFFFF" stop-opacity="0.16"/><stop offset="1" stop-color="#FFFFFF" stop-opacity="0.03"/></linearGradient>
<filter id="shadow" x="-30%" y="-30%" width="160%" height="160%"><feDropShadow dx="0" dy="22" stdDeviation="22" flood-color="#000000" flood-opacity="0.6"/></filter>'''

SMALL={"#621015":"#9A1E24","#8A1A1F":"#B0262B"}
def gem(shadow=True, lines_w=2.0, small=False):
    polys="".join(f'<polygon points="{pts(s)}" fill="{SMALL.get(c,c) if small else c}" stroke="{SMALL.get(c,c) if small else c}" stroke-width="1.5" stroke-linejoin="round"/>' for s,c in F)
    lines="".join(f'<polygon points="{pts(s)}" fill="none" stroke="#FFFFFF" stroke-opacity="0.12" stroke-width="{lines_w}" stroke-linejoin="round"/>' for s,c in F)
    g=f'<g filter="url(#shadow)">{polys}</g>' if shadow else f'<g>{polys}</g>'
    return (g+f'<polygon points="{OUT}" fill="url(#deep)"/>{lines}<polygon points="{TABLE}" fill="url(#sheen)"/>'
            f'<polygon points="{OUT}" fill="none" stroke="#FF8A80" stroke-opacity="0.3" stroke-width="{lines_w+0.5}" stroke-linejoin="round"/>')

def wrap(body): return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024"><defs>{DEFS}</defs>{body}</svg>'
T='<g transform="translate(-7,-5)">'

# 1) fertiges macOS-Icon (Squircle im Apple-Raster, 100 px Rand)
def full(lines_w=2.0, small=False):
    return wrap(f'<path d="{SQ}" fill="url(#bg)"/>'
      f'<clipPath id="sq"><path d="{SQ}"/></clipPath><g clip-path="url(#sq)">{T}<ellipse cx="520" cy="490" rx="360" ry="360" fill="url(#glow)"/></g></g>'
      f'<path d="{SQ}" fill="none" stroke="url(#rim)" stroke-width="4"/>'
      f'{T}{gem(True,lines_w,small)}</g>')
open("AppIcon.svg","w").write(full())
open("AppIcon-small.svg","w").write(full(4.0,True))   # kräftigere Kanten für 16/32 px
# 2) Ebenen für Icon Composer (macOS 26): randlos, System maskiert & fügt Glas/Schatten hinzu
open("layer-background.svg","w").write(wrap('<rect width="1024" height="1024" fill="url(#bg)"/>'
   f'{T}<ellipse cx="520" cy="490" rx="420" ry="420" fill="url(#glow)"/></g>'))
open("layer-gem.svg","w").write(wrap(f'{T}{gem(False)}</g>'))
