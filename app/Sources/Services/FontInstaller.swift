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
    static let fontExtensions: Set<String> = ["ttf", "otf", "ttc", "otc"]

    static func isFontFileName(_ name: String) -> Bool {
        fontExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    /// 字体魔数：ttcf 集合 / TrueType / OTTO(CFF) / true / typ1。
    static func isFontData(_ head: Data) -> Bool {
        guard head.count >= 4 else { return false }
        let b = [UInt8](head.prefix(4))
        if b == [0x00, 0x01, 0x00, 0x00] { return true }
        let tag = String(bytes: b, encoding: .ascii) ?? ""
        return ["ttcf", "OTTO", "true", "typ1"].contains(tag)
    }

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

    /// 扫描挂载目录下整个 Fonts 树：中文字体、英文 SF、表情等所有系统字体
    /// 都能按文件名匹配替换，不限 PingFang。系统原目录只列 PingFang 一对供确认。
    static func detectTargets() -> [FontInstallTarget] {
        var out: [FontInstallTarget] = []
        var seen = Set<String>()
        let fm = FileManager.default
        for root in candidateRoots() {
            for sub in ["mnt/System/Library/Fonts", "System/Library/Fonts"] {
                let base = "\(root)/\(sub)"
                guard let en = fm.enumerator(atPath: base) else { continue }
                for case let rel as String in en {
                    let name = (rel as NSString).lastPathComponent
                    guard isFontFileName(name) else { continue }
                    let path = "\(base)/\(rel)"
                    guard !seen.contains(path) else { continue }
                    var isDir: ObjCBool = false
                    guard fm.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue
                    else { continue }
                    seen.insert(path)
                    out.append(target(path: path, name: name))
                }
            }
        }
        for name in fontNames {
            let path = "/System/Library/Fonts/LanguageSupport/\(name)"
            if fm.fileExists(atPath: path), !seen.contains(path) {
                out.append(target(path: path, name: name))
            }
        }
        // PingFang 一对排最前，其余按名排序；可写在前
        return out.sorted {
            let pa = fontNames.contains($0.fontName) ? 0 : 1
            let pb = fontNames.contains($1.fontName) ? 0 : 1
            if pa != pb { return pa < pb }
            if $0.writable != $1.writable { return $0.writable }
            return $0.fontName < $1.fontName
        }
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
        return files.filter { fontExtensions.contains($0.pathExtension.lowercased()) }.compactMap { url in
            // 文件名：<yyyyMMdd-HHmmss>__<原名>__<orig|prev>.ttc
            let base = url.deletingPathExtension().lastPathComponent
            let parts = base.components(separatedBy: "__")
            guard parts.count >= 2 else { return nil }
            let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey])
            return FontBackup(id: url.path, url: url,
                              fontName: parts[1] + "." + url.pathExtension,
                              date: vals?.creationDate ?? Date.distantPast,
                              bytes: vals?.fileSize ?? 0,
                              isOriginal: parts.count >= 3 && parts[2] == "orig")
        }.sorted { $0.date > $1.date }
    }

    private static func makeBackup(of target: FontInstallTarget) throws -> URL {
        let hasOriginal = listBackups().contains { $0.fontName == target.fontName && $0.isOriginal }
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        let ext = (target.fontName as NSString).pathExtension
        let stem = (target.fontName as NSString).deletingPathExtension
            .replacingOccurrences(of: "__", with: "_")
        let name = "\(fmt.string(from: Date()))__\(stem)__\(hasOriginal ? "prev" : "orig").\(ext)"
        let dest = backupDir.appendingPathComponent(name)
        try FileManager.default.copyItem(atPath: target.path, toPath: dest.path)
        return dest
    }

    // MARK: 安装 / 恢复

    enum InstallError: LocalizedError {
        case notTTC, notWritable, sizeMismatch
        var errorDescription: String? {
            switch self {
            case .notTTC: return "所选文件不是字体文件（ttf/otf/ttc），已取消替换。"
            case .notWritable: return "目标目录不可写：请先在多巴胺里挂载字体目录，并确认装的是巨魔版。"
            case .sizeMismatch: return "写入后大小校验不一致，已尝试回滚备份。"
            }
        }
    }

    struct InstallResult {
        let backup: URL
        let beforeBytes: Int
        let afterBytes: Int
        let verified: Bool
    }

    /// 一键替换：先自动备份当前字体，再直接覆写（目录不可写时不能用临时文件），
    /// 写后回读校验大小与采样哈希，失败自动回滚。大小没变/哈希对不上绝不报成功。
    static func installVerified(convertedURL: URL, to target: FontInstallTarget) throws -> InstallResult {
        guard target.writable else { throw InstallError.notWritable }
        let head = try FileHandle(forReadingFrom: convertedURL).read(upToCount: 4) ?? Data()
        guard isFontData(head) else { throw InstallError.notTTC }
        let before = fileBytes(target.path)
        let backup = try makeBackup(of: target)
        do {
            try atomicReplace(targetPath: target.path, with: convertedURL)
        } catch {
            try? atomicReplace(targetPath: target.path, with: backup)
            throw error
        }
        let srcBytes = fileBytes(convertedURL.path)
        let dstBytes = fileBytes(target.path)
        let hashOK = sampleHash(convertedURL.path) == sampleHash(target.path)
        if srcBytes != dstBytes || !hashOK {
            try? atomicReplace(targetPath: target.path, with: backup)
            throw InstallError.sizeMismatch
        }
        clearFontCaches()
        return InstallResult(backup: backup, beforeBytes: before,
                             afterBytes: dstBytes, verified: true)
    }

    @discardableResult
    static func install(convertedURL: URL, to target: FontInstallTarget) throws -> URL {
        try installVerified(convertedURL: convertedURL, to: target).backup
    }

    static func fileBytes(_ path: String) -> Int {
        var st = stat()
        guard stat(path, &st) == 0 else { return -1 }
        return Int(st.st_size)
    }

    /// 头/中/尾各 64KB 的 FNV-1a 采样哈希，回读校验写入真的落盘。
    static func sampleHash(_ path: String) -> UInt64 {
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { return 0 }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0 else { return 0 }
        let size = Int64(st.st_size)
        var hash: UInt64 = 1469598103934665603
        let chunk = 65536
        let buf = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 4096)
        defer { buf.deallocate() }
        for off in [Int64(0), max(0, size / 2 - Int64(chunk / 2)), max(0, size - Int64(chunk))] {
            lseek(fd, off_t(off), SEEK_SET)
            let n = read(fd, buf, chunk)
            if n > 0 {
                let bytes = buf.assumingMemoryBound(to: UInt8.self)
                for i in 0..<n {
                    hash ^= UInt64(bytes[i])
                    hash &*= 1099511628211
                }
            }
            hash ^= UInt64(bitPattern: size)
        }
        return hash
    }

    /// 尽量清字体缓存（无权限就跳过，注销/重启用户空间仍是生效关键）。
    static func clearFontCaches() {
        let fm = FileManager.default
        for path in ["/var/mobile/Library/Caches/com.apple.fontd",
                     "/var/mobile/Library/Caches/com.apple.FontRegistry",
                     "/var/db/fontd"] {
            if fm.fileExists(atPath: path) { try? fm.removeItem(atPath: path) }
        }
    }

    static func restore(backup: FontBackup, to target: FontInstallTarget) throws {
        guard target.writable else { throw InstallError.notWritable }
        _ = try makeBackup(of: target)   // 恢复前也备份当前状态，可再切回
        try atomicReplace(targetPath: target.path, with: backup.url)
        guard fileBytes(target.path) == backup.bytes,
              sampleHash(target.path) == sampleHash(backup.url.path) else {
            throw InstallError.sizeMismatch
        }
        clearFontCaches()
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

    @discardableResult
    static func deleteBackup(_ backup: FontBackup) -> Bool {
        do {
            try FileManager.default.removeItem(at: backup.url)
            return !FileManager.default.fileExists(atPath: backup.url.path)
        } catch {
            return false
        }
    }

    // MARK: 生效（重启用户空间优先，注销备用）

    /// 工具执行结果：界面必须给用户可见反馈，不能点了没反应。
    struct ToolResult { let ok: Bool; let detail: String }

    /// 通用工具启动：在 jbroot 候选路径里找可执行文件并 posix_spawn，
    /// 捕获 stderr 并等退出码；工具秒退报错（如无权限）不再被吞成“成功”。
    private static func spawnTool(_ name: String, args: [String] = []) -> ToolResult {
        var candidates: [String] = []
        for root in candidateRoots() {
            candidates += ["\(root)/usr/bin/\(name)",
                           "\(root)/var/jb/usr/bin/\(name)",
                           "\(root)/mnt/usr/bin/\(name)",
                           "\(root)/usr/sbin/\(name)",
                           "\(root)/bin/\(name)"]
        }
        candidates += ["/var/jb/usr/bin/\(name)", "/usr/bin/\(name)", "/usr/sbin/\(name)"]
        var seen = Set<String>(); var found: [String] = []; var errors: [String] = []
        for path in candidates where !seen.contains(path) {
            seen.insert(path)
            guard FileManager.default.isExecutableFile(atPath: path) else { continue }
            found.append(path)
            var fds: [Int32] = [0, 0]
            guard pipe(&fds) == 0 else { continue }
            var actions: posix_spawn_file_actions_t?
            posix_spawn_file_actions_init(&actions)
            posix_spawn_file_actions_adddup2(&actions, fds[1], STDERR_FILENO)
            posix_spawn_file_actions_adddup2(&actions, fds[1], STDOUT_FILENO)
            posix_spawn_file_actions_addclose(&actions, fds[0])
            posix_spawn_file_actions_addclose(&actions, fds[1])
            var pid: pid_t = 0
            var argv: [UnsafeMutablePointer<CChar>?] = [strdup(path)] + args.map { strdup($0) } + [nil]
            let rc = posix_spawn(&pid, path, &actions, nil, &argv, nil)
            argv.forEach { free($0) }
            posix_spawn_file_actions_destroy(&actions)
            close(fds[1])
            guard rc == 0 else {
                close(fds[0])
                errors.append("\(path) 启动失败 errno \(rc)")
                continue
            }
            // 等最多约 2 秒：成功重启用户空间时进程/系统会先消失；
            // 秒退且非 0 = 工具报错，继续试下一个候选/工具。
            var status: Int32 = 0; var exited = false
            for _ in 0..<40 {
                let w = waitpid(pid, &status, WNOHANG)
                if w == pid { exited = true; break }
                if w < 0 { break }
                usleep(50_000)
            }
            var out = ""
            let flags = fcntl(fds[0], F_GETFL, 0)
            _ = fcntl(fds[0], F_SETFL, flags | O_NONBLOCK)
            var buf = [UInt8](repeating: 0, count: 4096)
            let n = read(fds[0], &buf, buf.count)
            if n > 0 { out = String(decoding: buf[0..<n], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
            close(fds[0])
            if !exited {
                return ToolResult(ok: true, detail: "已启动 \(name)，正在重启…黑屏几秒回锁屏属正常。")
            }
            let code = (status >> 8) & 0xff
            if code == 0 {
                return ToolResult(ok: true, detail: "已执行 \(name)，正在重启…黑屏几秒回锁屏属正常。")
            }
            errors.append("\(name) 退出码 \(code)\(out.isEmpty ? "" : "：\(out.prefix(200))")")
        }
        if found.isEmpty {
            return ToolResult(ok: false, detail: "没找到 \(name) 工具（已查 jbroot 的 usr/bin 等路径）。请打开多巴胺点「重启用户空间」。")
        }
        return ToolResult(ok: false, detail: errors.joined(separator: "；") + "。请打开多巴胺点「重启用户空间」，并把这行提示截图发来。")
    }

    /// 重启用户空间（字体生效的关键，真机实测注销不生效）：
    /// 优先 ldrestart，其次 launchctl reboot userspace，失败带具体原因。
    static func restartUserspace() -> ToolResult {
        let r = spawnTool("ldrestart")
        if r.ok { return r }
        let r2 = spawnTool("launchctl", args: ["reboot", "userspace"])
        if r2.ok { return r2 }
        return ToolResult(ok: false, detail: r.detail + " " + r2.detail)
    }

    /// 注销（备用）：调用 jbroot 内的 sbreload。
    static func respring() -> ToolResult {
        spawnTool("sbreload")
    }
}
