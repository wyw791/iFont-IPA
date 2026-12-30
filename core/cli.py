#!/usr/bin/env python3
"""iFont 转换核心 CLI（原型验证用）。

用法:
  python3 cli.py info <font>
  python3 cli.py missing <font> [--text 预览文本]
  python3 cli.py convert <font> --out PingFang.ttc [--mode dual]
      [--size-pct 0] [--line-pct 0] [--embolden 0] [--compat ios9-17]
"""
import argparse
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from ifont_core import check_missing, convert, font_info, load_fonts  # noqa: E402


def main():
    parser = argparse.ArgumentParser(prog="ifont-core")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p = sub.add_parser("info")
    p.add_argument("font")

    p = sub.add_parser("missing")
    p.add_argument("font")
    p.add_argument("--text", default="")

    p = sub.add_parser("convert")
    p.add_argument("font")
    p.add_argument("--out", default=None, help="默认按兼容层命名 PingFang.ttc / PingFangUI.ttc")
    p.add_argument("--mode", choices=["single", "dual", "triple"], default="dual")
    p.add_argument("--size-pct", type=float, default=0.0)
    p.add_argument("--line-pct", type=float, default=0.0)
    p.add_argument("--embolden", type=float, default=0.0,
                   help="真实加粗强度，em 千分比（样本字体安全上限约 16-20）")
    p.add_argument("--compat", choices=["ios9-17", "ios18-27", "auto"], default="ios9-17")
    p.add_argument("--ios-version", type=int, default=None, help="auto 时按大版本选择兼容层")

    args = parser.parse_args()

    if args.cmd == "info":
        print(json.dumps([font_info(f) for f in load_fonts(args.font)],
                         ensure_ascii=False, indent=2))
    elif args.cmd == "missing":
        font = load_fonts(args.font)[0]
        print(json.dumps(check_missing(font, args.text),
                         ensure_ascii=False, indent=2))
    elif args.cmd == "convert":
        compat = args.compat
        if compat == "auto":
            from ifont_core.templates import compat_for_ios_version
            compat = compat_for_ios_version(args.ios_version or 16)
        ttc, report = convert(args.font, mode=args.mode,
                              size_pct=args.size_pct, line_pct=args.line_pct,
                              embolden_permille=args.embolden,
                              compat=compat)
        args.out = args.out or report["outputName"]
        with open(args.out, "wb") as f:
            f.write(ttc)
        report["output"] = args.out
        print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
