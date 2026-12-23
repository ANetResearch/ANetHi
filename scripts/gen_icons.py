#!/usr/bin/env python3
"""Lucide -> Swift icon data generator (port of morphicons' normalize stage).

Usage:
  scripts/gen_icons.py [--lucide DIR] [--out-swift FILE] [--out-svg DIR]

DIR is an extracted `npm pack lucide-static` package (default
refs/lucide-static-pack/package; fetch with:
  cd refs/lucide-static-pack && npm pack lucide-static@1.85.0 && tar xzf lucide-static-*.tgz).
Reads icons/*.svg, lowers every primitive (path M/L/H/V/C/S/Q/T/A/Z,
circle, ellipse, rect, line, polyline, polygon) to absolute cubic Bezier subpaths
(arcs: SVG F.6, slices <= 90deg, alpha = 4/3 tan(d/4)), and writes:
  - Swift source: `LucideIcon` constants + `LucideIcon.all` lookup table
  - SVG files (Assets/icons/lucide) and Assets/Icons.xcassets imagesets (template, vector)
Lucide is ISC licensed (see THIRD-PARTY-NOTICES.md).
"""
import argparse, json, math, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# (swift name, lucide name, role) -- curated for ANet Hi. Extend freely.
ICONS = [
 # tabs / navigation
 ("hi","message-circle"),("home","house"),("memory","history"),("activity","activity"),
 ("settings","settings"),("cog","cog"),("brain","brain"),
 # capture
 ("mic","mic"),("micOff","mic-off"),("stop","square"),("audioLines","audio-lines"),
 ("screenShare","screen-share"),("monitorDot","monitor-dot"),("camera","camera"),
 ("scanText","scan-text"),("clipboardPaste","clipboard-paste"),("send","send"),("arrowUp","arrow-up"),
 # status
 ("check","check"),("x","x"),("circleCheck","circle-check"),("circleAlert","circle-alert"),
 ("triangleAlert","triangle-alert"),("loaderCircle","loader-circle"),("refreshCw","refresh-cw"),
 # content
 ("link","link"),("fileText","file-text"),("image","image"),("video","video"),
 ("zap","zap"),("bot","bot"),("network","network"),("sparkles","sparkles"),
 ("copy","copy"),("share","share"),("trash","trash-2"),("search","search"),("plus","plus"),
 # privacy
 ("shieldCheck","shield-check"),("lock","lock"),("lockOpen","lock-open"),("eye","eye"),("eyeOff","eye-off"),
 # nav arrows
 ("chevronRight","chevron-right"),("chevronLeft","chevron-left"),("chevronDown","chevron-down"),("chevronUp","chevron-up"),
 ("arrowLeft","arrow-left"),("arrowRight","arrow-right"),("ellipsis","ellipsis"),("info","info"),
 # transport / devices
 ("play","play"),("pause","pause"),("wifi","wifi"),("wifiOff","wifi-off"),("server","server"),
 ("laptop","laptop"),("smartphone","smartphone"),("qrCode","qr-code"),("user","user"),
 ("sun","sun"),("moon","moon"),("bell","bell"),("sliders","sliders-horizontal"),
 ("keyRound","key-round"),("download","download"),("upload","upload"),("clock","clock"),
 ("calendar","calendar"),("tag","tag"),("filter","list-filter"),("pin","pin"),("star","star"),
 # UX v2 note (WP1)
 ("penLine","pen-line"),("scan","scan"),("monitorPlay","monitor-play"),("clipboard","clipboard"),
 ("share2","share-2"),("circleDashed","circle-dashed"),("circleHelp","circle-help"),("loader","loader"),
 ("arrowDown","arrow-down"),("arrowUpRight","arrow-up-right"),("smile","smile"),
 # UX v3 (WP0)
 # UX v4 (WP0): spec 2.7 icon map. Names below are the frozen Swift names (LucideIcon.<name>).
 ("panelLeft","panel-left"),("panelLeftClose","panel-left-close"),("listTodo","list-todo"),
 ("checkCheck","check-check"),("inbox","inbox"),("languages","languages"),("quote","quote"),
 ("bookOpenText","book-open-text"),("externalLink","external-link"),("circleX","circle-x"),
 ("hourglass","hourglass"),("cloudOff","cloud-off"),("shieldAlert","shield-alert"),
 ("calendarDays","calendar-days"),("chartNoAxesColumn","chart-no-axes-column"),("chartLine","chart-line"),
 ("table2","table-2"),("squarePen","square-pen"),
 # ia-spec 2.3.2 and 2.5.2 (lane ia-h2): the Needs you row icon and Archive in the task menu
 ("circleDot","circle-dot"),("archive","archive"),
]

