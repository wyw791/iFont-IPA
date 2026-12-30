import Foundation
import Compression

struct ZipEntry {
    let path: String
    let data: Data
}

/// 最小 ZIP 读取器：走中央目录定位条目，支持 stored 与 deflate。
enum ZipReader {

    static func entries(in data: Data) -> [ZipEntry] {
        let b = [UInt8](data)
        guard let cd = centralDirectory(b) else { return [] }
        var result: [ZipEntry] = []
        var pos = cd.offset
        for _ in 0..<cd.count {
            guard pos + 46 <= b.count, sig(b, pos) == 0x02014b50 else { break }
            let method = Int(FontInfoParser.u16(b, pos + 10))
            let compSize = Int(FontInfoParser.u32(b, pos + 20))
            let uncompSize = Int(FontInfoParser.u32(b, pos + 24))
            let nameLen = Int(FontInfoParser.u16(b, pos + 28))
            let extraLen = Int(FontInfoParser.u16(b, pos + 30))
            let commentLen = Int(FontInfoParser.u16(b, pos + 32))
            let localOff = Int(FontInfoParser.u32(b, pos + 42))
            guard pos + 46 + nameLen <= b.count else { break }
            let nameBytes = Array(b[pos + 46..<pos + 46 + nameLen])
            let path = String(bytes: nameBytes, encoding: .utf8)
                ?? String(bytes: nameBytes, encoding: .isoLatin1) ?? ""
            pos += 46 + nameLen + extraLen + commentLen
            if path.hasSuffix("/") { continue }
            if path.contains("__MACOSX") { continue }
            let fileName = (path as NSString).lastPathComponent
            if fileName.hasPrefix(".") { continue }
            let ext = (path as NSString).pathExtension.lowercased()
            let wanted = ["ttf","otf","ttc","otc","zip",""].contains(ext)
            if !wanted { continue }
            guard let raw = entryData(b, localOff: localOff, compSize: compSize) else {
                result.append(ZipEntry(path: path + "(定位失败)", data: Data())); continue
            }
            if method == 0 {
                result.append(ZipEntry(path: path, data: raw))
            } else if method == 8 {
                if let inflated = inflate(raw, expectedSize: uncompSize) {
                    result.append(ZipEntry(path: path, data: inflated))
                } else {
                    result.append(ZipEntry(path: path + "(解压失败)", data: Data()))
                }
            } else {
                result.append(ZipEntry(path: path + "(压缩方式\(method)不支持)", data: Data()))
            }
        }
        return result
    }

    private static func centralDirectory(_ b: [UInt8]) -> (offset: Int, count: Int)? {
        guard b.count >= 22 else { return nil }
        // 从尾部向前找 EOCD 签名 PK\x05\x06（注释最长 64K）
        let start = max(0, b.count - 22 - 65536)
        var i = b.count - 22
        while i >= start {
            if sig(b, i) == 0x06054b50 {
                let count = Int(FontInfoParser.u16(b, i + 10))
                let offset = Int(FontInfoParser.u32(b, i + 16))
                return (offset, count)
            }
            i -= 1
        }
        return nil
    }

    private static func entryData(_ b: [UInt8], localOff: Int, compSize: Int) -> Data? {
        guard localOff + 30 <= b.count, sig(b, localOff) == 0x04034b50 else { return nil }
        let nameLen = Int(FontInfoParser.u16(b, localOff + 26))
        let extraLen = Int(FontInfoParser.u16(b, localOff + 28))
        let dataOff = localOff + 30 + nameLen + extraLen
        guard dataOff + compSize <= b.count else { return nil }
        return Data(b[dataOff..<dataOff + compSize])
    }

    /// ZIP 的 deflate 是裸流，Compression 框架的 ZLIB 算法正好对应。
    private static func inflate(_ data: Data, expectedSize: Int) -> Data? {
        guard expectedSize > 0 else { return Data() }
        var dst = [UInt8](repeating: 0, count: expectedSize)
        let written: Int = data.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
            guard let srcPtr = src.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
            return compression_decode_buffer(&dst, expectedSize, srcPtr, data.count,
                                             nil, COMPRESSION_ZLIB)
        }
        guard written == expectedSize else { return nil }
        return Data(dst)
    }

    private static func sig(_ b: [UInt8], _ off: Int) -> UInt32 {
        guard off + 4 <= b.count else { return 0 }
        return UInt32(b[off]) | UInt32(b[off + 1]) << 8
            | UInt32(b[off + 2]) << 16 | UInt32(b[off + 3]) << 24
    }
}
