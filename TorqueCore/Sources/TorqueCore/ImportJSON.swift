import Foundation

/// ChatGPT, Claude und Day One.
enum ImportJSON {
    typealias Object = [String: Any]
    struct Found { var chats: [ImportedChat] = []; var entries: [ImportedEntry] = []; var skipped = 0; var known = false }

    static func read(_ data: Data) throws -> Found {
        var out = Found()
        // Listen stückweise lesen: spart Speicher, und ein kaputtes Gespräch verdirbt nicht den Rest.
        if let ranges = elements(data) {
            for range in ranges {
                pooled {
                    guard let o = try? JSONSerialization.jsonObject(with: data.subdata(in: range)) as? Object else { out.skipped += 1; return }
                    add(o, to: &out)
                }
            }
            if ranges.isEmpty { out.known = true }
            // Eine Liste ohne ein einziges Gespräch ist eine andere Datei des Exports.
            if !out.known { out.skipped = 0 }
        } else {
            guard let o = try? JSONSerialization.jsonObject(with: data) as? Object else { throw ImportError.unknown }
            if let list = o["entries"] as? [Object], o["metadata"] != nil || list.first?["creationDate"] != nil {
                out.known = true
                for e in list { if let entry = dayOne(e) { out.entries.append(entry) } else { out.skipped += 1 } }
            } else { add(o, to: &out) }
        }
        return out
    }

    private static func add(_ o: Object, to out: inout Found) {
        let chat: ImportedChat?
        if o["mapping"] is Object { chat = chatGPT(o) } else if o["chat_messages"] is [Any] { chat = claude(o) } else { return }
        out.known = true
        if let chat { out.chats.append(chat) } else { out.skipped += 1 }
    }

    private static func pooled(_ work: () -> Void) {
        #if canImport(ObjectiveC)
        autoreleasepool(invoking: work)
        #else
        work()
        #endif
    }

    /// Bereiche der Elemente einer Liste auf oberster Ebene. nil, wenn die Datei keine vollständige Liste ist.
    static func elements(_ data: Data) -> [Range<Int>]? {
        data.withUnsafeBytes { (b: UnsafeRawBufferPointer) -> [Range<Int>]? in
            var i = b.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
            func skipSpace() { while i < b.count, b[i] == 32 || (9...13).contains(b[i]) { i += 1 } }
            skipSpace()
            guard i < b.count, b[i] == UInt8(ascii: "[") else { return nil }
            i += 1
            var out: [Range<Int>] = [], depth = 0, inString = false
            skipSpace()
            var start = i
            while i < b.count {
                let c = b[i]
                if inString {
                    if c == UInt8(ascii: "\\") { i += 1 } else if c == UInt8(ascii: "\"") { inString = false }
                } else {
                    switch c {
                    case UInt8(ascii: "\""): inString = true
                    case UInt8(ascii: "{"), UInt8(ascii: "["): depth += 1
                    case UInt8(ascii: ","), UInt8(ascii: "]"):
                        if depth == 0 {
                            if i > start { out.append(data.startIndex + start ..< data.startIndex + i) }
                            if c == UInt8(ascii: "]") { return out }
                            start = i + 1
                        } else if c == UInt8(ascii: "]") { depth -= 1 }
                    case UInt8(ascii: "}"): depth -= 1
                    default: break
                    }
                }
                i += 1
            }
            return nil
        }
    }

    // MARK: ChatGPT

    /// Gespräche sind ein Baum. Gezeigt wird der Ast, der bei `current_node` endet.
    private static func chatGPT(_ o: Object) -> ImportedChat? {
        guard let map = o["mapping"] as? [String: Object], let source = (o["conversation_id"] ?? o["id"]) as? String else { return nil }
        let created = seconds(o["create_time"]) ?? Date(timeIntervalSince1970: 0)
        var node = (o["current_node"] as? String).flatMap { map[$0] == nil ? nil : $0 } ?? newestLeaf(map)
        var path: [Object] = [], seen = Set<String>()
        while let id = node, seen.insert(id).inserted, let n = map[id] {
            if let m = n["message"] as? Object { path.append(m) }
            node = n["parent"] as? String
        }
        var messages: [ImportedChat.Message] = [], date = created
        for m in path.reversed() {
            guard let role = (m["author"] as? Object)?["role"] as? String, role == "user" || role == "assistant" else { continue }
            let meta = m["metadata"] as? Object ?? [:], target = m["recipient"] as? String ?? "all"
            // Systemtexte und Werkzeugaufrufe sind im Original auch nicht zu sehen.
            if target != "all" || meta["is_visually_hidden_from_conversation"] as? Bool == true { continue }
            if let weight = m["weight"] as? NSNumber, weight.doubleValue == 0 { continue }
            guard let content = m["content"] as? Object, let text = chatGPTText(content), let id = m["id"] as? String else { continue }
            date = seconds(m["create_time"]) ?? date
            messages.append(.init(id: StableID.make("chatgpt", source, id), mine: role == "user", text: text, date: date, model: meta["model_slug"] as? String ?? ""))
        }
        return chat("ChatGPT", id: StableID.make("chatgpt", source), title: o["title"] as? String, created: created, updated: seconds(o["update_time"]), messages)
    }

