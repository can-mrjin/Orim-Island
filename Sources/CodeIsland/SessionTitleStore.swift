import Foundation
import CodeIslandCore

struct ResolvedSessionTitle: Sendable, Equatable {
    let title: String
    let source: SessionTitleSource
}

enum SessionTitleStore {
    static func supports(provider: String) -> Bool {
        switch provider {
        case "codex", "claude", "google-antigravity":
            return true
        default:
            return false
        }
    }

    static func title(for sessionId: String, provider: String, cwd: String? = nil) -> ResolvedSessionTitle? {
        switch provider {
        case "codex":
            guard let title = codexThreadName(sessionId: sessionId) else { return nil }
            return ResolvedSessionTitle(title: title, source: .codexThreadName)
        case "claude":
            return claudeTitle(sessionId: sessionId, cwd: cwd)
        case "google-antigravity":
            return antigravityTitle(sessionId: sessionId)
        default:
            return nil
        }
    }

    /// Reads Antigravity's annotation pbtxt title (`~/.gemini/antigravity/annotations/<id>.pbtxt`)
    /// so Antigravity cards show their conversation title even before Sidebar AX backfill runs.
    static func antigravityTitle(
        sessionId: String,
        annotationsDir: String = NSHomeDirectory() + "/.gemini/antigravity/annotations"
    ) -> ResolvedSessionTitle? {
        let trimmedId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedId.isEmpty,
              !trimmedId.contains("/"),
              !trimmedId.contains("..") else { return nil }
        let path = (annotationsDir as NSString).appendingPathComponent("\(trimmedId).pbtxt")
        guard let raw = try? String(contentsOfFile: path, encoding: .utf8),
              let title = parseAntigravityAnnotationTitle(in: raw) else {
            return nil
        }
        return ResolvedSessionTitle(title: title, source: .antigravityAnnotation)
    }

    static func parseAntigravityAnnotationTitle(in pbtxt: String) -> String? {
        guard let keyRange = pbtxt.range(of: "title:\"") else { return nil }
        let slice = pbtxt[keyRange.upperBound...]
        var rawBytes: [UInt8] = []
        var idx = slice.startIndex
        while idx < slice.endIndex {
            let ch = slice[idx]
            if ch == "\"" { break }
            if ch == "\\" {
                let nextIdx = slice.index(after: idx)
                guard nextIdx < slice.endIndex else { break }
                let esc = slice[nextIdx]
                if esc >= "0" && esc <= "3" {
                    let thirdIdx = slice.index(nextIdx, offsetBy: 2, limitedBy: slice.endIndex)
                    if let thirdIdx, thirdIdx < slice.endIndex {
                        let octStr = String(slice[nextIdx...thirdIdx])
                        if octStr.count == 3,
                           octStr.allSatisfy({ $0 >= "0" && $0 <= "7" }),
                           let byte = UInt8(octStr, radix: 8) {
                            rawBytes.append(byte)
                            idx = slice.index(after: thirdIdx)
                            continue
                        }
                    }
                }
                switch esc {
                case "n": rawBytes.append(UInt8(ascii: "\n"))
                case "t": rawBytes.append(UInt8(ascii: "\t"))
                case "\"": rawBytes.append(UInt8(ascii: "\""))
                case "\\": rawBytes.append(UInt8(ascii: "\\"))
                default: rawBytes.append(contentsOf: String(esc).utf8)
                }
                idx = slice.index(after: nextIdx)
                continue
            }
            rawBytes.append(contentsOf: String(ch).utf8)
            idx = slice.index(after: idx)
        }
        guard let decoded = String(bytes: rawBytes, encoding: .utf8) else { return nil }
        let title = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }

    static func codexThreadName(sessionId: String) -> String? {
        // Each Codex root (CODEX_HOME / account) keeps its own thread index.
        for root in SessionDiscovery.codexStateRoots() {
            let path = root + "/session_index.jsonl"
            guard let contents = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            if let title = try? codexThreadName(sessionId: sessionId, indexContents: contents) {
                return title
            }
        }
        return nil
    }

    static func codexThreadName(sessionId: String, indexContents: String) throws -> String? {
        struct Entry: Decodable {
            let id: String
            let thread_name: String?
            let updated_at: String?
        }

        let decoder = JSONDecoder()
        let iso8601 = ISO8601DateFormatter()
        var latestMatch: (updatedAt: Date, title: String)?

        for line in indexContents.split(whereSeparator: \.isNewline) {
            guard let data = String(line).data(using: .utf8),
                  let entry = try? decoder.decode(Entry.self, from: data),
                  entry.id == sessionId,
                  let rawTitle = entry.thread_name?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawTitle.isEmpty
            else {
                continue
            }

            let updatedAt = entry.updated_at.flatMap(iso8601.date(from:)) ?? .distantPast
            if let latestMatch, latestMatch.updatedAt > updatedAt {
                continue
            }

            latestMatch = (updatedAt, rawTitle)
        }

        return latestMatch?.title
    }

    static func claudeTitle(sessionId: String, cwd: String?) -> ResolvedSessionTitle? {
        guard let cwd else { return nil }

        let projectDir = cwd.claudeProjectDirEncoded()
        // The transcript sits under whichever config dir (account) ran it.
        guard let path = ClaudeConfigPaths.transcriptPath(projectDir: projectDir, sessionId: sessionId),
              let handle = FileHandle(forReadingAtPath: path) else {
            return nil
        }
        defer { handle.closeFile() }

        let fileSize = handle.seekToEndOfFile()
        let readSize: UInt64 = min(fileSize, 65536)

        handle.seek(toFileOffset: 0)
        let headData = handle.readData(ofLength: Int(readSize))

        let tailData: Data
        if fileSize > readSize {
            handle.seek(toFileOffset: fileSize - readSize)
            tailData = handle.readDataToEndOfFile()
        } else {
            tailData = headData
        }

        guard let head = String(data: headData, encoding: .utf8),
              let tail = String(data: tailData, encoding: .utf8)
        else {
            return nil
        }

        let tailTitles = latestClaudeTitles(in: tail)
        let headTitles = latestClaudeTitles(in: head)

        if let customTitle = tailTitles.custom ?? headTitles.custom {
            return ResolvedSessionTitle(title: customTitle, source: .claudeCustomTitle)
        }
        if let aiTitle = tailTitles.ai ?? headTitles.ai {
            return ResolvedSessionTitle(title: aiTitle, source: .claudeAiTitle)
        }
        return nil
    }

    private static func latestClaudeTitles(in contents: String) -> (custom: String?, ai: String?) {
        var latestCustomTitle: String?
        var latestAiTitle: String?

        for line in contents.split(whereSeparator: \.isNewline) {
            guard let data = String(line).data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = json["type"] as? String
            else {
                continue
            }

            switch type {
            case "custom-title":
                if let title = trimmedTitle(json["customTitle"]) {
                    latestCustomTitle = title
                }
            case "ai-title":
                if let title = trimmedTitle(json["aiTitle"]) {
                    latestAiTitle = title
                }
            default:
                continue
            }
        }

        return (latestCustomTitle, latestAiTitle)
    }

    private static func trimmedTitle(_ value: Any?) -> String? {
        guard let raw = value as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
