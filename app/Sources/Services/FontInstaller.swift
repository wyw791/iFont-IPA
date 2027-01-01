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
                                 writable: isWritableFile(path),
                                 currentBytes: bytes)
    }

    /// 真实可写探测：能以 O_WRONLY 打开（不截断）才算可写，
    /// access(W_OK) 在挂载目录上可能误报。
    private static func isWritableFile(_ path: String) -> Bool {
        let fd = open(path, O_WRONLY)
        if fd >= 0 { close(fd); return true }
        return access(path, W_OK) == 0 && access((path as NSString).deletingLastPathComponent, W_OK) == 0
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

    /// 一键替换：先自动备份当前字体，再直接覆写（目录不可写时不能用临时文件），校验失败自动回滚。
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

    /// 替换内容。挂载目录常见情况：字体文件本身可写（access W_OK 通过），
    /// 但 LanguageSupport 目录不可写，无法在目录里新建临时文件，
    /// 原子覆盖（同目录 tmp + rename）会报无权限（真机实测）。
    /// 因此优先直接打开已有文件截断覆写（保留 inode/权限/挂载绑定），
    /// 失败再退回 tmp + rename；两条都失败时把 errno 与权限状态报给界面。
    private static func atomicReplace(targetPath: String, with src: URL) throws {
        var errors: [String] = []
        do {
            try overwriteInPlace(targetPath: targetPath, with: src)
            return
        } catch {
            errors.append("直接覆写：\(error.localizedDescription)")
        }
        do {
            try replaceViaTmpRename(targetPath: targetPath, with: src)
            return
        } catch {
            errors.append("临时文件覆盖：\(error.localizedDescription)")
        }
        let dir = (targetPath as NSString).deletingLastPathComponent
        let fileW = access(targetPath, W_OK) == 0 ? "可写" : "不可写"
        let dirW = access(dir, W_OK) == 0 ? "可写" : "不可写"
        throw NSError(domain: "FontInstaller", code: 1,
                      userInfo: [NSLocalizedDescriptionKey:
                        "替换失败（文件\(fileW)/目录\(dirW)）。" + errors.joined(separator: "；")])
    }

    /// 直接覆写已有文件：O_WRONLY|O_TRUNC 流式写入 + fsync + 大小校验。
    private static func overwriteInPlace(targetPath: String, with src: URL) throws {
        // 尽量清掉只读位/不可变标志（无权限时忽略，靠 open 结果判断）
        chmod(targetPath, 0o644)
        chflags(targetPath, 0)
        let srcFD = open(src.path, O_RDONLY)
        guard srcFD >= 0 else {
            throw posixError("打开源文件失败")
        }
        defer { close(srcFD) }
        var srcStat = stat()
        guard fstat(srcFD, &srcStat) == 0 else { throw posixError("读取源文件大小失败") }
        let srcSize = Int64(srcStat.st_size)

        let dstFD = open(targetPath, O_WRONLY | O_TRUNC)
        guard dstFD >= 0 else { throw posixError("打开目标字体失败") }
        var failure: Error?
        var written: Int64 = 0
        let bufSize = 1 << 20
        let buf = UnsafeMutableRawPointer.allocate(byteCount: bufSize, alignment: 4096)
        defer { buf.deallocate() }
        while failure == nil {
            let n = read(srcFD, buf, bufSize)
            if n == 0 { break }
            if n < 0 {
                if errno == EINTR { continue }
                failure = posixError("读取源文件失败")
                break
            }
            var off = 0
            while off < n {
                let w = write(dstFD, buf.advanced(by: off), n - off)
                if w < 0 {
                    if errno == EINTR { continue }
                    failure = posixError("写入目标字体失败")
                    break
                }
                off += w
            }
            written += Int64(n)
        }
        if failure == nil, ftruncate(dstFD, off_t(srcSize)) != 0 {
            failure = posixError("截断目标字体失败")
        }
        if failure == nil, fsync(dstFD) != 0, errno != EINVAL {
            failure = posixError("同步目标字体失败")
        }
        if close(dstFD) != 0, failure == nil {
            failure = posixError("关闭目标字体失败")
        }
        if let failure { throw failure }
        guard written == srcSize else {
            throw NSError(domain: "FontInstaller", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "写入字节数不一致（\(written)/\(srcSize)）。"])
        }
    }

    /// 备用路线：同目录临时文件 + rename（目录可写时可用）。
    private static func replaceViaTmpRename(targetPath: String, with src: URL) throws {
        let dir = (targetPath as NSString).deletingLastPathComponent
        let tmp = "\(dir)/.ifont-tmp-\(UUID().uuidString).ttc"
        do {
            try FileManager.default.copyItem(atPath: src.path, toPath: tmp)
        } catch {
            throw NSError(domain: "FontInstaller", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "无法在目标目录创建临时文件。"])
        }
        if rename(tmp, targetPath) != 0 {
            let e = errno
            try? FileManager.default.removeItem(atPath: tmp)
            throw NSError(domain: "FontInstaller", code: Int(e),
                          userInfo: [NSLocalizedDescriptionKey: "rename 覆盖失败（errno \(e)）。"])
        }
    }

    private static func posixError(_ what: String) -> NSError {
        let e = errno
        return NSError(domain: "FontInstaller", code: Int(e),
                       userInfo: [NSLocalizedDescriptionKey: "\(what)（errno \(e)：\(String(cString: strerror(e)))）。"])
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
