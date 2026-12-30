# iFont IPA

把 TTF / OTF / TTC 字体转换成 iOS 系统字体格式（PingFang TTC）的 iOS 软件，
支持巨魔（TrollStore）与证书签名两种安装方式。

目标设备：iPhone 13 Pro Max / iOS 16.2 / Dopamine RootHide；
同时支持 iOS 18–27（含 27）兼容层导出。部署目标 iOS 16.0。

## 功能状态

已验证（Python 原型核心，样本字体端到端）：

- 字体信息解析、缺字检测（GB2312 覆盖率）
- 两套兼容层真正切换模板：
  - iOS 9–17：42 面（PingFang/.PingFang SC/TC/HK），输出 `PingFang.ttc`
  - iOS 18–27：232 面（含 UI/MO/Watch 家族），输出 `PingFangUI.ttc`
  - 按系统版本自动选择，也可手动切换导出
- 字重映射 single/dual/triple（含回退链；单字重生成伪中黑/伪粗体）
- 大小/行距百分比调整、真实轮廓加粗（预览与转换共用管线）
- 产物经 fontTools 校验（面数/名称/字重/字形数/cmap）并渲染预览图

未验证 / 待做：

- SwiftUI 界面仅脚手架（定稿布局 + 6 套主题），功能接线为 TODO；
  本机无 Xcode，未编译验证
- 转换核心尚未移植 Swift（`FontEngine` 为接口占位）
- 程序化生成的 name 表、旧兼容层 42 面清单、fsSelection 改动
  均未真机验证；iOS 27 实际替换效果未验证
- GitHub Actions workflow 未在真实仓库跑过

## 安装方式

- **巨魔版**（iOS 16.2 可用 TrollStore）：带特殊 entitlements，
  目标是一键安装、备份与恢复系统字体（M4 实现）。
- **证书版**：未签名 IPA，用户用自己的证书签名；沙盒内转换导出。
  **iOS 27 无巨魔场景走证书版**：转换导出 `PingFangUI.ttc` 后，
  用 Facet（huami1314/Facet）替换；iOS 17–26 可用 Lara。

## 构建

用户无 Mac，编译走 GitHub Actions macOS 构建机：

1. 把本工程推到 GitHub 仓库（账号待注册）。
2. Actions 自动运行 `.github/workflows/build-ipa.yml`：
   XcodeGen 生成工程 → xcodebuild 未签名构建 →
   打包 `iFont-certificate.ipa` 与 `iFont-trollstore.ipa` 两个产物。
3. 下载产物后用巨魔安装，或用自己的证书签名安装。

本地验证转换核心（需 Python 3 + fonttools + Pillow）：

```bash
cd core
python3 cli.py info <字体文件>
python3 cli.py missing <字体文件>
python3 cli.py convert <字体文件> --mode dual --compat ios9-17
python3 cli.py convert <字体文件> --mode dual --compat ios18-27
python3 validate.py PingFang.ttc preview.png
```

## 协议与来源

- 本项目基于开源项目 [huami1314/iFont](https://github.com/huami1314/iFont)
  （作者 huami1314 / @huamidev）的转换管线思路开发，
  遵循 **GPLv3**：保留原作者信息，修改后源码须公开，见 `LICENSE`。
  转换模板 `app/Templates.json`（232 个 PingFang 面模板）源自原项目
  `templates.js`，同属 GPLv3 分发。
- 原项目 `templates.js` 中的 name 表数据提取自 Apple 系统字体
  （含 “Apple Inc internal use only. Do not distribute.” 字样），
  **本工程不复制、不分发该数据**，name 表按家族/子族名称程序化生成。
  PingFang 及相关名称为 Apple 的商标/字体名称，仅用于系统字体匹配兼容。
- 用户样本字体不随工程分发；`out/` 转换产物已 gitignore。
- 转换管线分析见 `docs/pipeline.md`。
