import SwiftUI

struct SettingsView: View {
    let theme: AppTheme
    @EnvironmentObject var themeStore: ThemeStore

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("外观主题").font(.caption.bold()).foregroundStyle(theme.muted)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())],
                              spacing: 12) {
                        ForEach(AppTheme.all) { t in
                            Button {
                                themeStore.themeID = t.id
                                themeStore.followSystem = false
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    RoundedRectangle(cornerRadius: 12)
                                        .fill(t.bg)
                                        .frame(height: 52)
                                        .overlay(
                                            VStack(alignment: .leading, spacing: 5) {
                                                Capsule().fill(t.accent).frame(width: 52, height: 7)
                                                Capsule().fill(t.surface2).frame(width: 88, height: 7)
                                                Capsule().fill(t.accent2).frame(width: 68, height: 7)
                                            }
                                            .padding(9),
                                            alignment: .topLeading)
                                    Text(t.name).font(.subheadline.bold())
                                        .foregroundStyle(theme.text)
                                    Text(t.desc).font(.caption)
                                        .foregroundStyle(theme.muted)
                                }
                                .padding(12)
                                .background(theme.surface,
                                            in: RoundedRectangle(cornerRadius: 18))
                                .overlay(RoundedRectangle(cornerRadius: 18)
                                    .stroke(themeStore.themeID == t.id && !themeStore.followSystem
                                            ? theme.accent : theme.line,
                                            lineWidth: 1.5))
                            }
                        }
                    }

                    Toggle("跟随系统外观", isOn: $themeStore.followSystem)
                        .foregroundStyle(theme.text)
                        .padding(16)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 18))

                    VStack(alignment: .leading, spacing: 8) {
                        Text("安装方式").font(.caption.bold()).foregroundStyle(theme.muted)
                        Text("巨魔 / 隐根版：一键安装、备份与恢复（iOS 16.2 可用 TrollStore）。")
                        Text("证书版：转换并导出到“文件”；iOS 27 无巨魔时导出后用 Facet 替换。")
                    }
                    .font(.footnote).foregroundStyle(theme.text)
                    .padding(16)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 18))

                    VStack(alignment: .leading, spacing: 8) {
                        Text("关于").font(.caption.bold()).foregroundStyle(theme.muted)
                        Text("iFont 版本 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0") · 作者：十九")
                        Text("iFont 合并版：字体库导入（文件/zip/文件夹）、六场景预览、双兼容层转换、AI 识字体，一个 App 完成。基于 huami1314/iFont（GPLv3，作者 huami1314 / @huamidev）开发，转换模板 Templates.json 源自原项目，保留原作者信息，修改后源码公开。")
                    }
                    .font(.footnote).foregroundStyle(theme.text)
                    .padding(16)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 18))
                }
                .padding(16)
            }
            .background(theme.bg)
            .navigationTitle("设置")
        }
    }
}
