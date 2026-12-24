import Foundation

// MARK: - Protobuf Wire Reader

public enum ProtobufReader {
    public struct Field {
        let number: Int
        let wireType: Int
        let data: Data
    }

    public static func parseLengthDelimited(_ raw: Data) -> [Int: [Data]] {
        var out: [Int: [Data]] = [:]
        raw.withUnsafeBytes { buf in
            let bytes = buf.bindMemory(to: UInt8.self)
            var idx = 0
            let count = bytes.count

            func readVarint() -> UInt64? {
                var result: UInt64 = 0
                var shift: UInt64 = 0
                while idx < count {
                    let b = bytes[idx]
                    idx += 1
                    result |= UInt64(b & 0x7F) << shift
                    if (b & 0x80) == 0 { return result }
                    shift += 7
                    if shift >= 64 { return nil }
                }
                return nil
            }

            while idx < count {
                guard let tag = readVarint(), tag > 0 else { break }
                let fieldNumber = Int(tag >> 3)
                let wireType = Int(tag & 0x07)
                switch wireType {
                case 0: // Varint
                    guard readVarint() != nil else { return }
                case 1: // 64-bit
                    guard idx + 8 <= count else { return }
                    idx += 8
                case 2: // Length-delimited
                    guard let len64 = readVarint(), len64 <= UInt64(count - idx) else { return }
                    let len = Int(len64)
                    let slice = raw.subdata(in: idx..<(idx + len))
                    out[fieldNumber, default: []].append(slice)
                    idx += len
                case 5: // 32-bit
                    guard idx + 4 <= count else { return }
                    idx += 4
                default:
                    return
                }
            }
        }
        return out
    }

    public static func utf8String(_ data: Data?) -> String? {
        guard let data, !data.isEmpty else { return nil }
        guard let s = String(data: data, encoding: .utf8) else { return nil }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - Contact & ChatRoom Parsers

public struct ParsedRemark {
    public let nickname: String?
    public let alias: String?
    public let remark: String?
    public let chatRoomRemark: String?

    public var bestDisplayName: String? {
        remark ?? chatRoomRemark ?? nickname ?? alias
    }
}

public struct ParsedChatRoom {
    public let memberUserNames: [String]
    public let memberDisplayNames: [String: String]

    public init(memberUserNames: [String], memberDisplayNames: [String: String]) {
        self.memberUserNames = memberUserNames
        self.memberDisplayNames = memberDisplayNames
    }
}

public enum WeChatContactParser {
    public static func parseRemark(_ data: Data?) -> ParsedRemark {
        guard let data, !data.isEmpty else {
            return ParsedRemark(nickname: nil, alias: nil, remark: nil, chatRoomRemark: nil)
        }
        let fields = ProtobufReader.parseLengthDelimited(data)
        let nickname = ProtobufReader.utf8String(fields[1]?.first)
        let alias = ProtobufReader.utf8String(fields[2]?.first)
        let remark = ProtobufReader.utf8String(fields[3]?.first)
        let chatRoomRemark = ProtobufReader.utf8String(fields[7]?.first)

        if remark != nil || nickname != nil || chatRoomRemark != nil || alias != nil {
            return ParsedRemark(nickname: nickname, alias: alias, remark: remark, chatRoomRemark: chatRoomRemark)
        }

        // Plain-text fallback when a column isn't protobuf encoded.
        if let plain = ProtobufReader.utf8String(data),
           plain.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0xFFFD }) {
            return ParsedRemark(nickname: plain, alias: nil, remark: nil, chatRoomRemark: nil)
        }
        return ParsedRemark(nickname: nil, alias: nil, remark: nil, chatRoomRemark: nil)
    }

