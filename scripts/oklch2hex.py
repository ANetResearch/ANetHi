# Usage (repo root): python3 -I scripts/oklch2hex.py  -- converts shadcn oklch tokens to sRGB hex
import json,math,sys
def lin2s(c):
    c=max(0,min(1,c)); return 12.92*c if c<=0.0031308 else 1.055*c**(1/2.4)-0.055
def oklch(s):
    s=s.strip()[6:-1]; alpha=None
    if '/' in s: s,a=s.split('/'); alpha=a.strip()
    p=s.split(); L=float(p[0].rstrip('%'))/(100 if p[0].endswith('%') else 1); C=float(p[1]); h=float(p[2]) if len(p)>2 else 0
    a=C*math.cos(math.radians(h)); b=C*math.sin(math.radians(h))
    l=(L+.3963377774*a+.2158037573*b)**3; m=(L-.1055613458*a-.0638541728*b)**3; s_=(L-.0894841775*a-1.291485548*b)**3
    r=4.0767416621*l-3.3077115913*m+.2309699292*s_
    g=-1.2684380046*l+2.6097574011*m-.3413193965*s_
    bb=-.0041960863*l-.7034186147*m+1.707614701*s_
    rgb=[round(lin2s(x)*255) for x in (r,g,bb)]
    return '#%02X%02X%02X'%tuple(rgb)+(f' @{alpha}' if alpha else '')
if __name__=='__main__':
    for c in ['neutral','zinc']:
        d=json.load(open(f'docs/design/visual/data/col-{c}.json'))['cssVars']
        print('##',c); 
        for k in d['light']:
            if k in('radius',):continue
            print(f"| {k} | {d['light'][k]} | {d['dark'].get(k,'')} | {oklch(d['light'][k])} | {oklch(d['dark'][k]) if k in d['dark'] else ''} |")
    print(oklch('oklch(0.97 0.01 17)'), oklch('oklch(0.58 0.22 27)'),oklch('oklch(0.488 0.243 264.376)'))
