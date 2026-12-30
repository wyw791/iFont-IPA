#!/usr/bin/env python3
"""校验转换产物 PingFang.ttc：fontTools 解析 + 关键表 + 渲染预览图。

用法: python3 validate.py <PingFang.ttc> <preview.png>
"""
import json
import sys

from fontTools.ttLib import TTCollection
from PIL import Image, ImageDraw, ImageFont

TTC_PATH, PNG_PATH = sys.argv[1], sys.argv[2]
TEST = "永国晶日目爱 春江潮水连海平"
CHARS = "永国晶日目爱我爱的小字体预览Abc123"


def name(font, nid):
    n = font["name"].getName(nid, 3, 1, 0x409)
    return n.toUnicode() if n else None


def main():
    coll = TTCollection(TTC_PATH)
    fonts = coll.fonts
    report = {"faceCount": len(fonts), "faces": []}
    # 抽查：首个 Regular、首个 Semibold、最后一个字面
    picks = []
    for i, f in enumerate(fonts):
        if name(f, 2) == "Regular" and not picks:
            picks.append(i)
        if name(f, 2) == "Semibold" and len(picks) == 1:
            picks.append(i)
    picks.append(len(fonts) - 1)
    for i in picks:
        f = fonts[i]
        cmap = f.getBestCmap()
        report["faces"].append({
            "index": i,
            "family": name(f, 1),
            "subfamily": name(f, 2),
            "postscriptName": name(f, 6),
            "usWeightClass": f["OS/2"].usWeightClass,
            "unitsPerEm": f["head"].unitsPerEm,
            "numGlyphs": f["maxp"].numGlyphs,
            "cmapSize": len(cmap),
            "missingTestChars": "".join(c for c in CHARS if ord(c) not in cmap),
            "tables": sorted(f.keys()),
        })
    # 全部字面名称完整性
    report["allFacesNamed"] = all(name(f, 1) and name(f, 2) for f in fonts)
    report["distinctFamilies"] = len({name(f, 1) for f in fonts})

    # 渲染：Regular 面 vs Semibold 面（dual 模式下为伪中黑加粗）
    img = Image.new("RGB", (1180, 330), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    try:
        label = ImageFont.load_default(size=22)
    except TypeError:
        label = ImageFont.load_default()
    y = 20
    for i in picks[:2]:
        pil = ImageFont.truetype(TTC_PATH, 64, index=i)
        draw.text((20, y + 18), f"#{i} {name(fonts[i], 2)}",
                  fill=(180, 0, 0), font=label)
        draw.text((230, y), TEST, fill=(0, 0, 0), font=pil)
        y += 120
    pil = ImageFont.truetype(TTC_PATH, 48, index=picks[0])
    draw.text((20, y + 10), "text", fill=(0, 0, 180), font=label)
    draw.text((230, y), "我爱的小字体预览 Abc123", fill=(0, 0, 0), font=pil)
    img.save(PNG_PATH)
    print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
