"""真实轮廓加粗：沿角度平分线外扩 glyf 轮廓点，写回字形。

算法与 ~/workspace/projects/ifont-preview-test/test_font.py 的实测实现一致
（同属 FreeType FT_Outline_Embolden 一类方法），预览与正式转换共用。
强度单位为 em 的千分比（permille）。样本字体安全上限约 +16~+20‰。
"""
import math


def _signed_area(pts):
    a = 0.0
    for i in range(len(pts)):
        x1, y1 = pts[i]
        x2, y2 = pts[(i + 1) % len(pts)]
        a += x1 * y2 - x2 * y1
    return a / 2.0


def embolden_coords(coords, end_pts, strength):
    """把每个轮廓点沿平分线方向外移 strength（字体单位）。"""
    pts = [(float(x), float(y)) for x, y in coords]
    out = list(pts)
    start = 0
    for end in end_pts:
        contour = pts[start:end + 1]
        n = len(contour)
        if n >= 3 and strength:
            area = _signed_area(contour)
            # glyf 外轮廓为顺时针（area<0），外法线取左法线；孔洞反之
            sign = 1.0 if area < 0 else -1.0
            for i in range(n):
                px, py = contour[i - 1]
                cx, cy = contour[i]
                nx, ny = contour[(i + 1) % n]
                normals = []
                for dx, dy in ((cx - px, cy - py), (nx - cx, ny - cy)):
                    length = math.hypot(dx, dy)
                    if length > 0:
                        normals.append((sign * -dy / length, sign * dx / length))
                if not normals:
                    continue
                bx = sum(v[0] for v in normals)
                by = sum(v[1] for v in normals)
                bl = math.hypot(bx, by)
                if bl < 1e-6:
                    continue
                cos_half = max(0.35, bl / len(normals))
                dist = min(strength / cos_half, strength * 2.5)
                out[start + i] = (cx + bx / bl * dist, cy + by / bl * dist)
        start = end + 1
    return [(round(x), round(y)) for x, y in out]


def embolden_font(font, permille, only_glyphs=None):
    """就地加粗 TTFont 的 glyf 字形。返回 (changed, skipped)。

    仅支持 glyf 轮廓；CFF 字体调用方应先检测并报错/跳过。
    复合字形会被展开为简单轮廓（坐标已含组件变换）。
    """
    if permille == 0:
        return 0, 0
    if "glyf" not in font:
        raise ValueError("embolden only supports glyf outlines")
    from fontTools.ttLib.tables._g_l_y_f import GlyphCoordinates

    upm = font["head"].unitsPerEm
    strength = permille / 1000.0 * upm
    glyf = font["glyf"]
    names = only_glyphs if only_glyphs is not None else font.getGlyphOrder()
    changed = skipped = 0
    for gname in names:
        glyph = glyf[gname]
        if glyph.numberOfContours == 0:
            skipped += 1
            continue
        try:
            coords, end_pts, flags = glyph.getCoordinates(glyf)
        except Exception:
            skipped += 1
            continue
        if len(coords) == 0:
            skipped += 1
            continue
        new_coords = embolden_coords(list(coords), list(end_pts), strength)
        if hasattr(glyph, "components"):
            del glyph.components
        glyph.numberOfContours = len(end_pts)
        glyph.endPtsOfContours = list(end_pts)
        glyph.coordinates = GlyphCoordinates(new_coords)
        glyph.flags = flags
        glyph.recalcBounds(glyf)
        changed += 1
    return changed, skipped