K = (4/3)*math.tan(math.pi/8)

class B:
    """cubic accumulator for one subpath"""
    def __init__(s,x,y): s.pts=[x,y]; s.cx=x; s.cy=y
    def cubic(s,x1,y1,x2,y2,x,y): s.pts+= [x1,y1,x2,y2,x,y]; s.cx,s.cy=x,y
    def line(s,x,y):
        if abs(x-s.cx)<1e-12 and abs(y-s.cy)<1e-12: return
        cx,cy=s.cx,s.cy
        s.cubic(cx+(x-cx)/3,cy+(y-cy)/3,cx+2*(x-cx)/3,cy+2*(y-cy)/3,x,y)
    def quad(s,x1,y1,x,y):
        cx,cy=s.cx,s.cy
        s.cubic(cx+2/3*(x1-cx),cy+2/3*(y1-cy),x+2/3*(x1-x),y+2/3*(y1-y),x,y)
    def arc(s,rx,ry,rot,large,sweep,x,y):
        x1,y1=s.cx,s.cy
        if abs(x-x1)<1e-12 and abs(y-y1)<1e-12: return
        rx,ry=abs(rx),abs(ry)
        if rx<1e-12 or ry<1e-12: s.line(x,y); return
        phi=math.radians(rot); cp,sp=math.cos(phi),math.sin(phi)
        hx,hy=(x1-x)/2,(y1-y)/2
        x1p=cp*hx+sp*hy; y1p=-sp*hx+cp*hy
        lam=x1p*x1p/(rx*rx)+y1p*y1p/(ry*ry)
        if lam>1: q=math.sqrt(lam); rx*=q; ry*=q
        rx2,ry2=rx*rx,ry*ry
        rad=(rx2*ry2-rx2*y1p*y1p-ry2*x1p*x1p)/(rx2*y1p*y1p+ry2*x1p*x1p)
        rad=max(rad,0)
        co=(-1 if large==sweep else 1)*math.sqrt(rad)
        cxp=co*rx*y1p/ry; cyp=-co*ry*x1p/rx
        ccx=cp*cxp-sp*cyp+(x1+x)/2; ccy=sp*cxp+cp*cyp+(y1+y)/2
        th1=math.atan2((y1p-cyp)/ry,(x1p-cxp)/rx)
        dth=math.atan2((-y1p-cyp)/ry,(-x1p-cxp)/rx)-th1
        if sweep==0 and dth>0: dth-=2*math.pi
        elif sweep==1 and dth<0: dth+=2*math.pi
        n=max(1,math.ceil(abs(dth)/(math.pi/2)-1e-9)); d=dth/n; al=4/3*math.tan(d/4)
        E=lambda t:(ccx+rx*math.cos(t)*cp-ry*math.sin(t)*sp, ccy+rx*math.cos(t)*sp+ry*math.sin(t)*cp)
        D=lambda t:(-rx*math.sin(t)*cp-ry*math.cos(t)*sp, -rx*math.sin(t)*sp+ry*math.cos(t)*cp)
        t0=th1; p0=(x1,y1)
        for i in range(1,n+1):
            t1=th1+d*i
            p1=(x,y) if i==n else E(t1)
            d0,d1=D(t0),D(t1)
            s.cubic(p0[0]+al*d0[0],p0[1]+al*d0[1],p1[0]-al*d1[0],p1[1]-al*d1[1],p1[0],p1[1])
            t0=t1; p0=p1
    def finish(s,closed):
        if closed: s.line(s.pts[0],s.pts[1])
        return (s.pts,closed) if len(s.pts)>=8 else None

TOK=re.compile(r'[MmLlHhVvCcSsQqTtAaZz]|[-+]?(?:\d*\.\d+|\d+\.?)(?:[eE][-+]?\d+)?')
ARGN=dict(M=2,L=2,H=1,V=1,C=6,S=4,Q=4,T=2,A=7,Z=0)

