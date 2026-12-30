"""缺字检测：按 GB2312 汉字集 + ASCII/常用标点检查覆盖率。

GB2312 汉字集用 Python 内置 codec 程序化生成（6763 个汉字），
不内嵌字表文件。缺字在系统上会回退到其他字体，转换前提前报告。
"""

_PUNCT = "，。！？；：、·…—「」『』“”‘’《》〈〉（）［］｛｝￥％＠＃＆＊＋－＝／＼｜～＾＿｀"


def gb2312_hanzi():
    chars = []
    for cp in range(0x4E00, 0xA000):
        ch = chr(cp)
        try:
            ch.encode("gb2312")
        except UnicodeEncodeError:
            continue
        chars.append(ch)
    return chars


def check_missing(font, extra_text=""):
    cmap = font.getBestCmap()
    hanzi = gb2312_hanzi()
    missing_hanzi = [c for c in hanzi if ord(c) not in cmap]
    ascii_chars = [chr(c) for c in range(0x20, 0x7F)]
    missing_ascii = [c for c in ascii_chars if ord(c) not in cmap]
    missing_punct = [c for c in _PUNCT if ord(c) not in cmap]
    result = {
        "gb2312Total": len(hanzi),
        "gb2312Covered": len(hanzi) - len(missing_hanzi),
        "gb2312CoveragePct": round(100.0 * (len(hanzi) - len(missing_hanzi)) / len(hanzi), 2),
        "missingHanziCount": len(missing_hanzi),
        "missingHanziSample": "".join(missing_hanzi[:100]),
        "missingAscii": "".join(missing_ascii),
        "missingPunct": "".join(missing_punct),
    }
    if extra_text:
        result["missingInText"] = "".join(
            sorted({c for c in extra_text if not c.isspace() and ord(c) not in cmap}))
    return result
