import Foundation
import Vision
import ImageIO

/// On-device OCR for WeChat chat images (Type == 3) using Apple's Vision framework.
/// 100% offline/local — private chat photos are never uploaded to external vision APIs.
enum ImageOCR {
    static func recognizeText(from imageData: Data, maxChars: Int = 260) -> String? {
        guard imageData.count >= 16 else { return nil }
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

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