    public static func parseChatRoom(_ data: Data?) -> ParsedChatRoom {
        guard let data, !data.isEmpty else {
            return ParsedChatRoom(memberUserNames: [], memberDisplayNames: [:])
        }

        var candidateStrings: [String] = []
        let fields = ProtobufReader.parseLengthDelimited(data)
        for key in fields.keys.sorted() {
            for item in fields[key] ?? [] {
                if let s = ProtobufReader.utf8String(item) {
                    candidateStrings.append(s)
                }
            }
        }
        if let rawUTF8 = String(data: data, encoding: .utf8) {
            candidateStrings.append(rawUTF8)
        } else {
            let lossy = String(decoding: data, as: UTF8.self)
            if lossy.contains("<RoomData") { candidateStrings.append(lossy) }
        }

        var membersOrdered: [String] = []
        var seenMembers: Set<String> = []
        var displayNames: [String: String] = [:]

        func addMember(_ wxid: String, displayName: String?) {
            let clean = wxid.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return }
            if seenMembers.insert(clean).inserted {
                membersOrdered.append(clean)
            }
            if let dn = displayName?.trimmingCharacters(in: .whitespacesAndNewlines), !dn.isEmpty {
                displayNames[clean] = dn
            }
        }

        // 1. Parse <RoomData> XML if present.
        for s in candidateStrings {
            if let startRange = s.range(of: "<RoomData"),
               let endRange = s.range(of: "</RoomData>", range: startRange.lowerBound..<s.endIndex) {
                let xml = String(s[startRange.lowerBound..<endRange.upperBound])
                let parsed = RoomDataXMLParser.parse(xml)
                for (wxid, dn) in parsed {
                    addMember(wxid, displayName: dn)
                }
                if !membersOrdered.isEmpty { break }
            }
        }

        // 2. Also parse semicolon-separated member wxids (often stored in field 1).
        for s in candidateStrings where s.contains(";") && !s.contains("<") {
            let parts = s.split(separator: ";").map(String.init)
            if parts.count >= 2 {
                for p in parts where p.count <= 64 && !p.contains(" ") {
                    addMember(p, displayName: nil)
                }
            }
        }

        return ParsedChatRoom(memberUserNames: membersOrdered, memberDisplayNames: displayNames)
    }

    /// Parses `dbContactHeadImage` protobuf column from `WCDB_Contact.sqlite` -> `Friend`
    /// to extract the contact or group's small/big avatar URL (e.g. `https://wx.qlogo.cn/...`).
    public static func parseHeadImageURL(_ data: Data?) -> String? {
        guard let data, !data.isEmpty else { return nil }
        let fields = ProtobufReader.parseLengthDelimited(data)
        // Field 2 is typically smallHeadImgUrl, field 3 is bigHeadImgUrl; check preferred order.
        for key in [2, 3, 1, 4] {
            for blob in fields[key] ?? [] {
                if let s = ProtobufReader.utf8String(blob),
                   (s.hasPrefix("https://") || s.hasPrefix("http://")) {
                    return s
                }
            }
        }
        return nil
    }
}

private final class RoomDataXMLParser: NSObject, XMLParserDelegate {
    private var entries: [(String, String?)] = []
    private var currentUserName: String?
    private var currentElement = ""
    private var currentDisplayName = ""

    public static func parse(_ xml: String) -> [(String, String?)] {
        guard let data = xml.data(using: .utf8) else { return [] }
        let delegate = RoomDataXMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.entries
    }

    public func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        currentElement = elementName
        if elementName == "Member" {
            currentUserName = attributeDict["UserName"]
            currentDisplayName = ""
        }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) {
        if currentElement == "DisplayName" {
            currentDisplayName += string
        }
    }

    public func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "Member", let u = currentUserName {
            let dn = currentDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
            entries.append((u, dn.isEmpty ? nil : dn))
            currentUserName = nil
            currentDisplayName = ""
        }
        currentElement = ""
    }
}

// MARK: - Message Cleaning & XML Extraction

public struct CleanedAppMsg {
    public let subType: Int
    public let title: String
    public let des: String
    public let url: String?
    public let sourceName: String?
    public let referSender: String?
    public let referContent: String?
    // <wcpayinfo> fields for transfers (subType 2000): exact amount, status and note
    // are stored in plaintext inside the message XML, unlike red packets.
    public let payFeeDesc: String?
    public let paySubType: Int?
    public let payMemo: String?
}

