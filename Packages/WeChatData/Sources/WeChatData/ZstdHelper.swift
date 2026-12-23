import Foundation
import CZstd

public enum ZstdHelper {
    public enum DecodeResult {
        case text(String)
        case needsDictionary(UInt32)
        case failed
    }

    /// Attempts to decompress a Zstd frame into UTF-8 text.
    /// Supports both dictionary-less frames and frames using an optional provided dictionary map.
    public static func decompressText(from data: Data, dicts: [UInt32: Data] = [:]) -> DecodeResult {
        guard !data.isEmpty else { return .text("") }
        return data.withUnsafeBytes { rawBuf -> DecodeResult in
            guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return .failed }
            guard wq_zstd_is_frame(base, data.count) != 0 else {
                // Not a zstd frame; attempt UTF-8 decoding directly.
                if let s = String(data: data, encoding: .utf8) {
                    return .text(s)
                }
                return .failed
            }

            let dictID = wq_zstd_dict_id(base, data.count)
            let dictData = dictID != 0 ? dicts[dictID] : nil
            if dictID != 0 && dictData == nil {
                return .needsDictionary(dictID)
            }

            var outPtr: UnsafeMutablePointer<UInt8>?
            var outLen: Int = 0
            let rc: Int32
            if let dictData {
                rc = dictData.withUnsafeBytes { dictBuf in
                    wq_zstd_decompress(
                        base, data.count,
                        dictBuf.bindMemory(to: UInt8.self).baseAddress, dictData.count,
                        &outPtr, &outLen
                    )
                }
            } else {
                rc = wq_zstd_decompress(base, data.count, nil, 0, &outPtr, &outLen)
            }

            guard rc == 0, let outPtr else {
                if dictID != 0 { return .needsDictionary(dictID) }
                return .failed
            }
            defer { wq_zstd_free(outPtr) }
            let outData = Data(bytes: outPtr, count: outLen)
            if let s = String(data: outData, encoding: .utf8) {
                return .text(s)
            }
            return .text(String(decoding: outData, as: UTF8.self))
        }
    }

    public static func inspectFrame(_ data: Data) -> (isZstd: Bool, dictID: UInt32) {
        guard data.count >= 4 else { return (false, 0) }
        return data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return (false, 0) }
            let isZstd = wq_zstd_is_frame(base, data.count) != 0
            let dictID = isZstd ? wq_zstd_dict_id(base, data.count) : 0
            return (isZstd, dictID)
        }
    }
}
