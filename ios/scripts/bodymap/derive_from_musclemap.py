#!/usr/bin/env python3
"""One-off derivation of front.svg / back.svg from MuscleMap 1.6.4's male paths (MIT, Melih Colpan).

Kept for provenance and to redo the splits; day-to-day edits go straight into the SVGs, then
`python3 ios/scripts/bodymap/generate.py`. Needs Inkscape 1.4+ on PATH (boolean path operations).

    python3 ios/scripts/bodymap/derive_from_musclemap.py <MuscleMap checkout at tag 1.6.4>

Viewer's-left shapes are assigned to Eddy regions, split where MuscleMap merges muscles (gap-separated),
the pectorals are redrawn, then everything is mirrored so the figure is exactly symmetric, and the
body outline is the union of every shape grown by a few units with interior holes dropped.
"""
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import svgpath as sp  # noqa: E402

OUT = HERE


TMP = tempfile.mkdtemp(prefix='bodymap-')
_n = [0]


def _run(paths, actions, extra_style=''):
    _n[0] += 1
    src = os.path.join(TMP, f'in{_n[0]}.svg')
    out = os.path.join(TMP, f'out{_n[0]}.svg')
    body = ''.join(f'<path id="{pid}" d="{d}" style="fill:#000;{extra_style}"/>' for pid, d in paths)
    open(src, 'w').write(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2000 2000" width="2000" height="2000">{body}</svg>')
    acts = actions + f';export-filename:{out};export-plain-svg;export-do'
    subprocess.run(['inkscape', src, f'--actions={acts}'], capture_output=True)
    svg = open(out).read()
    return re.findall(r'\sd="([^"]+)"', svg)


def ink_intersect(a, b):
    r = _run([('a', a), ('b', b)], 'select-by-id:a,b;path-intersection')
    return r[0] if r else None


def ink_difference(a, b):
    """a minus b"""
    r = _run([('a', a), ('b', b)], 'select-by-id:a,b;path-difference')
    return r[0] if r else None


def ink_union(ds):
    ids = [(f'p{i}', d) for i, d in enumerate(ds)]
    r = _run(ids, 'select-by-id:' + ','.join(i for i, _ in ids) + ';path-union')
    return r[0]


def ink_dilate_union(ds, width):
    ids = [(f'p{i}', d) for i, d in enumerate(ds)]
    sel = 'select-by-id:' + ','.join(i for i, _ in ids)
    r = _run(ids, sel + ';object-stroke-to-path;select-all;selection-ungroup;select-all;path-union',
             extra_style=f'stroke:#000;stroke-width:{width};stroke-linejoin:round')
    return r


def load_musclemap(root):
    def parse(fn):
        src = open(fn).read()
        out = []
        for m in re.finditer(r'BodyPartPathData\(\s*slug:\s*\.(\w+),(.*?)\n        \)', src, re.S):
            slug, body = m.group(1), m.group(2)
            parts = {}
            for k in ('common', 'left', 'right'):
                mm = re.search(k + r':\s*\[(.*?)\]', body, re.S)
                parts[k] = re.findall(r'"([^"]+)"', mm.group(1)) if mm else []
            out.append({'slug': slug, **parts})
        return out
    base = os.path.join(root, 'Sources/MuscleMap/Data')
    return {n: parse(os.path.join(base, f'{n}Paths.swift')) for n in ('MaleFront', 'MaleBack')}


if len(sys.argv) != 2:
    sys.exit(__doc__)
data = load_musclemap(sys.argv[1])


def pieces(view):
    out = {}
    for p in data[view]:
        i = 0
        for k in ('common', 'left', 'right'):
            for d in p[k]:
                out[f"{p['slug']}-{k[0]}{i}"] = d
                i += 1
    return out


def poly(pts):
    return 'M ' + ' L '.join(f'{x} {y}' for x, y in pts) + ' Z'


def split(shape, pts, gap=4):
    """(inside, outside) of a cutter polygon, with a `gap`-wide separation line between them."""
    cutter = poly(pts)
    grown = ink_dilate_union([cutter], 2 * gap)[0]
    return ink_intersect(shape, cutter), ink_difference(shape, grown)


# ---------------------------------------------------------------- front
F = pieces('MaleFront')
front = []  # (kind, region, d) kind: muscle | part | body ; d in original coords

def add(kind, region, *keys, src=F, into=None):
    for k in keys:
        (into if into is not None else front).append((kind, region, src[k]))

# Pectoral: MuscleMap's is a rounded square; this one fans from the sternum to the armpit.
PEC = ('M 358 333 C 336 323 302 322 281 332 C 268 340 260 356 257 377 '
       'C 266 402 284 424 312 433 C 331 439 348 436 357 428 C 360 400 360 362 358 333 Z')
front.append(('muscle', 'chest', PEC))

# Deltoid: anterior head (next to the chest) vs lateral head.
delt = F['deltoids-l0']
FRONT_DELT_CUT = [(226, 290), (320, 290), (320, 420), (244, 420), (236, 370), (228, 330)]
fd, sd = split(delt, FRONT_DELT_CUT)
front.append(('muscle', 'front_delts', fd))
front.append(('muscle', 'side_delts', sd))

add('muscle', 'biceps', 'biceps-l0')
add('muscle', 'triceps', 'triceps-l0')
add('muscle', 'forearms', 'forearm-l0', 'forearm-l1', 'forearm-l2')
add('muscle', 'traps', 'trapezius-l0')
add('muscle', 'neck', 'neck-l1', 'neck-l2')
front.append(('muscle-center', 'neck', F['neck-c0']))
add('muscle', 'serratus', 'obliques-l0', 'obliques-l1', 'obliques-l2', 'obliques-l3', 'obliques-l4')
add('muscle', 'obliques', 'obliques-l5', 'obliques-l6', 'obliques-l7')
add('muscle', 'abs', 'abs-l0', 'abs-l1', 'abs-l2', 'abs-l3')

# Thigh. adductors-l0 is the iliopsoas/pectineus → adductor longus strip: top = hip flexors.
strip = F['adductors-l0']
hf, ad = split(strip, [(260, 630), (360, 630), (360, 716), (260, 740)])
front.append(('muscle', 'hip_flexors', hf))
front.append(('muscle', 'adductors', ad))
add('muscle', 'adductors', 'adductors-l2')
add('muscle', 'quads', 'adductors-l1')  # sartorius, drawn with the front thigh
# Tensor fasciae latae (abductor) = the upper lateral wedge of MuscleMap's outer quad.
quad = F['quadriceps-l0']
tfl, q = split(quad, [(200, 640), (300, 640), (300, 690), (232, 752), (200, 752)])
front.append(('muscle', 'abductors', tfl))
front.append(('muscle', 'quads', q))
add('muscle', 'quads', 'quadriceps-l1', 'quadriceps-l2')
add('muscle', 'calves', 'calves-l0', 'calves-l1')
add('part', 'tibialis', 'tibialis-l0')
add('part', 'knees', 'knees-l0', 'knees-l1')
add('body', 'ankles', 'ankles-l0', 'ankles-l1')
add('body', 'feet', 'feet-l0', 'feet-l1')
add('body', 'hands', *[f'hands-l{i}' for i in range(6)])
front.append(('body-center', 'head', ink_union([F['head-c0'], F['hair-c0']])))

# ---------------------------------------------------------------- back
B = pieces('MaleBack')
back = []
def addb(kind, region, *keys):
    add(kind, region, *keys, src=B, into=back)

bdelt = B['deltoids-l0']
sd, rd = split(bdelt, [(880, 290), (948, 290), (938, 335), (929, 375), (921, 420), (880, 420)])
back.append(('muscle', 'side_delts', sd))
back.append(('muscle', 'rear_delts', rd))
bhead = ink_union([B['head-c0'], B['hair-c0']])
back.append(('muscle', 'neck', ink_difference(B['neck-l0'], ink_dilate_union([bhead], 8)[0])))
addb('muscle', 'traps', 'trapezius-l0')
addb('muscle', 'upper_back', 'upperBack-l0', 'upperBack-l2')
addb('muscle', 'lats', 'upperBack-l1')
addb('muscle', 'triceps', 'triceps-l0', 'triceps-l1', 'triceps-l2')
addb('muscle', 'forearms', 'forearm-l0', 'forearm-l1', 'forearm-l2', 'forearm-l3')
addb('muscle', 'lower_back', 'lowerBack-l1')
addb('muscle', 'obliques', 'lowerBack-l0')
addb('muscle', 'abductors', 'gluteal-l0')
addb('muscle', 'glutes', 'gluteal-l1')
addb('muscle', 'adductors', 'adductors-l0')
addb('muscle', 'hamstrings', 'hamstring-l0', 'hamstring-l1', 'hamstring-l2', 'hamstring-l3')
addb('muscle', 'calves', 'calves-l0', 'calves-l1', 'calves-l2', 'calves-l3')
addb('body', 'ankles', 'ankles-l0')
addb('body', 'feet', 'feet-l0')
addb('body', 'hands', *[f'hands-l{i}' for i in range(6)])
back.append(('body-center', 'head', bhead))

AXIS = {'front': 364.0, 'back': 1083.4}
HALF = 365.0


def build(name, items):
    ax = AXIS[name]
    out = []
    for kind, region, d in items:
        segs = sp.transform(sp.parse(d), lambda x, y: (x - ax + HALF, y - 95))
        # Boolean ops can leave slivers; drop pieces smaller than a few units.
        segs = [s for sub in sp.subpaths(segs) if sp.area(sp.flatten(sub)) >= 120 for s in sub]
        if kind.startswith('body'):
            segs = sp.drop_holes(segs)  # the head outline has notches where MuscleMap's neck overlapped
        center = kind.endswith('-center')
        kind = kind.replace('-center', '')
        out.append((kind, region, segs))
        if not center:
            out.append((kind, region, sp.transform(segs, lambda x, y: (2 * HALF - x, y))))
    return out


views = {'front': build('front', front), 'back': build('back', back)}
SIL = float(os.environ.get('SIL', '16'))
for name, items in views.items():
    ds = [sp.serialize(s) for _, _, s in items]
    sil = ink_dilate_union(ds, SIL)
    items.insert(0, ('silhouette', 'body', sp.drop_holes(sp.parse(' '.join(sil)))))

# Shared vertical frame: both views start MARGIN below the top and use the same height.
MARGIN = 6
top = min(sp.bbox(v[0][2])[1] for v in views.values())
bottom = max(sp.bbox(v[0][2])[3] for v in views.values())
left = min(sp.bbox(v[0][2])[0] for v in views.values())
right = max(sp.bbox(v[0][2])[2] for v in views.values())
dx = MARGIN - left
width = right - left + 2 * MARGIN
height = bottom - top + 2 * MARGIN
for name in views:
    views[name] = [(k, r, sp.transform(s, lambda x, y: (x + dx, y - top + MARGIN))) for k, r, s in views[name]]
print('frame', round(width, 1), round(height, 1))


def write_svg(name, items):
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width:.0f} {height:.0f}" width="{width:.0f}" height="{height:.0f}">']
    for kind, region, s in items:
        d = sp.serialize(s)
        if kind == 'silhouette':
            out.append(f'  <path id="silhouette" fill="#e5e5ea" d="{d}"/>')
        elif kind == 'muscle':
            out.append(f'  <path data-region="{region}" fill="#8e8e93" d="{d}"/>')
        else:
            out.append(f'  <path data-part="{region}" data-kind="{kind}" fill="#d1d1d6" d="{d}"/>')
    out.append('</svg>')
    open(os.path.join(OUT, f'{name}.svg'), 'w').write('\n'.join(out) + '\n')


for name, items in views.items():
    write_svg(name, items)
print('ok', {k: len(v) for k, v in views.items()})
