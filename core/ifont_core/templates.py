"""PingFang 模板清单与 name 表程序化生成。

模板清单（28 家族 × 子族/字重）来自对原项目 templates.js 的结构解析
（只读文本，未运行其 JS）。原项目的 name 表数据提取自 Apple 系统字体，
本工程不复制该数据，而是按家族/子族名称用 fontTools 生成 name 表；
生成表能否被 iOS 完全接受尚待真机验证（见 docs/pipeline.md）。
"""
from fontTools.ttLib.tables._n_a_m_e import table__n_a_m_e

# (家族 nameID1, typo 家族 nameID16, 子族集合类型)
# 子族类型: ui = 含 Default 的 9 子族; plain = 6 子族; dot = 8 子族
_FAMILIES = []
for _kind in ("UI Text", "UI Display", "UI Watch Text", "UI Watch Display"):
    for _region, _typo in (("SC", "SC"), ("TC", "TC"), ("HK", "HK"), ("MO", "TC")):
        _FAMILIES.append((f".PingFang {_kind} {_region}", f".PingFang {_typo}", "ui"))
for _region, _typo in (("SC", "SC"), ("TC", "TC"), ("HK", "HK"), ("MO", "TC")):
    _FAMILIES.append((f"PingFang {_region}", f"PingFang {_typo}", "plain"))
for _region, _typo in (("SC", "SC"), ("TC", "TC"), ("HK", "HK"), ("MO", "TC")):
    _FAMILIES.append((f".PingFang {_region}", f".PingFang {_typo}", "dot"))
for _region, _typo in (("SC", "SC"), ("TC", "TC"), ("HK", "HK"), ("MO", "TC")):
    _FAMILIES.append((f".PingFang Watch {_region}", f".PingFang {_typo}", "dot"))

_SUBFAMILIES = {
    "ui": [("Regular", 400), ("Ultralight", 100), ("Thin", 200), ("Light", 300),
           ("Medium", 500), ("Semibold", 600), ("Bold", 700), ("Heavy", 800),
           ("Default", 400)],
    "plain": [("Regular", 400), ("Ultralight", 100), ("Thin", 200), ("Light", 300),
              ("Medium", 500), ("Semibold", 600)],
    "dot": [("Regular", 400), ("Ultralight", 100), ("Thin", 200), ("Light", 300),
            ("Medium", 500), ("Semibold", 600), ("Bold", 700), ("Heavy", 800)],
}

# 中文子族名（nameID 17 简体中文记录，沿用系统字体惯例）
_SUB_ZH = {
    "Regular": "常规体", "Ultralight": "极细体", "Thin": "纤细体",
    "Light": "细体", "Medium": "中黑体", "Semibold": "中粗体",
    "Bold": "粗体", "Heavy": "特粗体", "Default": "常规体",
}


class Template:
    def __init__(self, family, typo_family, subfamily, weight_class):
        self.family = family
        self.typo_family = typo_family
        self.subfamily = subfamily
        self.weight_class = weight_class
        self.fs_type = 4

    @property
    def postscript_name(self):
        fam = self.family.replace(" ", "")
        return f"{fam}-{self.subfamily}"

    def __repr__(self):
        return f"<Template {self.family} {self.subfamily} w={self.weight_class}>"


def all_templates():
    out = []
    for family, typo, kind in _FAMILIES:
        for sub, weight in _SUBFAMILIES[kind]:
            out.append(Template(family, typo, sub, weight))
    return out


def build_name_table_bytes(tpl):
    """生成一份 name 表字节（不含 Apple 版权串）。"""
    name = table__n_a_m_e()
    name.format = 0
    name.names = []
    records = {
        1: tpl.family,
        2: tpl.subfamily,
        3: f"{tpl.family} {tpl.subfamily}; iFont-IPA rebuilt",
        4: f"{tpl.family} {tpl.subfamily}",
        5: "1.000;iFont-IPA",
        6: tpl.postscript_name,
        16: tpl.typo_family,
        17: tpl.subfamily,
    }
    for nid, value in records.items():
        name.setName(value, nid, 3, 1, 0x409)   # Windows en-US
        name.setName(value, nid, 0, 3, 0)       # Unicode
        name.setName(value, nid, 1, 0, 0)       # Mac Roman (ASCII 部分)
    # 简体中文 typo 子族
    name.setName(_SUB_ZH.get(tpl.subfamily, tpl.subfamily), 17, 3, 1, 0x804)
    return name.compile(None)


# ---- 兼容层模板集（真正切换，修正原项目只改日志的问题） ----
# iOS 18+：苹方改为 UI 变体 PingFangUI.ttc，新增 MO 澳门字形，
# 家族含 UI Text/Display/Watch 等（原项目 232 面超集即此集）。
# iOS 9-17：LanguageSupport/PingFang.ttc，仅 PingFang/.PingFang
# SC/TC/HK 家族（无 UI、无 MO）。旧集面清单为推断，待真机提取模板核实。
LEGACY_FAMILIES = [
    ("PingFang SC", "PingFang SC", "plain"),
    ("PingFang TC", "PingFang TC", "plain"),
    ("PingFang HK", "PingFang HK", "plain"),
    (".PingFang SC", ".PingFang SC", "dot"),
    (".PingFang TC", ".PingFang TC", "dot"),
    (".PingFang HK", ".PingFang HK", "dot"),
]

COMPAT_LAYERS = {
    "ios9-17": {"output_name": "PingFang.ttc", "families": LEGACY_FAMILIES},
    "ios18-27": {"output_name": "PingFangUI.ttc", "families": _FAMILIES},
}


def templates_for_compat(compat):
    if compat not in COMPAT_LAYERS:
        raise ValueError(f"unknown compat layer: {compat}")
    out = []
    for family, typo, kind in COMPAT_LAYERS[compat]["families"]:
        for sub, weight in _SUBFAMILIES[kind]:
            out.append(Template(family, typo, sub, weight))
    return out


def compat_for_ios_version(major):
    """按系统大版本自动选择兼容层。"""
    return "ios18-27" if int(major) >= 18 else "ios9-17"
