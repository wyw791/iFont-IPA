"""转换核心：源字体 -> PingFang.ttc（232 字面）。

管线思路来自原项目 worker.js（见 docs/pipeline.md），修正项：
- 大小/行距百分比归一化（原项目绝对偏移对低 UPM 字体失控）；
- 粗细真实轮廓加粗（原项目只改 usWeightClass 元数据）；
- 字重回退链真正启用（原项目 FALLBACK 定义未用）；
- 单字重时 dual/triple 用轮廓加粗生成伪中黑/伪粗体；
- TTC 表池按内容哈希去重（原项目按对象引用）；
- 输出固定命名 PingFang.ttc；
- name 表程序化生成，不复制原项目模板数据。

两套兼容层真正切换模板：iOS 9–17 用旧 PingFang 家族集（42 面，输出
PingFang.ttc），iOS 18–27 用含 UI/MO/Watch 的超集（232 面，输出
PingFangUI.ttc）。原项目兼容层只改日志不换模板（已核实 worker.js）。
旧集面清单为推断、iOS 27 真机效果未验证（卡点，见 README）。
用户设备 iPhone 13 Pro Max / iOS 16.2 默认走 iOS 9–17 层。
"""
import copy
import hashlib
import io
import struct

from fontTools.ttLib import TTFont, TTCollection

from .embolden import embolden_font
from .templates import COMPAT_LAYERS, build_name_table_bytes, templates_for_compat

WEIGHT_KW = [
    ("ultralight", "ultralight"), ("extralight", "ultralight"),
    ("thin", "thin"), ("light", "light"),
    ("semibold", "semibold"), ("demibold", "semibold"),
    ("medium", "medium"), ("bold", "bold"),
    ("heavy", "heavy"), ("extrabold", "heavy"), ("black", "heavy"),
    ("regular", "regular"), ("default", "regular"),
]
FALLBACK = {
    "ultralight": ["thin", "light", "regular"],
    "thin": ["ultralight", "light", "regular"],
    "light": ["thin", "regular", "ultralight"],
    "regular": ["medium", "light", "thin"],
    "medium": ["regular", "semibold", "light"],
    "semibold": ["bold", "medium", "heavy", "regular"],
    "bold": ["semibold", "heavy", "medium", "regular"],
    "heavy": ["bold", "semibold", "medium", "regular"],
}
# 单字重伪字重加粗强度（em 千分比；样本字体 +36‰ 起糊孔洞，故上限保守）
PSEUDO_MEDIUM_PERMILLE = 10
PSEUDO_BOLD_PERMILLE = 18


def classify_weight(subfamily):
    s = (subfamily or "").lower()
    for kw, cat in WEIGHT_KW:
        if kw in s:
            return cat
    return "regular"


def load_sources(path):
    """返回 {字重类别: TTFont}。TTC 跳过隐藏家族（与原项目一致）。"""
    with open(path, "rb") as f:
        magic = f.read(4)
    fonts = list(TTCollection(path).fonts) if magic == b"ttcf" else [TTFont(path)]

    def family_of(font):
        n = font["name"].getName(1, 3, 1, 0x409) or font["name"].getName(1, 1, 0, 0)
        return n.toUnicode() if n else ""

    def subfamily_of(font):
        n = font["name"].getName(2, 3, 1, 0x409) or font["name"].getName(2, 1, 0, 0)
        return n.toUnicode() if n else "Regular"

    has_public = any(not family_of(f).startswith(".") for f in fonts)
    sources = {}
    for font in fonts:
        if has_public and family_of(font).startswith("."):
            continue
        cat = classify_weight(subfamily_of(font))
        sources.setdefault(cat, font)
    if not sources:
        raise ValueError("no usable source font found")
    return sources


def pick_source(sources, target_subfamily, mode):
    """字重映射 + 回退链。返回 (源类别, TTFont)。"""
    target = classify_weight(target_subfamily)
    if mode == "single":
        mapped = "regular"
    elif mode == "dual":
        mapped = "medium" if target in ("medium", "semibold", "bold", "heavy") else "regular"
    elif mode == "triple":
        if target in ("medium", "semibold", "bold", "heavy"):
            mapped = "bold"
        elif target in ("ultralight", "thin", "light"):
            mapped = "light"
        else:
            mapped = "regular"
    else:
        raise ValueError(f"unknown mode: {mode}")
    for cat in [mapped] + FALLBACK.get(mapped, []):
        if cat in sources:
            return cat, sources[cat]
    cat = next(iter(sources))
    return cat, sources[cat]


