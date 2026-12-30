import Foundation
import Compression

struct ZipEntry {
    let path: String
    let data: Data
}

/// ZIP 读取器：中央目录路线（含 ZIP64），失败时回退顺序扫描本地文件头。
/// 只解压字体/zip 条目（大字体包避免全量进内存），不支持的压缩方式留痕。
/// 注意：ZIP 所有整数都是小端，不要借用字体解析的大端 u16/u32。
enum ZipReader {

    static func entries(in data: Data) -> [ZipEntry] {
        let b = [UInt8](data)
        let cd = centralDirectoryEntries(b)
        if cd.rawCount > 0 { return cd.entries }
        return localScanEntries(b)
    }

    // MARK: 小端读取

    private static func u16le(_ b: [UInt8], _ off: Int) -> Int {
        guard off >= 0, off + 2 <= b.count else { return 0 }
        return Int(b[off]) | Int(b[off + 1]) << 8
    }

    private static func u32le(_ b: [UInt8], _ off: Int) -> UInt32 {
        guard off >= 0, off + 4 <= b.count else { return 0 }
        return UInt32(b[off]) | UInt32(b[off + 1]) << 8
            | UInt32(b[off + 2]) << 16 | UInt32(b[off + 3]) << 24
    }

    private static func u64le(_ b: [UInt8], _ off: Int) -> UInt64 {
        guard off >= 0, off + 8 <= b.count else { return 0 }
        var v: UInt64 = 0
        for i in 0..<8 { v |= UInt64(b[off + i]) << (8 * i) }
        return v
    }

    private static func sig(_ b: [UInt8], _ off: Int) -> UInt32 {
        u32le(b, off)
    }

    /// 解析 extra fields，返回 zip64(0x0001) 的 8 字节值序列（按出现顺序）。
    private static func zip64Values(_ b: [UInt8], extraOff: Int, extraLen: Int) -> [UInt64] {
        var values: [UInt64] = []
        var p = extraOff
        let end = min(b.count, extraOff + extraLen)
        while p + 4 <= end {
            let tag = u16le(b, p)
            let size = u16le(b, p + 2)
            if tag == 0x0001 {
                var q = p + 4
                let fieldEnd = min(end, q + size)
                while q + 8 <= fieldEnd {
                    values.append(u64le(b, q))
                    q += 8
                }
            }
            p += 4 + size
        }
        return values
    }

    private static func decodeName(_ bytes: [UInt8], utf8Flag: Bool) -> String {
        if let s = String(bytes: bytes, encoding: .utf8) { return s }
        // 中文打包工具常用 GBK 文件名且不置 UTF-8 标志
        let gb = String.Encoding(rawValue:
            CFStringConvertEncodingToNSStringEncoding(0x0632)) // GB_18030_2000
        if let s = String(bytes: bytes, encoding: gb) { return s }
        return String(bytes: bytes, encoding: .isoLatin1) ?? ""
    }

    private static func wanted(_ path: String) -> Bool {
        if path.hasSuffix("/") { return false }
        if path.contains("__MACOSX") { return false }
        let fileName = (path as NSString).lastPathComponent
        if fileName.hasPrefix(".") { return false }
        let ext = (path as NSString).pathExtension.lowercased()
        return ["ttf", "otf", "ttc", "otc", "zip", ""].contains(ext)
    }

    /// 按压缩方式解出条目数据；失败返回带原因的留痕条目。
    private static func decodeEntry(path: String, method: Int, flags: Int,
                                    raw: Data, uncompSize: Int) -> ZipEntry {
        if flags & 0x1 != 0 {
            return ZipEntry(path: path + "(加密包不支持)", data: Data())
        }
        switch method {
        case 0:
            return ZipEntry(path: path, data: raw)
        case 8:
            if let inflated = inflate(raw, expectedSize: uncompSize) {
                return ZipEntry(path: path, data: inflated)
            }
            return ZipEntry(path: path + "(解压失败)", data: Data())
        default:
            return ZipEntry(path: path + "(压缩方式\(method)不支持)", data: Data())
        }
    }

    // MARK: 中央目录（含 ZIP64）

