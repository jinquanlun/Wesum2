import Foundation
import Vision
import ImageIO
import PDFKit
import UIKit
import WeChatData

// MARK: - On-Device Vision Image OCR

enum ImageOCR {
    static func recognizeText(from imageData: Data, maxChars: Int = 260) -> String? {
        guard imageData.count >= 16 else { return nil }
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        return recognizeText(from: cgImage, maxChars: maxChars)
    }

    static func recognizeText(from cgImage: CGImage, maxChars: Int = 260) -> String? {
        if let accurate = runRecognition(on: cgImage, level: .accurate), !accurate.isEmpty {
            return truncate(accurate, maxChars: maxChars)
        }
        if let fast = runRecognition(on: cgImage, level: .fast) {
            return truncate(fast, maxChars: maxChars)
        }
        return nil
    }

    private static func runRecognition(on cgImage: CGImage, level: VNRequestTextRecognitionLevel) -> String? {
        var lines: [String] = []
        let request = VNRecognizeTextRequest { req, _ in
            guard let observations = req.results as? [VNRecognizedTextObservation] else { return }
            for obs in observations {
                if let top = obs.topCandidates(1).first, top.confidence >= 0.3 {
                    let clean = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty { lines.append(clean) }
                }
            }
        }
        request.recognitionLevel = level
        if level == .accurate {
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
            request.usesLanguageCorrection = true
        } else {
            request.recognitionLanguages = ["en-US"]
        }

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }

        return lines.joined(separator: " / ")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func truncate(_ s: String, maxChars: Int) -> String {
        if s.isEmpty || s.count <= maxChars { return s }
        return String(s.prefix(maxChars)) + "…"
    }
}

// MARK: - On-Device Document Text Extractor (PDF / DOCX / XLSX / PPTX / TXT / MD / CSV)

enum DocumentExtractor {
    /// Extracts clean plain text locally from WeChat received documents without uploading raw files.
    static func extractText(data: Data, ext: String, maxChars: Int = 1800) -> String? {
        let lower = ext.lowercased()
        let raw: String?
        switch lower {
        case "pdf":
            raw = extractPDF(data: data, maxChars: maxChars)
        case "docx":
            raw = extractDOCX(data: data)
        case "xlsx":
            raw = extractXLSX(data: data)
        case "pptx":
            raw = extractPPTX(data: data)
        case "txt", "md", "csv", "json":
            raw = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        case "rtf":
            raw = extractRTF(data: data)
        default:
            raw = nil
        }

        guard let raw else { return nil }
        let normalized = raw
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalized.count >= 4 else { return nil }
        if normalized.count <= maxChars { return normalized }
        return String(normalized.prefix(maxChars)) + "…"
    }

    private static func extractPDF(data: Data, maxChars: Int) -> String? {
        guard let doc = PDFDocument(data: data), doc.pageCount > 0 else { return nil }
        var pieces: [String] = []
        let pageLimit = min(doc.pageCount, 12)
        var totalLen = 0
        for i in 0..<pageLimit {
            if let text = doc.page(at: i)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                pieces.append(text)
                totalLen += text.count
                if totalLen >= maxChars { break }
            }
        }
        let joined = pieces.joined(separator: "\n")
        if joined.count >= 30 { return joined }

        // Scanned PDF fallback: render first 3 pages and run on-device Apple Vision OCR
        var ocrPieces: [String] = []
        for i in 0..<min(doc.pageCount, 3) {
            guard let page = doc.page(at: i) else { continue }
            let thumb = page.thumbnail(of: CGSize(width: 1200, height: 1600), for: .mediaBox)
            if let cg = thumb.cgImage, let text = ImageOCR.recognizeText(from: cg, maxChars: 600), !text.isEmpty {
                ocrPieces.append(text)
            }
        }
        return ocrPieces.isEmpty ? (joined.isEmpty ? nil : joined) : ocrPieces.joined(separator: " ")
    }

    private static func extractDOCX(data: Data) -> String? {
        guard let entries = try? MiniZip.entries(in: data),
              let docEntry = entries.first(where: { $0.name == "word/document.xml" }),
              let xmlData = try? MiniZip.extractData(docEntry, from: data),
              let xml = String(data: xmlData, encoding: .utf8) else { return nil }
        return extractXMLText(xml, tagPattern: "<w:t[^>]*>([^<]+)</w:t>", paragraphMarker: "</w:p>")
    }

    private static func extractXLSX(data: Data) -> String? {
        guard let entries = try? MiniZip.entries(in: data) else { return nil }
        var parts: [String] = []
        if let shared = entries.first(where: { $0.name == "xl/sharedStrings.xml" }),
           let xmlData = try? MiniZip.extractData(shared, from: data),
           let xml = String(data: xmlData, encoding: .utf8),
           let text = extractXMLText(xml, tagPattern: "<t[^>]*>([^<]+)</t>", paragraphMarker: "</si>") {
            parts.append(text)
        }
        if parts.isEmpty {
            for entry in entries where entry.name.hasPrefix("xl/worksheets/sheet") && entry.name.hasSuffix(".xml") {
                if let xmlData = try? MiniZip.extractData(entry, from: data),
                   let xml = String(data: xmlData, encoding: .utf8),
                   let text = extractXMLText(xml, tagPattern: "<v>([^<]+)</v>", paragraphMarker: "</row>") {
                    parts.append(text)
                }
                if parts.count >= 2 { break }
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " | ")
    }

    private static func extractPPTX(data: Data) -> String? {
        guard let entries = try? MiniZip.entries(in: data) else { return nil }
        let slides = entries
            .filter { $0.name.hasPrefix("ppt/slides/slide") && $0.name.hasSuffix(".xml") }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .prefix(10)
        var parts: [String] = []
        for s in slides {
            if let xmlData = try? MiniZip.extractData(s, from: data),
               let xml = String(data: xmlData, encoding: .utf8),
               let text = extractXMLText(xml, tagPattern: "<a:t>([^<]+)</a:t>", paragraphMarker: "</a:p>") {
                parts.append(text)
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " / ")
    }

    private static func extractRTF(data: Data) -> String? {
        guard let attr = try? NSAttributedString(
            data: data,
            options: [.documentType: NSAttributedString.DocumentType.rtf],
            documentAttributes: nil
        ) else { return nil }
        return attr.string
    }

    private static func extractXMLText(_ xml: String, tagPattern: String, paragraphMarker: String) -> String? {
        let withBreaks = xml.replacingOccurrences(of: paragraphMarker, with: "\n")
        guard let regex = try? NSRegularExpression(pattern: tagPattern) else { return nil }
        let ns = withBreaks as NSString
        let matches = regex.matches(in: withBreaks, range: NSRange(location: 0, length: ns.length))
        var out: [String] = []
        out.reserveCapacity(matches.count)
        for m in matches where m.numberOfRanges >= 2 {
            let chunk = ns.substring(with: m.range(at: 1))
            if !chunk.isEmpty { out.append(decodeHTMLEntities(chunk)) }
        }
        let joined = out.joined(separator: " ")
        return joined.isEmpty ? nil : joined
    }

    static func decodeHTMLEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&")
         .replacingOccurrences(of: "&lt;", with: "<")
         .replacingOccurrences(of: "&gt;", with: ">")
         .replacingOccurrences(of: "&quot;", with: "\"")
         .replacingOccurrences(of: "&apos;", with: "'")
         .replacingOccurrences(of: "&#39;", with: "'")
         .replacingOccurrences(of: "&nbsp;", with: " ")
    }
}

