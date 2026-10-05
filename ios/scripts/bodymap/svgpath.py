"""Minimal SVG path-data reader/writer for the body map tooling (stdlib only).

parse(d) returns absolute segments: ('M', x, y), ('L', x, y), ('C', x1, y1, x2, y2, x, y), ('Z',).
H/V/S/Q/T and relative commands are normalised; elliptical arcs become cubic Béziers.
"""
import math
import re

_NUM = re.compile(r'[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?')
_CMDS = 'MmLlHhVvCcSsQqTtAaZz'


class _Reader:
    def __init__(self, d):
        self.d, self.i = d, 0

    def skip(self):
        while self.i < len(self.d) and self.d[self.i] in ' \t\r\n,':
            self.i += 1

    def done(self):
        self.skip()
        return self.i >= len(self.d)

    def peek_cmd(self):
        self.skip()
        return self.i < len(self.d) and self.d[self.i] in _CMDS

    def cmd(self):
        self.skip()
        c = self.d[self.i]
        self.i += 1
        return c

    def num(self):
        self.skip()
        m = _NUM.match(self.d, self.i)
        if not m:
            raise ValueError(f'number expected at {self.i}: {self.d[self.i:self.i + 20]!r}')
        self.i = m.end()
        return float(m.group())

    def flag(self):
        self.skip()
        c = self.d[self.i]
        if c not in '01':
            raise ValueError(f'arc flag expected at {self.i}')
        self.i += 1
        return c == '1'