public enum MessageCleaner {
    public static func decodePayload(text: String?, blob: Data?, compressionType: Int?) -> String {
        if let blob, !blob.isEmpty {
            let info = ZstdHelper.inspectFrame(blob)
            if info.isZstd || (compressionType ?? 0) != 0 {
                switch ZstdHelper.decompressText(from: blob) {
                case .text(let s): return s
                case .needsDictionary(let dictID): return "[压缩消息 需字典#\(dictID)]"
                case .failed: return "[压缩消息解压失败]"
                }
            }
            if let s = String(data: blob, encoding: .utf8) {
                return s
            }
            return String(decoding: blob, as: UTF8.self)
        }
        return text ?? ""
    }

    public struct CleanedResult {
        public let body: String
        public let extractedURL: String?
        public let isLowValueMedia: Bool
    }

    public static func clean(type: Int, content: String, forLLM: Bool) -> CleanedResult? {
        switch type {
        case 1:
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return CleanedResult(body: normalizeWhitespace(trimmed), extractedURL: firstURL(in: trimmed), isLowValueMedia: false)

        case 3:
            return forLLM ? nil : CleanedResult(body: "[图片]", extractedURL: nil, isLowValueMedia: true)

        case 34:
            return CleanedResult(body: "[语音]", extractedURL: nil, isLowValueMedia: true)

        case 42:
            if let nick = attributeValue("nickname", in: content), !nick.isEmpty {
                return CleanedResult(body: "[名片] \(nick)", extractedURL: nil, isLowValueMedia: false)
            }
            return CleanedResult(body: "[名片]", extractedURL: nil, isLowValueMedia: true)

        case 43:
            return forLLM ? nil : CleanedResult(body: "[视频]", extractedURL: nil, isLowValueMedia: true)

        case 47:
            return forLLM ? nil : CleanedResult(body: "[表情]", extractedURL: nil, isLowValueMedia: true)

        case 48:
            let poi = attributeValue("poiname", in: content) ?? attributeValue("label", in: content) ?? ""
            let cleanPoi = poi.trimmingCharacters(in: .whitespacesAndNewlines)
            return CleanedResult(body: cleanPoi.isEmpty ? "[位置]" : "[位置] \(cleanPoi)", extractedURL: nil, isLowValueMedia: false)

        case 49:
            return formatAppMsg(content, forLLM: forLLM)

        case 10000:
            let stripped = stripXMLTags(content)
            guard !stripped.isEmpty else { return nil }
            // Keep meaningful system mentions/notices, drop generic noise for LLM.
            if forLLM && (stripped.contains("撤回了一条消息") || stripped.contains("开启了朋友验证") || stripped.contains("以上是打招呼的内容")) {
                return nil
            }
            return CleanedResult(body: "[系统] \(stripped)", extractedURL: nil, isLowValueMedia: false)

        case 10002:
            return nil // Recall / internal XML sync

        default:
            return nil
        }
    }