    private static func newestLeaf(_ map: [String: Object]) -> String? {
        func time(_ n: Object) -> Double { seconds((n["message"] as? Object)?["create_time"])?.timeIntervalSince1970 ?? 0 }
        let leaves = map.filter { ($0.value["children"] as? [Any])?.isEmpty ?? true }
        return leaves.max { (time($0.value), $0.key) < (time($1.value), $1.key) }?.key
    }

    private static func chatGPTText(_ content: Object) -> String? {
        guard ["text", "multimodal_text"].contains(content["content_type"] as? String), let parts = content["parts"] as? [Any] else { return nil }
        let pieces = parts.compactMap { part -> String? in
            if let s = part as? String { return s }
            guard let o = part as? Object else { return nil }
            // Gesprochenes liegt als Mitschrift bei, Bilder nur als Verweis.
            return o["text"] as? String ?? (o["content_type"] as? String == "image_asset_pointer" ? "[Bild]" : nil)
        }
        // Quellenmarken stehen als private Unicode-Zeichen im Text.
        let text = pieces.joined(separator: "\n\n").replacing(#/\u{E200}[^\u{E201}]*\u{E201}/#, with: "")
        return filled(text)
    }

    // MARK: Claude

    private static func claude(_ o: Object) -> ImportedChat? {
        guard let source = o["uuid"] as? String, let list = o["chat_messages"] as? [Object] else { return nil }
        let created = iso(o["created_at"]) ?? Date(timeIntervalSince1970: 0)
        var messages: [ImportedChat.Message] = [], date = created
        for (i, m) in list.enumerated() {
            let blocks = (m["content"] as? [Object] ?? []).filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }
            let files = ((m["attachments"] as? [Object] ?? []) + (m["files"] as? [Object] ?? [])).compactMap { $0["file_name"] as? String }
            let body = filled(blocks.joined(separator: "\n\n")) ?? filled(m["text"] as? String ?? "")
            date = iso(m["created_at"]) ?? date
            guard let text = filled(([body].compactMap { $0 } + files.map { "[Anhang: \($0)]" }).joined(separator: "\n\n")) else { continue }
            let id = StableID.make("claude", source, m["uuid"] as? String ?? String(i))
            messages.append(.init(id: id, mine: m["sender"] as? String == "human", text: text, date: date, model: ""))
        }
        return chat("Claude", id: StableID.make("claude", source), title: o["name"] as? String, created: created, updated: iso(o["updated_at"]), messages)
    }

    private static func chat(_ origin: String, id: UUID, title: String?, created: Date, updated: Date?, _ messages: [ImportedChat.Message]) -> ImportedChat? {
        guard let last = messages.last else { return nil }
        let name = filled(title ?? "") ?? ImportText.headline(messages[0].text)
        return ImportedChat(id: id, title: String(name.prefix(120)), created: created, updated: updated ?? last.date, messages: messages, origin: origin)
    }

    // MARK: Day One

    private static func dayOne(_ o: Object) -> ImportedEntry? {
        guard let source = o["uuid"] as? String, let date = iso(o["creationDate"]) else { return nil }
        var text = (o["text"] as? String ?? "").replacing(#/!\[[^\]]*\]\(dayone[^)]*\)/#, with: "")
        // Day One maskiert Satzzeichen für Markdown.
        text = text.replacing(#/\\([!-\/:-@\[-`{-~])/#) { String($0.1) }
        guard var body = filled(text) else { return nil }
        let title = ImportText.headline(body)
        if let tags = o["tags"] as? [String], !tags.isEmpty { body += "\n\n" + tags.map { "#" + $0.replacingOccurrences(of: " ", with: "-") }.joined(separator: " ") }
        return ImportedEntry(id: StableID.make("dayone", source), date: date, title: title, text: body)
    }

    // MARK: Hilfen

    private static func filled(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
    private static func seconds(_ v: Any?) -> Date? { (v as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } }
    private static func iso(_ v: Any?) -> Date? { (v as? String).flatMap { ImportDate.parse($0) } }
}