def prepare_variant(base_font, size_pct=0.0, line_pct=0.0, embolden_permille=0):
    """深拷贝并应用百分比大小/行距/真实加粗，返回新 TTFont。

    size_pct: +10 表示字形放大 10%（unitsPerEm /= 1.10）。
    line_pct: +10 表示行高放大 10%（typo/hhea/win 度量同比例）。
    """
    if not -30 <= size_pct <= 30:
        raise ValueError("size_pct out of range [-30, 30]")
    if not -50 <= line_pct <= 100:
        raise ValueError("line_pct out of range [-50, 100]")
    font = copy.deepcopy(base_font)
    for tag in ("STAT", "DSIG"):
        if tag in font:
            del font[tag]
    if embolden_permille:
        embolden_font(font, embolden_permille)
    if size_pct:
        upm = font["head"].unitsPerEm
        font["head"].unitsPerEm = max(16, round(upm / (1 + size_pct / 100.0)))
    if line_pct:
        k = 1 + line_pct / 100.0
        os2 = font["OS/2"]
        os2.sTypoAscender = round(os2.sTypoAscender * k)
        os2.sTypoDescender = round(os2.sTypoDescender * k)
        os2.sTypoLineGap = round(os2.sTypoLineGap * k)
        os2.usWinAscent = round(os2.usWinAscent * k)
        os2.usWinDescent = round(os2.usWinDescent * k)
        hhea = font["hhea"]
        hhea.ascent = round(hhea.ascent * k)
        hhea.descent = round(hhea.descent * k)
        hhea.lineGap = round(hhea.lineGap * k)
    font["head"].checkSumAdjustment = 0
    return font


def _serialize_tables(font):
    """序列化为 SFNT 并切出各表字节。返回 (sfVersion, {tag: bytes})。"""
    buf = io.BytesIO()
    font.save(buf)
    data = buf.getvalue()
    sf_version = struct.unpack(">I", data[:4])[0]
    num_tables = struct.unpack(">H", data[4:6])[0]
    tables = {}
    for i in range(num_tables):
        rec = 12 + i * 16
        tag = data[rec:rec + 4].decode("latin-1")
        offset, length = struct.unpack(">II", data[rec + 8:rec + 16])
        tables[tag] = data[offset:offset + length]
    return sf_version, tables


def _patch_os2(data, weight_class, fs_type=4):
    b = bytearray(data)
    struct.pack_into(">H", b, 4, max(1, min(1000, weight_class)))
    struct.pack_into(">H", b, 8, fs_type)
    # fsSelection BOLD 位与字重保持一致（原项目未改，待真机验证）
    fs_sel = struct.unpack(">H", b[62:64])[0]
    if weight_class >= 600:
        fs_sel |= 0x20
    else:
        fs_sel &= ~0x20
    struct.pack_into(">H", b, 62, fs_sel)
    return bytes(b)


def _checksum(data):
    pad = (4 - len(data) % 4) % 4
    padded = data + b"\x00" * pad
    total = 0
    for i in range(0, len(padded), 4):
        total = (total + struct.unpack(">I", padded[i:i + 4])[0]) & 0xFFFFFFFF
    return total


def _align4(n):
    return (n + 3) & ~3


