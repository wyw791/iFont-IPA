"""iFont IPA 转换核心（Python 原型，之后移植 Swift）。

基于 huami1314/iFont（GPLv3）的管线思路重新实现，见 docs/pipeline.md。
"""
from .convert import convert, load_sources, pick_source
from .fontinfo import font_info, load_fonts
from .missing import check_missing

__all__ = ["convert", "load_sources", "pick_source",
           "font_info", "load_fonts", "check_missing"]
__version__ = "0.1.0"