def _arc_to_cubics(x1, y1, rx, ry, phi_deg, large, sweep, x2, y2):
    """SVG 1.1 F.6 endpoint → centre parameterisation, then ≤ 90° cubic pieces."""
    if (x1, y1) == (x2, y2):
        return []
    rx, ry = abs(rx), abs(ry)
    if rx == 0 or ry == 0:
        return [('L', x2, y2)]
    phi = math.radians(phi_deg % 360)
    cp, sp = math.cos(phi), math.sin(phi)
    dx, dy = (x1 - x2) / 2, (y1 - y2) / 2
    x1p, y1p = cp * dx + sp * dy, -sp * dx + cp * dy
    lam = (x1p / rx) ** 2 + (y1p / ry) ** 2
    if lam > 1:
        s = math.sqrt(lam)
        rx, ry = rx * s, ry * s
    num = rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p
    den = rx * rx * y1p * y1p + ry * ry * x1p * x1p
    coef = math.sqrt(max(0.0, num / den)) if den else 0.0
    if large == sweep:
        coef = -coef
    cxp, cyp = coef * rx * y1p / ry, -coef * ry * x1p / rx
    cx = cp * cxp - sp * cyp + (x1 + x2) / 2
    cy = sp * cxp + cp * cyp + (y1 + y2) / 2

    def angle(ux, uy, vx, vy):
        a = math.atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        return a

    t1 = angle(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry)
    dt = angle((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry)
    if not sweep and dt > 0:
        dt -= 2 * math.pi
    elif sweep and dt < 0:
        dt += 2 * math.pi
    n = max(1, math.ceil(abs(dt) / (math.pi / 2) - 1e-9))
    step = dt / n
    k = 4 / 3 * math.tan(step / 4)
    out = []

    def pt(t):
        x, y = rx * math.cos(t), ry * math.sin(t)
        return cp * x - sp * y + cx, sp * x + cp * y + cy

    def deriv(t):
        x, y = -rx * math.sin(t), ry * math.cos(t)
        return cp * x - sp * y, sp * x + cp * y

    t = t1
    for i in range(n):
        p0, p3 = pt(t), pt(t + step)
        d0, d3 = deriv(t), deriv(t + step)
        if i == n - 1:
            p3 = (x2, y2)
        out.append(('C', p0[0] + k * d0[0], p0[1] + k * d0[1], p3[0] - k * d3[0], p3[1] - k * d3[1], p3[0], p3[1]))
        t += step
    return out


def parse(d):
    r = _Reader(d)
    segs = []
    cx = cy = sx = sy = 0.0
    last_ctrl = None  # (cmd kind, x, y) for S/T reflection
    cmd = None
    while not r.done():
        if r.peek_cmd():
            cmd = r.cmd()
        elif cmd is None:
            raise ValueError('path must start with a command')
        rel = cmd.islower()
        c = cmd.upper()
        ox, oy = (cx, cy) if rel else (0.0, 0.0)
        if c == 'Z':
            segs.append(('Z',))
            cx, cy = sx, sy
            last_ctrl = None
            # A command letter must follow Z; guard against implicit repeats.
            cmd = None
            continue
        if c == 'M':
            x, y = r.num() + ox, r.num() + oy
            segs.append(('M', x, y))
            cx, cy, sx, sy = x, y, x, y
            cmd = 'l' if rel else 'L'  # implicit lineto after moveto
            last_ctrl = None
        elif c == 'L':
            x, y = r.num() + ox, r.num() + oy
            segs.append(('L', x, y))
            cx, cy = x, y
            last_ctrl = None
        elif c == 'H':
            x = r.num() + ox
            segs.append(('L', x, cy))
            cx = x
            last_ctrl = None
        elif c == 'V':
            y = r.num() + (cy if rel else 0.0)
            segs.append(('L', cx, y))
            cy = y
            last_ctrl = None
        elif c == 'C':
            x1, y1 = r.num() + ox, r.num() + oy
            x2, y2 = r.num() + ox, r.num() + oy
            x, y = r.num() + ox, r.num() + oy
            segs.append(('C', x1, y1, x2, y2, x, y))
            last_ctrl = ('C', x2, y2)
            cx, cy = x, y
        elif c == 'S':
            if last_ctrl and last_ctrl[0] == 'C':
                x1, y1 = 2 * cx - last_ctrl[1], 2 * cy - last_ctrl[2]
            else:
                x1, y1 = cx, cy
            x2, y2 = r.num() + ox, r.num() + oy
            x, y = r.num() + ox, r.num() + oy
            segs.append(('C', x1, y1, x2, y2, x, y))
            last_ctrl = ('C', x2, y2)
            cx, cy = x, y
        elif c in 'QT':
            if c == 'Q':
                qx, qy = r.num() + ox, r.num() + oy
            elif last_ctrl and last_ctrl[0] == 'Q':
                qx, qy = 2 * cx - last_ctrl[1], 2 * cy - last_ctrl[2]
            else:
                qx, qy = cx, cy
            x, y = r.num() + ox, r.num() + oy
            segs.append(('C', cx + 2 / 3 * (qx - cx), cy + 2 / 3 * (qy - cy),
                         x + 2 / 3 * (qx - x), y + 2 / 3 * (qy - y), x, y))
            last_ctrl = ('Q', qx, qy)
            cx, cy = x, y
        elif c == 'A':
            rx, ry, rot = r.num(), r.num(), r.num()
            large, sweep = r.flag(), r.flag()
            x, y = r.num() + ox, r.num() + oy
            segs.extend(_arc_to_cubics(cx, cy, rx, ry, rot, large, sweep, x, y))
            cx, cy = x, y
            last_ctrl = None
    return segs


def transform(segs, fn):
    """Applies fn(x, y) -> (x, y) to every point."""
    out = []
    for s in segs:
        if s[0] == 'Z':
            out.append(s)
            continue
        pts = [fn(s[i], s[i + 1]) for i in range(1, len(s), 2)]
        out.append((s[0], *[v for p in pts for v in p]))
    return out


def bbox(segs):
    xs = [s[i] for s in segs if s[0] != 'Z' for i in range(1, len(s), 2)]
    ys = [s[i] for s in segs if s[0] != 'Z' for i in range(2, len(s), 2)]
    return min(xs), min(ys), max(xs), max(ys)


def subpaths(segs):
    """Splits at every moveto."""
    out = []
    for s in segs:
        if s[0] == 'M' or not out:
            out.append([])
        out[-1].append(s)
    return out


def flatten(segs, steps=8):
    """Polyline points (cubics sampled at `steps` points)."""
    pts = []
    cur = (0.0, 0.0)
    for s in segs:
        if s[0] in 'ML':
            cur = (s[1], s[2])
            pts.append(cur)
        elif s[0] == 'C':
            x0, y0 = cur
            for i in range(1, steps + 1):
                t = i / steps
                mt = 1 - t
                x = mt ** 3 * x0 + 3 * mt * mt * t * s[1] + 3 * mt * t * t * s[3] + t ** 3 * s[5]
                y = mt ** 3 * y0 + 3 * mt * mt * t * s[2] + 3 * mt * t * t * s[4] + t ** 3 * s[6]
                pts.append((x, y))
            cur = (s[5], s[6])
    return pts


def contains(poly, x, y):
    """Even-odd point-in-polygon."""
    inside = False
    n = len(poly)
    for i in range(n):
        x1, y1 = poly[i]
        x2, y2 = poly[(i + 1) % n]
        if (y1 > y) != (y2 > y) and x < (x2 - x1) * (y - y1) / (y2 - y1) + x1:
            inside = not inside
    return inside


def area(poly):
    n = len(poly)
    return abs(sum(poly[i][0] * poly[(i + 1) % n][1] - poly[(i + 1) % n][0] * poly[i][1] for i in range(n))) / 2


def drop_holes(segs):
    """Keeps only outer contours: a subpath lying inside a larger one is a hole."""
    subs = subpaths(segs)
    polys = [flatten(s) for s in subs]
    keep = []
    for i, p in enumerate(polys):
        x, y = p[0]
        hole = any(j != i and area(polys[j]) > area(p) and contains(polys[j], x, y) for j in range(len(polys)))
        if not hole:
            keep.extend(subs[i])
    return keep


def _fmt(v):
    s = f'{v:.2f}'.rstrip('0').rstrip('.')
    return '0' if s in ('-0', '') else s


def serialize(segs):
    """Absolute commands only, every command letter explicit (what the Swift parser reads)."""
    parts = []
    for s in segs:
        parts.append(s[0] if s[0] == 'Z' else s[0] + ' ' + ' '.join(_fmt(v) for v in s[1:]))
    return ' '.join(parts)
