# 原项目转换管线说明（huami1314/iFont）

> 基于只读文本分析 `worker.js`（559 行）与 `templates.js` 结构，未运行原项目 JS。
> 原项目为 GPLv3，作者 huami1314（文件头署名 @huamidev）。

## 总体思路

原项目不做字形级转换，而是**换名组装**：把用户字体的全部表原样保留，
只替换 `name` 表为 iOS 系统字体（PingFang 各家族/字重）的名称，
再改 `OS/2` 字重等元数据，组装成一个包含 232 个字面的 TTC。
iOS 按名称匹配系统字体时，就会命中用户字体的字形。

## templates.js 结构（解析结果）

- 232 条模板 = 28 个家族 × 6~9 个子族（字重）。
- 家族（nameID 1 实测）：`.PingFang UI Text/Display/Watch Text/Watch Display`
  × SC/TC/HK/MO（16 个）、`PingFang SC/TC/HK/MO`（4 个）、
  `.PingFang SC/TC/HK/MO`（4 个）、`.PingFang Watch SC/TC/HK/MO`（4 个）。
- 子族：Regular / Ultralight / Thin / Light / Medium / Semibold（28 家族都有），
  Bold / Heavy（24 家族），Default（16 家族，即 UI 家族）。
- 每条模板只有：`family`（匿名化为 SystemFont-01..28）、`subfamily`、
  `weightClass`（100~800）、`fsType`（均为 4）、`nameB64`
  （一份完整的 name 表 Base64，800~1664 字节，合计约 228KB）。
- name 表内容源自 Apple 系统字体：nameID 0 为
  “Copyright © 2015 Apple Inc.”，nameID 13 为
  “Apple Inc internal use only. Do not distribute.”，版本串带 `-compat` 后缀，
  应为作者从系统字体提取后改写。**本工程不复制这份数据**，改为按家族/子族
  程序化生成 name 表（见 `core/ifont_core/templates.py`），生成表是否被 iOS
  完全接受尚未在真机验证，是 M1 的主要卡点之一。

## worker.js 管线步骤

1. **loadSource**：解析源字体。
   - TTC：遍历子字体，按 nameID 2 子族关键词分类字重
     （ultralight/thin/light/regular/medium/semibold/bold/heavy）；
     若存在非 `.` 开头的公开家族，则跳过 `.` 开头的隐藏家族。
   - 单个 TTF/OTF：同一份表数据登记为全部 8 个字重类别。
2. **pickSource（字重映射）**：按模式把模板目标字重映射到源字重类别：
   - `single`：全部用 regular；
   - `dual`：medium/semibold/bold/heavy → medium，其余 → regular；
   - `triple`：medium 及以上 → bold，ultralight/thin/light → light，
     regular/default → regular。
   - 缺失时只回退 regular / 第一个源。文件里定义了 `FALLBACK` 回退链
     但**从未被使用**（已知问题，本工程已启用回退链）。
3. **convertOne**：对 232 条模板逐条组装字面：
   - 表集合 = 源字体全部表，删 `STAT`；
   - `name` 表替换为模板 name 表；
   - `OS/2`：usWeightClass = 模板 weightClass + weightOffset（下限 1），
     fsType = 模板 fsType；lineHeightOffset 非 0 时改
     sTypoAscender/Descender/LineGap 与 usWinAscent/Descent；
   - `hhea`：lineHeightOffset 非 0 时改 ascent/descent/lineGap；
   - `head`：sizeOffset 非 0 时 unitsPerEm = max(16, UPM - sizeOffset)，
     并清 checkSumAdjustment；
   - 其余表（glyf/cmap/hmtx/COLR 等）原样引用，不做字形处理。
   - 修改过的 OS/2/hhea/head 按缓存键去重，但缓存键用的是
     `src.tables.length`（表数量）而非源标识，不同源字体表数相同时会串数据
     （已知问题，本工程按源类别+参数做键）。
4. **buildTTC**：写 ttcf 头（版本 2.0），232 个字面目录，
   表数据进共享池去重——但去重按**对象引用**（Map 以 Uint8Array 为键），
   内容相同但对象不同的表不会合并，产物偏大（已知问题，本工程按内容哈希去重）。
   表目录按 tag 排序，checksum 按 4 字节对齐计算。
   未处理各字面 head.checkSumAdjustment 与整文件校验和的关系（TTC 下通常
   应为 0，本工程统一清零，待真机验证）。
5. **TTF 输出模式**：不套模板，只对源字重去重后逐个 buildSFNT，
   并正确回填 head.checkSumAdjustment（0xB1B0AFBA - 全表校验和）。
6. **兼容层（已核实）**：`compatLayer`（ios9 / iOS 18-27）只影响日志文案
   （worker.js:478-483），**不切换模板**，两档产物完全相同。
   公开资料显示 iOS 18+ 苹方改为 UI 变体 `PingFangUI.ttc`
   （PrivateFrameworks/FontServices 下，新增 MO 澳门字形，轮廓改 hvgl），
   旧版为 `LanguageSupport/PingFang.ttc`。原项目 232 面模板即 iOS 18+ 超集。
   本工程已真正拆分两套：iOS 9–17 用 42 面旧家族集输出 PingFang.ttc，
   iOS 18–27 用 232 面超集输出 PingFangUI.ttc，按系统版本自动选择、
   可手动切换。旧集面清单为推断，待真机提取核实。

## offsets 语义（原项目）

| 参数 | 改的表 | 语义 | 问题 |
|---|---|---|---|
| weightOffset | OS/2.usWeightClass | 绝对加减 | 只改元数据，不改字形，预览靠描边模拟 |
| sizeOffset | head.unitsPerEm -= offset | 绝对单位 | 低 UPM 字体（如样本 UPM=256）会失控 |
| lineHeightOffset | OS/2 typo/win + hhea | 绝对单位 | 同上，可变负数 |

本工程修正：大小/行距改百分比归一化；粗细改真实轮廓加粗
（预览与转换共用同一管线，见 UI 定稿文档）。

## 本工程对应实现

- `core/ifont_core/templates.py`：28 家族 × 子族模板清单（程序化生成 name 表）。
- `core/ifont_core/convert.py`：源解析、字重映射（含回退链、单字重伪字重生成）、
  百分比大小/行距、TTC 组装（内容哈希去重）。
- `core/ifont_core/embolden.py`：真实轮廓加粗（复用实测算法）。
- `core/ifont_core/fontinfo.py` / `missing.py`：字体信息与缺字检测。
