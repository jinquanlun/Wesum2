import Foundation
import Compression

public enum MiniZipError: LocalizedError {
    case invalid(String)
    public var errorDescription: String? { if case .invalid(let s) = self { return "ZIP 解析失败：\(s)" } else { return nil } }
}

public struct MiniZipEntry {
    public let name: String
    public let compressedSize: Int
    public let uncompressedSize: Int
    public let method: UInt16
    public let localHeaderOffset: Int
}

/// Just enough ZIP reading to pull named files out of a flat archive (no zip64, no encryption).
/// Good enough for an export produced by a file browser app, not a general-purpose unzip.
public enum MiniZip {
    public static func entries(in data: Data) throws -> [MiniZipEntry] {
        let eocdSig: [UInt8] = [0x50, 0x4b, 0x05, 0x06]
        guard let eocdStart = lastRange(of: eocdSig, in: data), eocdStart + 22 <= data.count else {
            throw MiniZipError.invalid("找不到 EOCD，可能不是标准 ZIP")
        }
        func u16(_ off: Int) -> UInt16 { UInt16(data[data.startIndex + off]) | (UInt16(data[data.startIndex + off + 1]) << 8) }
        func u32(_ off: Int) -> UInt32 {
            UInt32(data[data.startIndex + off]) | (UInt32(data[data.startIndex + off + 1]) << 8)
                | (UInt32(data[data.startIndex + off + 2]) << 16) | (UInt32(data[data.startIndex + off + 3]) << 24)
        }
        let cdCount = Int(u16(eocdStart + 10))
        let cdOffset = Int(u32(eocdStart + 16))

        var entries: [MiniZipEntry] = []
        var offset = cdOffset
        for _ in 0..<cdCount {
            guard offset + 46 <= data.count, u32(offset) == 0x0201_4b50 else { break }
            let method = u16(offset + 10)
            let compSize = Int(u32(offset + 20))
            let uncompSize = Int(u32(offset + 24))
            let nameLen = Int(u16(offset + 28))
            let extraLen = Int(u16(offset + 30))
            let commentLen = Int(u16(offset + 32))
            let localHeaderOffset = Int(u32(offset + 42))
            let nameStart = offset + 46
            guard nameStart + nameLen <= data.count else { break }
            let nameData = data.subdata(in: (data.startIndex + nameStart)..<(data.startIndex + nameStart + nameLen))
            let name = String(decoding: nameData, as: UTF8.self)
            entries.append(MiniZipEntry(name: name, compressedSize: compSize, uncompressedSize: uncompSize,
                                        method: method, localHeaderOffset: localHeaderOffset))
            offset = nameStart + nameLen + extraLen + commentLen
        }
        return entries
    }

    public static func extractData(_ entry: MiniZipEntry, from data: Data) throws -> Data {
        func u16(_ off: Int) -> UInt16 { UInt16(data[data.startIndex + off]) | (UInt16(data[data.startIndex + off + 1]) << 8) }
        let off = entry.localHeaderOffset
        guard off + 30 <= data.count else { throw MiniZipError.invalid("本地文件头越界") }
        let nameLen = Int(u16(off + 26))
        let extraLen = Int(u16(off + 28))
        let dataStart = off + 30 + nameLen + extraLen
        guard dataStart + entry.compressedSize <= data.count else { throw MiniZipError.invalid("条目数据越界：\(entry.name)") }
        let raw = data.subdata(in: (data.startIndex + dataStart)..<(data.startIndex + dataStart + entry.compressedSize))
        switch entry.method {
        case 0: return raw
        case 8: return try inflate(raw, uncompressedSize: entry.uncompressedSize)
        default: throw MiniZipError.invalid("不支持的压缩方式 \(entry.method)：\(entry.name)")
        }
    }

    // Apple's buffer-based COMPRESSION_ZLIB algorithm performs raw DEFLATE (no zlib
    // header/trailer), which is exactly the format ZIP's method-8 entries use.
    private static func inflate(_ raw: Data, uncompressedSize: Int) throws -> Data {
        guard uncompressedSize > 0 else { return Data() }
        var output = Data(count: uncompressedSize)
        let written = output.withUnsafeMutableBytes { dst -> Int in
            raw.withUnsafeBytes { src -> Int in
                guard let dstBase = dst.bindMemory(to: UInt8.self).baseAddress,
                      let srcBase = src.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                return compression_decode_buffer(dstBase, uncompressedSize, srcBase, raw.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == uncompressedSize else {
            throw MiniZipError.invalid("解压大小不符 (\(written)/\(uncompressedSize))")
        }
        return output
    }

    private static func lastRange(of pattern: [UInt8], in data: Data) -> Int? {
        guard !data.isEmpty, pattern.count <= data.count else { return nil }
        let bytes = [UInt8](data)
        var i = bytes.count - pattern.count
        while i >= 0 {
            if Array(bytes[i..<(i + pattern.count)]) == pattern { return i }
            i -= 1
        }
        return nil
    }
}