def build_ttc(faces):
    """faces: [(sfVersion, [(tag, bytes), ...]), ...] -> TTC bytes。

    表池按内容哈希去重（修正原项目按对象引用去重）。
    """
    pool = []
    pool_index = {}

    def pool_idx(data):
        key = hashlib.sha1(data).hexdigest()
        if key not in pool_index:
            pool_index[key] = len(pool)
            pool.append(data)
        return pool_index[key]

    face_refs = []
    for sf_version, tables in faces:
        refs = sorted(
            ((tag, pool_idx(data), len(data)) for tag, data in tables),
            key=lambda x: x[0])
        face_refs.append((sf_version, refs))

    num_faces = len(faces)
    offset = 12 + 4 * num_faces
    dir_offsets = []
    for _, refs in face_refs:
        dir_offsets.append(offset)
        offset += 12 + 16 * len(refs)
    offset = _align4(offset)
    pool_offsets = []
    for data in pool:
        pool_offsets.append(offset)
        offset += _align4(len(data))

    out = bytearray(offset)
    out[0:4] = b"ttcf"
    struct.pack_into(">HHI", out, 4, 2, 0, num_faces)
    for i, dir_off in enumerate(dir_offsets):
        struct.pack_into(">I", out, 12 + i * 4, dir_off)
    checksums = [_checksum(d) for d in pool]
    for (sf_version, refs), dir_off in zip(face_refs, dir_offsets):
        nt = len(refs)
        p2, lg = 1, 0
        while p2 * 2 <= nt:
            p2 *= 2
            lg += 1
        struct.pack_into(">IHHHH", out, dir_off, sf_version, nt,
                         p2 * 16, lg, nt * 16 - p2 * 16)
        for ti, (tag, idx, length) in enumerate(refs):
            rec = dir_off + 12 + ti * 16
            out[rec:rec + 4] = tag.encode("latin-1")
            struct.pack_into(">III", out, rec + 4,
                             checksums[idx], pool_offsets[idx], length)
    for data, pool_off in zip(pool, pool_offsets):
        out[pool_off:pool_off + len(data)] = data
    return bytes(out)


def convert(path, mode="dual", size_pct=0.0, line_pct=0.0,
            embolden_permille=0, compat="ios9-17"):
    """端到端转换，返回 (ttc_bytes, report dict)。"""
    if compat == "ios18+":
        compat = "ios18-27"
    if compat not in COMPAT_LAYERS:
        raise ValueError(f"unknown compat layer: {compat}")
    sources = load_sources(path)
    report = {
        "mode": mode, "compat": compat,
        "sizePct": size_pct, "linePct": line_pct,
        "emboldenPermille": embolden_permille,
        "sourceWeights": sorted(sources.keys()),
        "pseudoWeights": [],
    }
    # 单字重时为 dual/triple 生成伪字重变体
    base_cat, base_font = pick_source(sources, "Regular", "single")
    variants = {}  # 类别 -> (sfVersion, tables)

    def get_variant(cat):
        if cat in variants:
            return variants[cat]
        if cat in sources:
            font = prepare_variant(sources[cat], size_pct, line_pct,
                                   embolden_permille)
        elif cat == "medium":
            font = prepare_variant(base_font, size_pct, line_pct,
                                   embolden_permille + PSEUDO_MEDIUM_PERMILLE)
            report["pseudoWeights"].append("medium")
        elif cat == "bold":
            font = prepare_variant(base_font, size_pct, line_pct,
                                   embolden_permille + PSEUDO_BOLD_PERMILLE)
            report["pseudoWeights"].append("bold")
        else:  # light 等无源类别回退到 base（变细未实现，不模拟）
            font = prepare_variant(base_font, size_pct, line_pct,
                                   embolden_permille)
        variants[cat] = _serialize_tables(font)
        return variants[cat]

    faces = []
    for tpl in templates_for_compat(compat):
        mapped_cat = {
            "single": "regular",
            "dual": "medium" if classify_weight(tpl.subfamily) in
                    ("medium", "semibold", "bold", "heavy") else "regular",
            "triple": "bold" if classify_weight(tpl.subfamily) in
                      ("medium", "semibold", "bold", "heavy")
                      else ("light" if classify_weight(tpl.subfamily) in
                            ("ultralight", "thin", "light") else "regular"),
        }[mode]
        # 有真实源走回退链；无真实源且可生成伪字重则生成
        if mapped_cat in sources or mapped_cat in ("medium", "bold"):
            sf_version, tables = get_variant(mapped_cat)
        else:
            cat, _ = pick_source(sources, tpl.subfamily, mode)
            sf_version, tables = get_variant(cat)
        face_tables = []
        for tag, data in tables.items():
            if tag == "name":
                face_tables.append((tag, build_name_table_bytes(tpl)))
            elif tag == "OS/2":
                face_tables.append((tag, _patch_os2(data, tpl.weight_class,
                                                    tpl.fs_type)))
            else:
                face_tables.append((tag, data))
        if "name" not in tables:
            face_tables.append(("name", build_name_table_bytes(tpl)))
        faces.append((sf_version, face_tables))

    ttc = build_ttc(faces)
    report["faceCount"] = len(faces)
    report["outputName"] = COMPAT_LAYERS[compat]["output_name"]
    report["outputBytes"] = len(ttc)
    return ttc, report