    /// 定位中央目录：先找普通 EOCD；字段饱和(0xFFFF/0xFFFFFFFF)或其前有
    /// ZIP64 locator 时读 ZIP64 EOCD record 的 8 字节条目数/偏移。
    private static func centralDirectory(_ b: [UInt8]) -> (offset: Int, count: Int)? {
        guard b.count >= 22 else { return nil }
        let start = max(0, b.count - 22 - 65536)
        var i = b.count - 22
        while i >= start {
            if sig(b, i) == 0x06054b50 {
                let commentLen = u16le(b, i + 20)
                // 注释长度对得上才算真 EOCD，避免文件内容里的假签名
                if i + 22 + commentLen == b.count {
                    var count = u16le(b, i + 10)
                    var offset = Int(u32le(b, i + 16))
                    let saturated = count == 0xFFFF
                        || u32le(b, i + 12) == 0xFFFFFFFF
                        || u32le(b, i + 16) == 0xFFFFFFFF
                    // ZIP64 locator 紧贴在 EOCD 之前（20 字节）
                    if i >= 20, sig(b, i - 20) == 0x07064b50 {
                        let recOff = Int(u64le(b, i - 20 + 8))
                        if recOff + 56 <= b.count, sig(b, recOff) == 0x06064b50 {
                            count = Int(u64le(b, recOff + 32))
                            offset = Int(u64le(b, recOff + 48))
                            return (offset, count)
                        }
                    }
                    if saturated { return nil }  // 饱和但找不到 ZIP64 记录，走回退扫描
                    return (offset, count)
                }
            }
            i -= 1
        }
        return nil
    }

    private static func centralDirectoryEntries(_ b: [UInt8])
        -> (entries: [ZipEntry], rawCount: Int) {
        guard let cd = centralDirectory(b),
              cd.offset >= 0, cd.offset + 46 <= b.count,
              sig(b, cd.offset) == 0x02014b50 else { return ([], 0) }
        var result: [ZipEntry] = []
        var pos = cd.offset
        var rawCount = 0
        for _ in 0..<cd.count {
            guard pos + 46 <= b.count, sig(b, pos) == 0x02014b50 else { break }
            rawCount += 1
            let flags = u16le(b, pos + 8)
            let method = u16le(b, pos + 10)
            var compSize = Int(u32le(b, pos + 20))
            var uncompSize = Int(u32le(b, pos + 24))
            let nameLen = u16le(b, pos + 28)
            let extraLen = u16le(b, pos + 30)
            let commentLen = u16le(b, pos + 32)
            var localOff = Int(u32le(b, pos + 42))
            guard pos + 46 + nameLen + extraLen <= b.count else { break }
            // ZIP64 extra：仅当对应 32 位字段饱和时按 uncomp/comp/localOff 顺序取
            if uncompSize == 0xFFFFFFFF || compSize == 0xFFFFFFFF
                || localOff == 0xFFFFFFFF {
                let values = zip64Values(b, extraOff: pos + 46 + nameLen,
                                         extraLen: extraLen)
                var idx = 0
                if uncompSize == 0xFFFFFFFF, idx < values.count {
                    uncompSize = Int(values[idx]); idx += 1
                }
                if compSize == 0xFFFFFFFF, idx < values.count {
                    compSize = Int(values[idx]); idx += 1
                }
                if localOff == 0xFFFFFFFF, idx < values.count {
                    localOff = Int(values[idx]); idx += 1
                }
            }
            let nameBytes = Array(b[pos + 46..<pos + 46 + nameLen])
            let path = decodeName(nameBytes, utf8Flag: flags & 0x800 != 0)
            pos += 46 + nameLen + extraLen + commentLen
            guard wanted(path) else { continue }
            guard let raw = entryData(b, localOff: localOff, compSize: compSize) else {
                result.append(ZipEntry(path: path + "(定位失败)", data: Data()))
                continue
            }
            result.append(decodeEntry(path: path, method: method, flags: flags,
                                      raw: raw, uncompSize: uncompSize))
        }
        return (result, rawCount)
    }

    private static func entryData(_ b: [UInt8], localOff: Int, compSize: Int) -> Data? {
        guard localOff + 30 <= b.count, sig(b, localOff) == 0x04034b50 else { return nil }
        let nameLen = u16le(b, localOff + 26)
        let extraLen = u16le(b, localOff + 28)
        let dataOff = localOff + 30 + nameLen + extraLen
        guard dataOff + compSize <= b.count else { return nil }
        return Data(b[dataOff..<dataOff + compSize])
    }

    // MARK: 回退：顺序扫描本地文件头

