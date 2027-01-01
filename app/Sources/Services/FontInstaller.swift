import Foundation
import Darwin

/// M4 一键替换：仅巨魔版（no-sandbox 权限）+ 越狱挂载目录可用。
/// 证书版沙盒内检测不到可写目标，界面只给导出指引，不假装能替换。
struct FontInstallTarget: Identifiable {
    let id: String
    let fontName: String        // PingFang.ttc
    let path: String            // 挂载目录中的目标文件
    let writable: Bool
    let currentBytes: Int
}

struct FontBackup: Identifiable {
    let id: String
    let url: URL
    let fontName: String
    let date: Date
    let bytes: Int
    let isOriginal: Bool
}

enum FontInstaller {
    static let fontNames = ["PingFang.ttc", "PingFangUI.ttc"]

    // MARK: 目标检测

    /// 候选根目录：RootHide 的 jbroot 在 /var/containers/Bundle/Application/.jbroot-*/，
    /// 字体挂载在其 mnt/ 下；另含传统 /var/jb 与系统目录（只读，仅供显示）。
    static func candidateRoots() -> [String] {
        var roots: [String] = []
        let fm = FileManager.default
        let bundleDir = "/var/containers/Bundle/Application"
        if let entries = try? fm.contentsOfDirectory(atPath: bundleDir) {
            for e in entries where e.hasPrefix(".jbroot") {
                roots.append("\(bundleDir)/\(e)")
            }
        }
        roots.append("/var/jb")
        return roots
    }

    static func detectTargets() -> [FontInstallTarget] {
        var out: [FontInstallTarget] = []
        var seen = Set<String>()
        for root in candidateRoots() {
            for sub in ["mnt/System/Library/Fonts/LanguageSupport",
                        "System/Library/Fonts/LanguageSupport"] {
                for name in fontNames {
                    let path = "\(root)/\(sub)/\(name)"
                    guard !seen.contains(path),
                          FileManager.default.fileExists(atPath: path) else { continue }
                    seen.insert(path)
                    out.append(target(path: path, name: name))
                }
            }
        }
        // 系统原目录（密封卷，只读）：列出供用户确认当前系统字体存在
        for name in fontNames {
            let path = "/System/Library/Fonts/LanguageSupport/\(name)"
            if FileManager.default.fileExists(atPath: path), !seen.contains(path) {
                out.append(target(path: path, name: name))
            }
        }
        return out
    }

    private static func target(path: String, name: String) -> FontInstallTarget {
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let bytes = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        return FontInstallTarget(id: path, fontName: name, path: path,
                                 writable: access(path, W_OK) == 0,
                                 currentBytes: bytes)
    }

    // MARK: 备份

    static var backupDir: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("FontBackups", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func listBackups() -> [FontBackup] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: backupDir,
                                                      includingPropertiesForKeys: [.fileSizeKey, .creationDateKey])
        else { return [] }
        return files.filter { $0.pathExtension == "ttc" }.compactMap { url in
            // 文件名：<yyyyMMdd-HHmmss>__<原名>__<orig|prev>.ttc
            let base = url.deletingPathExtension().lastPathComponent
            let parts = base.components(separatedBy: "__")
            guard parts.count >= 2 else { return nil }
            let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey])
            return FontBackup(id: url.path, url: url,
                              fontName: parts[1] + ".ttc",
                              date: vals?.creationDate ?? Date.distantPast,
                              bytes: vals?.fileSize ?? 0,
                              isOriginal: parts.count >= 3 && parts[2] == "orig")
        }.sorted { $0.date > $1.date }
    }

    private static func makeBackup(of target: FontInstallTarget) throws -> URL {
        let hasOriginal = listBackups().contains { $0.fontName == target.fontName && $0.isOriginal }
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        let stem = target.fontName.replacingOccurrences(of: ".ttc", with: "")
        let name = "\(fmt.string(from: Date()))__\(stem)__\(hasOriginal ? "prev" : "orig").ttc"
        let dest = backupDir.appendingPathComponent(name)
        try FileManager.default.copyItem(atPath: target.path, toPath: dest.path)
        return dest
    }

    // MARK: 安装 / 恢复

    enum InstallError: LocalizedError {
        case notTTC, notWritable, sizeMismatch
        var errorDescription: String? {
            switch self {
            case .notTTC: return "所选文件不是 TTC 字体集合，已取消替换。"
            case .notWritable: return "目标目录不可写：请先在多巴胺里挂载字体目录，并确认装的是巨魔版。"
            case .sizeMismatch: return "写入后大小校验不一致，已尝试回滚备份。"
            }
        }
    }

    /// 一键替换：先自动备份当前字体，再原子覆盖，校验失败自动回滚。
    @discardableResult
    static func install(convertedURL: URL, to target: FontInstallTarget) throws -> URL {
        guard target.writable else { throw InstallError.notWritable }
        let head = try FileHandle(forReadingFrom: convertedURL).read(upToCount: 4) ?? Data()
        guard String(data: head, encoding: .ascii) == "ttcf" else { throw InstallError.notTTC }
        let backup = try makeBackup(of: target)
        do {
            try atomicReplace(targetPath: target.path, with: convertedURL)
        } catch {
            try? atomicReplace(targetPath: target.path, with: backup)
            throw error
        }
        func fileBytes(_ path: String) -> Int {
            let attrs = try? FileManager.default.attributesOfItem(atPath: path)
            return (attrs?[.size] as? NSNumber)?.intValue ?? -1
        }
        let srcBytes = fileBytes(convertedURL.path)
        let dstBytes = fileBytes(target.path)
        if srcBytes != dstBytes {
            try? atomicReplace(targetPath: target.path, with: backup)
            throw InstallError.sizeMismatch
        }
        return backup
    }

    static func restore(backup: FontBackup, to target: FontInstallTarget) throws {
        guard target.writable else { throw InstallError.notWritable }
        _ = try makeBackup(of: target)   // 恢复前也备份当前状态，可再切回
        try atomicReplace(targetPath: target.path, with: backup.url)
    }

    private static func atomicReplace(targetPath: String, with src: URL) throws {
        let dir = (targetPath as NSString).deletingLastPathComponent
        let tmp = "\(dir)/.ifont-tmp-\(UUID().uuidString).ttc"
        try FileManager.default.copyItem(atPath: src.path, toPath: tmp)
        if rename(tmp, targetPath) != 0 {
            try? FileManager.default.removeItem(atPath: tmp)
            throw NSError(domain: "FontInstaller", code: Int(errno),
                          userInfo: [NSLocalizedDescriptionKey: "覆盖失败（errno \(errno)），原字体未改动。"])
        }
    }

    static func deleteBackup(_ backup: FontBackup) {
        try? FileManager.default.removeItem(at: backup.url)
    }

    // MARK: 注销生效

    /// 尝试调用 jbroot 内的 sbreload；找不到则返回 false，界面提示手动注销。
    static func respring() -> Bool {
        var candidates = candidateRoots().map { "\($0)/usr/bin/sbreload" }
        candidates.append("/var/jb/usr/bin/sbreload")
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            var pid: pid_t = 0
            var argv: [UnsafeMutablePointer<CChar>?] = [strdup(path), nil]
            defer { argv.forEach { free($0) } }
            if posix_spawn(&pid, path, nil, nil, &argv, nil) == 0 { return true }
        }
        return false
    }
}