def parse_path(d):
    toks=TOK.findall(d); i=0; subs=[]; cur=None
    x=y=sx=sy=0.0; cmd=None; lastc=None; lastq=None
    def num():
        nonlocal i; v=float(toks[i]); i+=1; return v
    def flag():
        # arc flags are single chars and may be glued to the next number ("a1 1 0 011.5 2")
        nonlocal i
        t=toks[i]; f=int(t[0])
        if len(t)>1: toks[i]=t[1:]
        else: i+=1
        return f
    while i<len(toks):
        if re.match(r'[A-Za-z]',toks[i]): cmd=toks[i]; i+=1
        elif cmd is None: raise ValueError(d)
        up=cmd.upper(); rel=cmd.islower()
        if up=='Z':
            if cur: r=cur.finish(True); r and subs.append(r)
            cur=None; x,y=sx,sy; lastc=lastq=None; continue
        if up=='M':
            if cur: r=cur.finish(False); r and subs.append(r)
            a,b=num(),num()
            if rel: a+=x; b+=y
            x,y=sx,sy=a,b; cur=B(x,y); cmd='l' if rel else 'L'; lastc=lastq=None; continue
        if cur is None: cur=B(x,y)
        if up=='L':
            a,b=num(),num()
            if rel: a+=x;b+=y
            cur.line(a,b); x,y=a,b; lastc=lastq=None
        elif up=='H':
            a=num(); a=a+x if rel else a; cur.line(a,y); x=a; lastc=lastq=None
        elif up=='V':
            b=num(); b=b+y if rel else b; cur.line(x,b); y=b; lastc=lastq=None
        elif up=='C':
            v=[num() for _ in range(6)]
            if rel: v=[v[j]+(x if j%2==0 else y) for j in range(6)]
            cur.cubic(*v); lastc=(v[2],v[3]); lastq=None; x,y=v[4],v[5]
        elif up=='S':
            v=[num() for _ in range(4)]
            if rel: v=[v[j]+(x if j%2==0 else y) for j in range(4)]
            c1=(2*x-lastc[0],2*y-lastc[1]) if lastc else (x,y)
            cur.cubic(c1[0],c1[1],*v); lastc=(v[0],v[1]); lastq=None; x,y=v[2],v[3]
        elif up=='Q':
            v=[num() for _ in range(4)]
            if rel: v=[v[j]+(x if j%2==0 else y) for j in range(4)]
            cur.quad(*v); lastq=(v[0],v[1]); lastc=None; x,y=v[2],v[3]
        elif up=='T':
            a,b=num(),num()
            if rel: a+=x;b+=y
            q=(2*x-lastq[0],2*y-lastq[1]) if lastq else (x,y)
            cur.quad(q[0],q[1],a,b); lastq=q; lastc=None; x,y=a,b
        elif up=='A':
            rx,ry,rot=num(),num(),num(); lg=flag(); sw=flag(); a,b=num(),num()
            if rel: a+=x;b+=y
            cur.arc(rx,ry,rot,lg,sw,a,b); x,y=a,b; lastc=lastq=None
    if cur: r=cur.finish(False); r and subs.append(r)
    return subs

def ellipse(cx,cy,rx,ry):
    kx,ky=K*rx,K*ry; b=B(cx+rx,cy)
    b.cubic(cx+rx,cy+ky,cx+kx,cy+ry,cx,cy+ry); b.cubic(cx-kx,cy+ry,cx-rx,cy+ky,cx-rx,cy)
    b.cubic(cx-rx,cy-ky,cx-kx,cy-ry,cx,cy-ry); b.cubic(cx+kx,cy-ry,cx+rx,cy-ky,cx+rx,cy)
    return b.finish(True)

def rect(a):
    f=lambda k,dflt=0.0: float(a.get(k,dflt))
    x,y,w,h=f('x'),f('y'),f('width'),f('height')
    rx=float(a['rx']) if 'rx' in a else (float(a['ry']) if 'ry' in a else 0.0)
    ry=float(a['ry']) if 'ry' in a else rx
    rx=min(max(rx,0),w/2); ry=min(max(ry,0),h/2)
    if rx<1e-12 or ry<1e-12:
        b=B(x,y); [b.line(*p) for p in ((x+w,y),(x+w,y+h),(x,y+h))]; return b.finish(True)
    xa,xb,xr,ya,yb,yd=x+rx,x+w-rx,x+w,y+ry,y+h-ry,y+h; kx,ky=K*rx,K*ry
    b=B(xa,y); b.line(xb,y); b.cubic(xb+kx,y,xr,ya-ky,xr,ya); b.line(xr,yb)
    b.cubic(xr,yb+ky,xb+kx,yd,xb,yd); b.line(xa,yd); b.cubic(xa-kx,yd,x,yb+ky,x,yb)
    b.line(x,ya); b.cubic(x,ya-ky,xa-kx,y,xa,y); return b.finish(True)

def poly(s,closed):
    n=[float(v) for v in re.split(r'[\s,]+',s.strip())]
    b=B(n[0],n[1]); [b.line(n[i],n[i+1]) for i in range(2,len(n)-1,2)]; return b.finish(closed)