    private static func formatAppMsg(_ xml: String, forLLM: Bool) -> CleanedResult? {
        guard let msg = AppMsgXMLParser.parse(xml) else {
            return CleanedResult(body: "[链接/文件]", extractedURL: firstURL(in: xml), isLowValueMedia: false)
        }

        let cleanURL = msg.url?.trimmingCharacters(in: .whitespacesAndNewlines)
        let validURL = (cleanURL?.hasPrefix("http") == true) ? cleanURL : nil

        // Quote reply (subType 57 or refermsg present)
        if msg.subType == 57 || (msg.referContent != nil && !msg.referContent!.isEmpty) {
            let rSender = (msg.referSender?.isEmpty == false) ? msg.referSender! : "前文"
            let rText = normalizeWhitespace(msg.referContent ?? "").prefix(120)
            let replyText = normalizeWhitespace(msg.title)
            guard !replyText.isEmpty else { return nil }
            return CleanedResult(body: "[回复 \(rSender): \(rText)] \(replyText)",
                                 extractedURL: validURL ?? firstURL(in: replyText),
                                 isLowValueMedia: false)
        }

        switch msg.subType {
        case 6: // File
            let title = msg.title.isEmpty ? "未命名文件" : msg.title
            return CleanedResult(body: "[文件] \(title)", extractedURL: validURL, isLowValueMedia: false)
        case 33, 36: // Mini-program
            let src = msg.sourceName.map { "\($0): " } ?? ""
            return CleanedResult(body: "[小程序] \(src)\(msg.title)", extractedURL: validURL, isLowValueMedia: false)
        case 19: // Forwarded chat log
            let desc = msg.des.isEmpty ? "" : " - \(normalizeWhitespace(msg.des).prefix(160))"
            return CleanedResult(body: "[聊天记录] \(msg.title)\(desc)", extractedURL: validURL, isLowValueMedia: false)
        case 2000: // Transfer: <wcpayinfo> carries the exact amount/status/note as plaintext.
            let statusWord: String
            switch msg.paySubType {
            case 1: statusWord = "发起转账"
            case 3: statusWord = "已收款"
            case 4: statusWord = "已退还"
            default: statusWord = msg.title.isEmpty ? "转账" : msg.title
            }
            var body = "[转账] \(statusWord)"
            if let fee = msg.payFeeDesc, !fee.isEmpty { body += " \(fee)" }
            if let memo = msg.payMemo, !memo.isEmpty { body += " 备注：\(normalizeWhitespace(memo))" }
            return CleanedResult(body: body, extractedURL: nil, isLowValueMedia: false)
        case 2001: // Red packet: only the blessing text + send/receive event is visible; the
                   // amount actually grabbed by each person is never stored in the chat DB.
            let blessing = msg.title.isEmpty ? "红包" : normalizeWhitespace(msg.title)
            return CleanedResult(body: "[红包] \(blessing)（具体金额不可见）", extractedURL: nil, isLowValueMedia: false)
        case 8: // Custom emoji
            return forLLM ? nil : CleanedResult(body: "[表情]", extractedURL: nil, isLowValueMedia: true)
        default:
            // WeChat Pay / merchant payment notifications (service-account push) don't have a
            // fixed subType, so fall back to a keyword + amount-pattern match on title/des.
            let haystack = "\(msg.title) \(msg.des)"
            if let amountText = extractPaymentAmount(from: haystack),
               (msg.sourceName?.contains("微信支付") == true
                || haystack.contains("付款") || haystack.contains("收款") || haystack.contains("支付成功")) {
                let label = msg.title.isEmpty ? "微信支付" : normalizeWhitespace(msg.title)
                return CleanedResult(body: "[微信支付] \(label) 金额：\(amountText)", extractedURL: validURL, isLowValueMedia: false)
            }

            var parts: [String] = []
            if !msg.title.isEmpty { parts.append("《\(normalizeWhitespace(msg.title))》") }
            if let s = msg.sourceName, !s.isEmpty { parts.append("(\(s))") }
            if !msg.des.isEmpty && msg.des != msg.title {
                parts.append(String(normalizeWhitespace(msg.des).prefix(140)))
            }
            if let validURL { parts.append(validURL) }
            let text = parts.isEmpty ? "[链接/卡片]" : "[分享] " + parts.joined(separator: " ")
            return CleanedResult(body: text, extractedURL: validURL, isLowValueMedia: false)
        }
    }

    /// Matches "¥12.30" / "￥12.3" / "12.30元" style amounts in payment notification text.
    private static func extractPaymentAmount(from text: String) -> String? {
        let pattern = "[¥￥]\\s?\\d+(?:\\.\\d{1,2})?|\\d+(?:\\.\\d{1,2})?\\s?元"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else { return nil }
        return String(text[range]).trimmingCharacters(in: .whitespaces)
    }

