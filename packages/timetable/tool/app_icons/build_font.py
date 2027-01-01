"""把 icons.cjs 生成 lib/fonts/AppIcons.ttf 和 lib/src/theme/app_icons.dart。

依赖 node、fonttools、shapely。码位按 icons.cjs 里的顺序分配，新图标加在末尾。
"""
import json
import math
import re
import subprocess
from pathlib import Path

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.recordingPen import RecordingPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.svgLib.path.parser import parse_path
from shapely.affinity import scale, translate
from shapely.geometry import LineString, Point, Polygon, box
from shapely.geometry.polygon import orient
from shapely.ops import unary_union

HERE = Path(__file__).parent
ROOT = HERE.parent.parent
UPEM = 2400  # 24 格，每格 100
STROKE = 2.0
FILL_STROKE = 1.5


def subpaths(d):
    pen = RecordingPen()
    parse_path(d, pen)
    out, cur, closed = [], [], False
    for op, args in pen.value:
        if op == 'moveTo':
            if cur:
                out.append((cur, closed))
            cur, closed = [args[0]], False
        elif op == 'lineTo':
            cur.append(args[0])
        elif op in ('curveTo', 'qCurveTo'):
            p0, pts = cur[-1], args
            n = max(8, int(sum(math.dist(a, b) for a, b in zip((p0, *pts), pts)) * 6))
            for i in range(1, n + 1):
                t = i / n
                q = (p0, *pts)
                while len(q) > 1:
                    q = [((1 - t) * a[0] + t * b[0], (1 - t) * a[1] + t * b[1])
                         for a, b in zip(q, q[1:])]
                cur.append(q[0])
        elif op == 'closePath':
            closed = True
    if cur:
        out.append((cur, closed))
    return out


def line(d, width):
    shapes = []
    for pts, closed in subpaths(d):
        if closed:
            pts = [*pts, pts[0]]
        shape = LineString(pts) if len(pts) > 1 else Point(pts[0])
        if closed:  # 首尾相接处也要圆角
            shapes.append(Point(pts[0]).buffer(width / 2, 32))
        shapes.append(shape.buffer(width / 2, 32))
    return unary_union(shapes)


def solid(d):
    return unary_union([Polygon(p).buffer(0) for p, _ in subpaths(d) if len(p) > 2])


def outlined(icon):
    parts = []
    if icon.get('l'):
        parts.append(line(icon['l'], STROKE))
    if icon.get('f2'):
        parts.append(solid(icon['f2']))
    if icon.get('half'):
        parts.append(solid(icon['half']).intersection(box(0, 0, 12, 24)))
    parts += [Point(x, y).buffer(r, 32) for x, y, r in icon.get('d', [])]
    return unary_union(parts)


def filled(icon):
    shape = unary_union([solid(icon['f']), line(icon['f'], FILL_STROKE)])
    if icon.get('l2'):
        shape = shape.union(line(icon['l2'], STROKE))
    if icon.get('c'):
        shape = shape.difference(line(icon['c'], STROKE))
    return shape


def glyph(shape):
    pen = TTGlyphPen(None)
    shape = shape.simplify(.004)
    for poly in getattr(shape, 'geoms', [shape]):
        poly = orient(poly, 1)
        for ring in (poly.exterior, *poly.interiors):
            pts = [(round(x * 100), round((24 - y) * 100)) for x, y in ring.coords[:-1]]
            pen.moveTo(pts[0])
            for p in pts[1:]:
                pen.lineTo(p)
            pen.closePath()
    return pen.glyph()


def main():
    icons = json.loads(subprocess.check_output(
        ['node', '-e', "console.log(JSON.stringify(require('./icons.cjs')))"],
        cwd=HERE, encoding='utf-8'))
    shapes = {}
    for name, icon in icons.items():
        if 'flip' in icon:
            source = icons[icon['flip']]
            turn = lambda s: scale(s, 1, -1, origin=(12, 12))
            shapes[name] = turn(outlined(source))
            shapes[name + 'Fill'] = turn(filled(source))
            continue
        if icon.get('l') or icon.get('d'):
            shapes[name] = outlined(icon)
            if icon.get('f'):
                shapes[name + 'Fill'] = filled(icon)
        else:
            shapes[name] = filled(icon)

    glyphs = {'.notdef': TTGlyphPen(None).glyph()}
    cmap = {}
    for i, (name, shape) in enumerate(shapes.items()):
        assert box(0, 0, 24, 24).contains(shape), f'{name} 画出了格子'
        glyphs[name] = glyph(shape)
        cmap[0xE000 + i] = name
    fb = FontBuilder(UPEM, isTTF=True)
    fb.setupGlyphOrder(list(glyphs))
    fb.setupCharacterMap(cmap)
    fb.setupGlyf(glyphs)
    fb.setupHorizontalMetrics({n: (UPEM, getattr(g, 'xMin', 0) or 0) for n, g in glyphs.items()})
    fb.setupHorizontalHeader(ascent=UPEM, descent=0)
    fb.setupNameTable({'familyName': 'AppIcons', 'styleName': 'Regular'})
    fb.setupOS2(sTypoAscender=UPEM, sTypoDescender=0, usWinAscent=UPEM, usWinDescent=0)
    fb.setupPost()
    fb.font['head'].created = fb.font['head'].modified = 0
    fb.font.recalcTimestamp = False
    fb.save(ROOT / 'lib/fonts/AppIcons.ttf')

    rows = '\n'.join(
        f"  static const IconData {name} =\n      IconData(0x{code:x}, fontFamily: _family, fontPackage: _package);"
        for code, name in cmap.items())
    (ROOT / 'lib/src/theme/app_icons.dart').write_text(f'''// 由 tool/app_icons/build_font.py 生成，不要手改。
import 'package:flutter/widgets.dart';

/// App 自己的一套线条图标：圆头圆角、线宽一致，选中状态用同名的 Fill 款。
abstract final class AppIcons {{
  static const _family = 'AppIcons';
  static const _package = 'timetable';

{rows}
}}
''', encoding='utf-8', newline='\n')
    print(len(shapes), (ROOT / 'lib/fonts/AppIcons.ttf').stat().st_size)


if __name__ == '__main__':
    main()
