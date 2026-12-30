"""字体信息解析（字体库/信息页与转换前检查共用）。"""
from fontTools.ttLib import TTFont, TTCollection


def _name(font, nid):
    n = font["name"]
    for plat in ((3, 1, 0x409), (0, 3, 0), (1, 0, 0)):
        v = n.getName(nid, *plat)
        if v:
            return v.toUnicode()
    return None


def font_info(font):
    """单个 TTFont 的信息 dict。"""
    os2 = font["OS/2"] if "OS/2" in font else None
    hhea = font["hhea"] if "hhea" in font else None
    info = {
        "family": _name(font, 1),
        "subfamily": _name(font, 2),
        "fullName": _name(font, 4),
        "postscriptName": _name(font, 6),
        "unitsPerEm": font["head"].unitsPerEm,
        "usWeightClass": os2.usWeightClass if os2 else None,
        "fsSelectionBold": bool(os2.fsSelection & 0x20) if os2 else None,
        "numGlyphs": font["maxp"].numGlyphs,
        "outlineType": "glyf" if "glyf" in font else ("CFF" if "CFF " in font else "other"),
        "isVariable": "fvar" in font,
        "hasColorGlyphs": "COLR" in font,
        "tables": sorted(font.keys()),
    }
    if "fvar" in font:
        info["fvarAxes"] = [
            {"tag": a.axisTag, "min": a.minValue, "default": a.defaultValue, "max": a.maxValue}
            for a in font["fvar"].axes
        ]
    if os2 is not None:
        info["metrics"] = {
            "sTypoAscender": os2.sTypoAscender,
            "sTypoDescender": os2.sTypoDescender,
            "sTypoLineGap": os2.sTypoLineGap,
            "usWinAscent": os2.usWinAscent,
            "usWinDescent": os2.usWinDescent,
        }
    if hhea is not None:
        info.setdefault("metrics", {}).update({
            "hheaAscender": hhea.ascent,
            "hheaDescender": hhea.descent,
            "hheaLineGap": hhea.lineGap,
        })
    cmap = font.getBestCmap()
    info["cmapSize"] = len(cmap)
    return info


def load_fonts(path):
    """加载 TTF/OTF/TTC，返回 TTFont 列表。"""
    with open(path, "rb") as f:
        magic = f.read(4)
    if magic == b"ttcf":
        return list(TTCollection(path).fonts)
    return [TTFont(path)]