    /// 中央目录不可用时逐个扫描 PK\x03\x04 本地头提取。
    /// data descriptor（flags bit3）时本地头大小为 0，靠搜索下一个
    /// PK 签名定边界，尽力而为。
    private static func localScanEntries(_ b: [UInt8]) -> [ZipEntry] {
        var result: [ZipEntry] = []
        var pos = 0
        while pos + 30 <= b.count {
            guard sig(b, pos) == 0x04034b50 else {
                guard let next = findSignature(b, 0x04034b50, from: pos + 1)
                else { break }
                pos = next
                continue
            }
            let flags = u16le(b, pos + 6)
            let method = u16le(b, pos + 8)
            var compSize = Int(u32le(b, pos + 18))
            var uncompSize = Int(u32le(b, pos + 22))
            let nameLen = u16le(b, pos + 26)
            let extraLen = u16le(b, pos + 28)
            guard pos + 30 + nameLen + extraLen <= b.count else { break }
            if compSize == 0xFFFFFFFF || uncompSize == 0xFFFFFFFF {
                // 本地头 zip64 extra 顺序：uncomp、comp（饱和时才出现）
                let values = zip64Values(b, extraOff: pos + 30 + nameLen,
                                         extraLen: extraLen)
                var idx = 0
                if uncompSize == 0xFFFFFFFF, idx < values.count {
                    uncompSize = Int(values[idx]); idx += 1
                }
                if compSize == 0xFFFFFFFF, idx < values.count {
                    compSize = Int(values[idx]); idx += 1
                }
            }
            let nameBytes = Array(b[pos + 30..<pos + 30 + nameLen])
            let path = decodeName(nameBytes, utf8Flag: flags & 0x800 != 0)
            let dataOff = pos + 30 + nameLen + extraLen
            let hasDescriptor = flags & 0x8 != 0
            var dataEnd: Int
            var nextPos: Int
            if !hasDescriptor {
                dataEnd = min(b.count, dataOff + compSize)
                nextPos = dataEnd
            } else {
                // 大小未知：下一个 PK 签名（本地头/中央目录/EOCD/描述符）即边界
                let boundary = findNextBoundary(b, from: dataOff) ?? b.count
                dataEnd = boundary
                nextPos = boundary
            }
            if wanted(path), dataEnd >= dataOff {
                let raw = Data(b[dataOff..<dataEnd])
                result.append(decodeEntry(path: path, method: method, flags: flags,
                                          raw: raw, uncompSize: uncompSize))
            }
            if nextPos <= pos { break }
            pos = nextPos
        }
        return result
    }

    private static func findSignature(_ b: [UInt8], _ target: UInt32,
                                      from: Int) -> Int? {
        var i = max(0, from)
        while i + 4 <= b.count {
            if b[i] == 0x50, sig(b, i) == target { return i }
            i += 1
        }
        return nil
    }

    private static func findNextBoundary(_ b: [UInt8], from: Int) -> Int? {
        let targets: Set<UInt32> = [0x04034b50, 0x02014b50, 0x06054b50,
                                    0x06064b50, 0x07064b50, 0x08074b50]
        var i = max(0, from)
        while i + 4 <= b.count {
            if b[i] == 0x50, b[i + 1] == 0x4B, targets.contains(sig(b, i)) {
                return i
            }
            i += 1
        }
        return nil
    }

    // MARK: 解压

    /// ZIP 的 deflate 是裸流，Compression 框架的 ZLIB 算法正好对应。
    /// expectedSize 未知（0）时扩容重试，尽力而为。
    private static func inflate(_ data: Data, expectedSize: Int) -> Data? {
        if expectedSize > 0 {
            guard let out = inflateExact(data, capacity: expectedSize),
                  out.count == expectedSize else { return nil }
            return out
        }
        var capacity = max(4096, data.count * 4)
        let limit = max(capacity, min(data.count * 32, 512 * 1024 * 1024))
        while capacity <= limit {
            guard let out = inflateExact(data, capacity: capacity) else {
                return nil
            }
            if out.count < capacity { return out }
            capacity *= 2  // 恰好填满可能被截断，扩容再试
        }
        return nil
    }

    private static func inflateExact(_ data: Data, capacity: Int) -> Data? {
        guard capacity > 0 else { return Data() }
        var dst = [UInt8](repeating: 0, count: capacity)
        let written: Int = data.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
            guard let srcPtr = src.baseAddress?.assumingMemoryBound(to: UInt8.self)
            else { return 0 }
            return compression_decode_buffer(&dst, capacity, srcPtr, data.count,
                                             nil, COMPRESSION_ZLIB)
        }
        guard written > 0 else { return nil }
        return Data(dst.prefix(written))
    }
}