    public static func mergeConsecutive(_ msgs: [Msg], maxGapSeconds: TimeInterval = 120) -> [Msg] {
        var out: [Msg] = []
        for m in msgs {
            if let last = out.last,
               last.sender == m.sender,
               last.isSelf == m.isSelf,
               m.time.timeIntervalSince(last.time) <= maxGapSeconds,
               last.text.count + m.text.count < 600,
               !m.text.hasPrefix("[回复 "),
               !last.text.hasPrefix("[分享]") {
                let mergedURL = last.extractedURL ?? m.extractedURL
                out[out.count - 1] = Msg(
                    localID: m.localID,
                    time: m.time,
                    sender: last.sender,
                    isSelf: last.isSelf,
                    text: last.text + "；" + m.text,
                    extractedURL: mergedURL
                )
            } else {
                out.append(m)
            }
        }
        return out
    }

    private static func normalizeWhitespace(_ s: String) -> String {
        s.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func stripXMLTags(_ s: String) -> String {
        let noTags = s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        return normalizeWhitespace(noTags)
    }

    private static func attributeValue(_ name: String, in xml: String) -> String? {
        let pattern = "\(name)\\s*=\\s*\"([^\"]*)\""
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: xml, range: NSRange(xml.startIndex..., in: xml)),
              let range = Range(match.range(at: 1), in: xml) else { return nil }
        return String(xml[range])
    }

    private static func firstURL(in text: String) -> String? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        return detector.firstMatch(in: text, range: range)?.url?.absoluteString
    }
}

private final class AppMsgXMLParser: NSObject, XMLParserDelegate {
    private var stack: [String] = []
    private var buf = ""

    private var subType = 0
    private var title = ""
    private var des = ""
    private var url = ""
    private var sourceName = ""
    private var referSender = ""
    private var referContent = ""
    private var payFeeDesc = ""
    private var paySubType = 0
    private var payMemo = ""

    public static func parse(_ raw: String) -> CleanedAppMsg? {
        guard let start = raw.range(of: "<msg") ?? raw.range(of: "<appmsg") else { return nil }
        let xml = String(raw[start.lowerBound...])
        guard let data = xml.data(using: .utf8) else { return nil }
        let p = AppMsgXMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = p
        guard parser.parse() || !p.title.isEmpty || !p.referContent.isEmpty else { return nil }
        return CleanedAppMsg(
            subType: p.subType,
            title: p.title.trimmingCharacters(in: .whitespacesAndNewlines),
            des: p.des.trimmingCharacters(in: .whitespacesAndNewlines),
            url: p.url.trimmingCharacters(in: .whitespacesAndNewlines),
            sourceName: p.sourceName.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            referSender: p.referSender.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            referContent: p.referContent.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            payFeeDesc: p.payFeeDesc.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            paySubType: p.paySubType == 0 ? nil : p.paySubType,
            payMemo: p.payMemo.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        )
    }

    public func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        stack.append(elementName)
        buf = ""
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) {
        buf += string
    }

    public func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        let val = buf
        let inRefer = stack.contains("refermsg")
        let inWcPay = stack.contains("wcpayinfo")
        let inAppMsg = stack.contains("appmsg")

        if inRefer {
            if elementName == "displayname" { referSender += val }
            else if elementName == "content" { referContent += val }
        } else if inWcPay {
            switch elementName {
            case "paysubtype":
                if paySubType == 0, let n = Int(val.trimmingCharacters(in: .whitespacesAndNewlines)) { paySubType = n }
            case "feedesc":
                if payFeeDesc.isEmpty { payFeeDesc = val }
            case "pay_memo":
                if payMemo.isEmpty { payMemo = val }
            default: break
            }
        } else if inAppMsg {
            switch elementName {
            case "type":
                if subType == 0, let n = Int(val.trimmingCharacters(in: .whitespacesAndNewlines)) { subType = n }
            case "title":
                if title.isEmpty { title = val }
            case "des":
                if des.isEmpty { des = val }
            case "url":
                if url.isEmpty { url = val }
            case "sourcedisplayname":
                if sourceName.isEmpty { sourceName = val }
            default: break
            }
        } else if elementName == "appname" && sourceName.isEmpty {
            sourceName = val
        }

        if !stack.isEmpty { stack.removeLast() }
        buf = ""
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