// MARK: - Optional Web Link / WeChat Article Content Extractor + URL Cleaner

enum WebLinkExtractor {
    private static let trackingParams: Set<String> = [
        "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content",
        "spm", "from", "isappinstalled", "chksm", "scene", "mpshare", "srcid",
        "sharer_shareinfo", "sharer_shareinfo_first", "poc_token", "fbclid", "gclid", "vd_source"
    ]

    /// Strips noisy tracking query parameters to save LLM tokens and improve cache hit rates.
    static func cleanURL(_ raw: String) -> String {
        guard var comps = URLComponents(string: raw) else { return raw }
        if let items = comps.queryItems, !items.isEmpty {
            let filtered = items.filter { !trackingParams.contains($0.name.lowercased()) }
            comps.queryItems = filtered.isEmpty ? nil : filtered
        }
        return comps.url?.absoluteString ?? raw
    }

    static func fetchReadableText(from rawURL: String, maxChars: Int = 1400) async -> String? {
        let cleaned = cleanURL(rawURL)
        guard let url = URL(string: cleaned),
              let scheme = url.scheme?.lowercased(), (scheme == "http" || scheme == "https") else {
            return nil
        }

        // Skip binary/media URLs
        let pathExt = url.pathExtension.lowercased()
        let skipExts: Set<String> = ["jpg", "jpeg", "png", "gif", "webp", "mp4", "mov", "mp3", "zip", "ipa", "apk", "exe", "dmg"]
        if skipExts.contains(pathExt) { return nil }

        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
                     forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              data.count <= 2 * 1024 * 1024 else {
            return nil
        }

        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if contentType.contains("pdf") {
            return DocumentExtractor.extractText(data: data, ext: "pdf", maxChars: maxChars)
        }
        guard contentType.isEmpty || contentType.contains("text/") || contentType.contains("html") || contentType.contains("xml") else {
            return nil
        }

        let html = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        return extractReadableFromHTML(html, maxChars: maxChars)
    }

    private static func extractReadableFromHTML(_ html: String, maxChars: Int) -> String? {
        var scope = html
        // Prefer WeChat official account article container (`id="js_content"`) or <article>/<main>
        if let wxBody = extractContainer(in: html, pattern: #"<div[^>]*id=["']js_content["'][^>]*>([\s\S]*?)</div>\s*<script"#) {
            scope = wxBody
        } else if let art = extractContainer(in: html, pattern: #"<article[^>]*>([\s\S]*?)</article>"#) {
            scope = art
        } else if let main = extractContainer(in: html, pattern: #"<main[^>]*>([\s\S]*?)</main>"#) {
            scope = main
        }

        // Remove scripts, styles, nav, footer, noscript
        let noisePatterns = [
            #"<script[\s\S]*?</script>"#,
            #"<style[\s\S]*?</style>"#,
            #"<noscript[\s\S]*?</noscript>"#,
            #"<svg[\s\S]*?</svg>"#,
            #"<nav[\s\S]*?</nav>"#,
            #"<footer[\s\S]*?</footer>"#
        ]
        var cleaned = scope
        for p in noisePatterns {
            cleaned = cleaned.replacingOccurrences(of: p, with: " ", options: [.regularExpression, .caseInsensitive])
        }
        cleaned = cleaned.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        cleaned = DocumentExtractor.decodeHTMLEntities(cleaned)
        cleaned = cleaned.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard cleaned.count >= 40 else { return nil }
        if cleaned.count <= maxChars { return cleaned }
        return String(cleaned.prefix(maxChars)) + "…"
    }

    private static func extractContainer(in html: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              match.numberOfRanges >= 2,
              let range = Range(match.range(at: 1), in: html) else { return nil }
        return String(html[range])
    }
}
