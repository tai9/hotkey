# Cuts Baloo 2 capitals into shards and writes them as a Luau data module.
#   uv run --no-project --with fonttools --with shapely --with mapbox-earcut --with numpy \
#       python tools/cut_letters.py fonts/Baloo2.ttf letterforms.luau
import sys, random, math
import numpy as np, mapbox_earcut as earcut
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont
from fontTools.pens.recordingPen import DecomposingRecordingPen
from shapely.geometry import Polygon, LineString, Point, MultiPolygon
from shapely.ops import split, unary_union
from shapely import set_precision
font = instantiateVariableFont(TTFont(sys.argv[1]), {'wght': 800})
gs, cmap = font.getGlyphSet(), font.getBestCmap()

def outline(ch, steps=7):
    pen = DecomposingRecordingPen(gs); gs[cmap[ord(ch)]].draw(pen)
    rings, cur = [], []
    for op, a in pen.value:
        if op == 'moveTo': cur = [a[0]]
        elif op == 'lineTo': cur.append(a[0])
        elif op == 'qCurveTo':
            pts = list(a); p0 = cur[-1]
            for i in range(len(pts)-1):
                c = pts[i]
                e = pts[i+1] if i == len(pts)-2 else ((pts[i][0]+pts[i+1][0])/2, (pts[i][1]+pts[i+1][1])/2)
                n = max(2, min(steps, int(math.dist(p0, e)/22)+1))
                for k in range(1, n+1):
                    t = k/n; cur.append(tuple((1-t)**2*p0[j]+2*t*(1-t)*c[j]+t*t*e[j] for j in (0,1)))
                p0 = e
        elif op in ('closePath','endPath'): rings.append(cur)
    # Non-zero union, with counters taken out by winding.
    def area(r): return sum(r[i-1][0]*r[i][1]-r[i][0]*r[i-1][1] for i in range(len(r)))/2
    big = max(rings, key=lambda r: abs(area(r))); s = math.copysign(1, area(big))
    body = unary_union([Polygon(r).buffer(0) for r in rings if area(r)*s > 0])
    for r in rings:
        if area(r)*s < 0: body = body.difference(Polygon(r).buffer(0))
    return body

def crack(rng, box, angle, through):
    x0,y0,x1,y1 = box; R = 900; ca, sa = math.cos(angle), math.sin(angle)
    pts, n = [], 9
    for i in range(n+1):
        t = -R + 2*R*i/n + rng.uniform(-50, 50); off = rng.uniform(-38, 38)
        pts.append((through[0]+ca*t-sa*off, through[1]+sa*t+ca*off))
    return LineString(pts)

def polys(g): return [g] if g.geom_type == 'Polygon' else [p for p in getattr(g,'geoms',[]) if p.geom_type=='Polygon']

def shatter(body, seed):
    best = None
    x0,y0,x1,y1 = body.bounds; w,h = x1-x0, y1-y0
    for k in range(260):
        rng = random.Random(seed*1000+k)
        lines = [crack(rng, body.bounds, rng.uniform(-.32,.32), (x0+w*rng.uniform(.4,.6), y0+h*rng.uniform(.28,.45))),
                 crack(rng, body.bounds, rng.uniform(1.15,1.95), (x0+w*rng.uniform(.25,.75), y0+h*.75))]
        if rng.random() < .75: lines.append(crack(rng, body.bounds, rng.uniform(-.5,.5), (x0+w*.5, y0+h*rng.uniform(.6,.78))))
        low = y0+h*.36
        parts = polys(split(body, lines[0]))
        out = []
        for p in parts:
            if p.centroid.y < low: out.append(p); continue
            todo = [p]
            for l in lines[1:]: todo = [q for t in todo for q in polys(split(t, l))]
            out += todo
        areas = [p.area/body.area for p in out]
        if not 3 <= len(out) <= 6: continue
        score = min(areas)*len(out) - .12*max(areas)
        if best is None or score > best[0]: best = (score, out, lines)
    return best[1], best[2]

def ring(coords, body_edge):
    pts = [tuple(int(round(v)) for v in c) for c in coords]
    out = []
    for p in pts:
        if not out or p != out[-1]: out.append(p)
    if out[0] == out[-1]: out.pop()
    # 1 marks an edge (from this point to the next) made by a crack.
    flags = []
    for i,p in enumerate(out):
        q = out[(i+1)%len(out)]; mid = Point((p[0]+q[0])/2, (p[1]+q[1])/2)
        flags.append(0 if body_edge.distance(mid) < 2.0 else 1)
    return out, flags

def emit(poly, edge):
    poly = Polygon(poly.exterior.coords, [i.coords for i in poly.interiors]).simplify(.8)
    from shapely.geometry.polygon import orient
    poly = orient(poly, 1.0)
    rings = [ring(r.coords, edge) for r in [poly.exterior, *poly.interiors]]
    verts = np.array([p for r,_ in rings for p in r], dtype=np.float64)
    ends = np.cumsum([len(r) for r,_ in rings]).astype(np.uint32)
    tris = earcut.triangulate_float64(verts, ends).tolist()
    return rings, tris

letters, stats = {}, []
for i in range(26):
    ch = chr(65+i); body = outline(ch)
    x0,_,x1,_ = body.bounds
    cap = 0
    parts, lines = shatter(body, i+1)
    core = [p for p in polys(body.buffer(-26, join_style='mitre')) if p.area > 900]
    letters[ch] = dict(box=body.bounds, whole=[emit(p, p.boundary) for p in polys(body)], parts=[emit(p, body.boundary) for p in parts], core=[emit(p, p.boundary) for p in core])
    stats.append((ch, len(parts), [round(p.area/body.area,2) for p in parts], len(core), [round(v) for v in body.bounds]))
for s in stats: print(*s)

def lua(v): return '{'+','.join(str(x) for x in v)+'}'
def shard(e):
    rings, tris = e
    rs = ','.join('{ points = '+lua([v for p in r for v in p])+', cuts = '+lua(f)+' }' for r,f in rings)
    return '{ rings = { '+rs+' }, triangles = '+lua(tris)+' }'
with open(sys.argv[2],'w') as f:
    f.write('''-- Capitals A-Z of Baloo 2 ExtraBold, each cut into shards along jagged cracks.
-- Font units, y up. `points` is x, y, x, y...; `cuts[i]` is 1 when the edge from
-- point i to the next was made by a crack; `triangles` indexes the points from 0.
-- `whole` is the letter before it breaks; `core` is the glowing inside that
-- shows through the gaps.
export type Ring = { points: { number }, cuts: { number } }
export type Shard = { rings: { Ring }, triangles: { number } }
export type Glyph = { left: number, right: number, whole: { Shard }, shards: { Shard }, core: { Shard } }

local M: { [string]: Glyph } = {}

''')
    for ch,g in letters.items():
        f.write(f"M.{ch.lower()} = {{\n    left = {round(g['box'][0])},\n    right = {round(g['box'][2])},\n    whole = {{\n")
        for p in g['whole']: f.write('        '+shard(p)+',\n')
        f.write('    },\n    shards = {\n')
        for p in g['parts']: f.write('        '+shard(p)+',\n')
        f.write('    },\n    core = {\n')
        for p in g['core']: f.write('        '+shard(p)+',\n')
        f.write('    },\n}\n')
    f.write('\nreturn M\n')