def lower(node):
    out=[]
    for tag,a in node:
        if tag=='path': out+=parse_path(a['d'])
        elif tag=='line':
            b=B(float(a['x1']),float(a['y1'])); b.line(float(a['x2']),float(a['y2'])); out.append(b.finish(False))
        elif tag=='circle': out.append(ellipse(float(a['cx']),float(a['cy']),float(a['r']),float(a['r'])))
        elif tag=='ellipse': out.append(ellipse(float(a['cx']),float(a['cy']),float(a['rx']),float(a['ry'])))
        elif tag=='rect': out.append(rect(a))
        elif tag=='polyline': out.append(poly(a['points'],False))
        elif tag=='polygon': out.append(poly(a['points'],True))
        else: raise ValueError('unsupported tag '+tag)
    return [o for o in out if o]

def fmt(v): 
    s=('%.4f'%v).rstrip('0').rstrip('.'); return '0' if s in ('-0','') else s

class SvgNodes(dict):
    """Reads icons/<name>.svg (aliases like history/home exist only as svg files)."""
    def __init__(s,d): s.d=d
    def __contains__(s,k): return os.path.exists(os.path.join(s.d,k+'.svg'))
    def __getitem__(s,k):
        t=open(os.path.join(s.d,k+'.svg')).read()
        body=t[t.index('>',t.index('<svg'))+1:]
        out=[]
        for m in re.finditer(r'<(path|circle|ellipse|rect|line|polyline|polygon)\b([^>]*?)/?>',body):
            out.append((m.group(1),dict(re.findall(r'([\w-]+)="([^"]*)"',m.group(2)))))
        return out

def main():
    ap=argparse.ArgumentParser()
    ap.add_argument('--lucide',default=os.path.join(ROOT,'refs/lucide-static-pack/package'))
    ap.add_argument('--out-swift',default=os.path.join(ROOT,'Packages/HiDesign/Sources/HiDesign/Icons/LucideIcons.swift'))
    ap.add_argument('--out-svg',default=os.path.join(ROOT,'Assets/icons/lucide'))
    ap.add_argument('--out-xcassets',default=os.path.join(ROOT,'Assets/Icons.xcassets'),
                    help='imageset per icon (template, preserves vector) for widgets/Control Center/Live Activities')
    a=ap.parse_args()
    nodes=SvgNodes(os.path.join(a.lucide,'icons'))
    ver=json.load(open(os.path.join(a.lucide,'package.json')))['version']
    os.makedirs(os.path.dirname(a.out_swift),exist_ok=True); os.makedirs(a.out_svg,exist_ok=True)
    os.makedirs(a.out_xcassets,exist_ok=True)
    json.dump({'info':{'author':'xcode','version':1}},open(os.path.join(a.out_xcassets,'Contents.json'),'w'))
    L=['// GENERATED by scripts/gen_icons.py from lucide-static %s (ISC). Do not edit.'%ver,
       '// Absolute cubic Bezier subpaths on a 24x24 grid: [p0, c1, c2, p1, c1, c2, p2, ...].',
       'import Foundation','','extension LucideIcon {']
    names=[]; missing=[]
    for sw,ln in ICONS:
        if ln not in nodes: missing.append(ln); continue
        subs=lower(nodes[ln])
        parts=','.join('LucideSubpath(closed: %s, pts: [%s])'%('true' if c else 'false',','.join(fmt(v) for v in p)) for p,c in subs)
        L.append('    public static let %s = LucideIcon(name: "%s", subpaths: [%s])'%(sw,ln,parts))
        names.append(sw)
        svg=open(os.path.join(a.lucide,'icons',ln+'.svg')).read()
        open(os.path.join(a.out_svg,ln+'.svg'),'w').write(svg)
        # asset-catalog variant: concrete black stroke (template mode recolors by alpha), no class/comment
        asvg=re.sub(r'<!--.*?-->\s*','',svg,flags=re.S).replace('stroke="currentColor"','stroke="#000000"')
        asvg=re.sub(r'\s+class="[^"]*"','',asvg)
        iset=os.path.join(a.out_xcassets,'lucide-%s.imageset'%ln); os.makedirs(iset,exist_ok=True)
        open(os.path.join(iset,ln+'.svg'),'w').write(asvg)
        json.dump({'images':[{'filename':ln+'.svg','idiom':'universal'}],
                   'info':{'author':'xcode','version':1},
                   'properties':{'preserves-vector-representation':True,'template-rendering-intent':'template'}},
                  open(os.path.join(iset,'Contents.json'),'w'),indent=2)
    L+=['','    public static let all: [String: LucideIcon] = [']
    L+=['        "%s": .%s,'%(n,n) for n in names]
    L+=['    ]','}','']
    open(a.out_swift,'w').write('\n'.join(L))
    print('icons: %d  missing: %s  swift: %s  svg: %s'%(len(names),missing,a.out_swift,a.out_svg))
    sys.exit(1 if missing else 0)
main()
