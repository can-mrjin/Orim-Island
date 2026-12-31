import Foundation

/// What a session card leads with.
///
/// By default a card leads with the project folder and appends the session
/// title (`#title`). With "Show project name" off — screen sharing, demos,
/// client work — no folder name may appear on the card, so the title moves
/// into the lead slot, and a session without a title falls back to the agent's
/// name rather than to the folder it was supposed to hide.
public struct SessionHeadline: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// The project folder (clickable: reveals the folder in Finder).
        case project
        /// The session's own title (Claude custom/AI title, Codex thread name…).
        case sessionTitle
        /// No title yet — the agent's display name ("Claude", "Codex"…).
        case agent
    }

    public let text: String
    public let kind: Kind
    /// Session title rendered after the lead as `#title`; nil when the title
    /// already *is* the lead.
    public let trailingSessionLabel: String?

    public init(text: String, kind: Kind, trailingSessionLabel: String?) {
        self.text = text
        self.kind = kind
        self.trailingSessionLabel = trailingSessionLabel
    }

    /// Short context line for places outside the card (collapsed bar, question
    /// card header) that show the project folder today. Returns nil when there
    /// is nothing to show, so callers can drop the element entirely.
    public static func contextLabel(
        projectName: String?,
        sessionLabel: String?,
        showProjectName: Bool
    ) -> String? {
        showProjectName ? projectName : sessionLabel
    }
}

extension SessionSnapshot {
    public func headline(showProjectName: Bool) -> SessionHeadline {
        if showProjectName {
            return SessionHeadline(
                text: projectDisplayName,
                kind: .project,
                trailingSessionLabel: sessionLabel
            )
        }
        if let sessionLabel {
            return SessionHeadline(text: sessionLabel, kind: .sessionTitle, trailingSessionLabel: nil)
        }
        return SessionHeadline(text: sourceLabel, kind: .agent, trailingSessionLabel: nil)
    }
}

/// Filters CLI-internal status/interrupt markers and compacts long user prompts
/// into clean card headlines and preview lines.
public enum SessionTextSanitizer {
    /// Returns true when `text` is a synthetic CLI interrupt/control placeholder
    /// rather than a real user prompt (e.g. `[Request interrupted by user for tool use]`).
    public static func isInternalPlaceholder(_ text: String?) -> Bool {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return false
        }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("[request interrupted by user") && lower.hasSuffix("]") {
            return true
        }
        if lower == "[tool use interrupted]" || lower == "<user-prompt-submit-hook>" {
            return true
        }
        return false
    }

    /// Returns a flattened single-line preview when `text` contains real content,
    /// or nil when blank or an internal CLI placeholder.
    public static func cleanedPreviewText(_ text: String?) -> String? {
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              !isInternalPlaceholder(raw) else {
            return nil
        }
        var s = raw
        // Strip leading `@[Quote]` / `@[...]` attachment tags
        while s.hasPrefix("@[") {
            if let closeIdx = s.firstIndex(of: "]") {
                s = String(s[s.index(after: closeIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                break
            }
        }
        // Strip markdown table alignment lines (e.g. |---|---:|) and convert pipes to spaces
        let cleanedLines = s.components(separatedBy: .newlines).compactMap { line -> String? in
            var l = line.trimmingCharacters(in: .whitespaces)
            guard !l.isEmpty else { return nil }
            while l.hasPrefix(">") || l.hasPrefix("#") {
                l.removeFirst()
                l = l.trimmingCharacters(in: .whitespaces)
            }
            guard !l.isEmpty else { return nil }
            // Drop pure table separator rows like |---|---| or ---|---
            let nonTableChars = l.replacingOccurrences(of: "|", with: "")
                .replacingOccurrences(of: "-", with: "")
                .replacingOccurrences(of: ":", with: "")
                .trimmingCharacters(in: .whitespaces)
            if nonTableChars.isEmpty { return nil }
            if l.contains("|") {
                l = l.replacingOccurrences(of: "|", with: " ")
            }
            return l
        }
        var joined = cleanedLines.joined(separator: " ")
        for marker in ["**", "__", "`"] {
            joined = joined.replacingOccurrences(of: marker, with: "")
        }
        let collapsed = joined
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed.isEmpty ? nil : collapsed
    }

    /// Returns cleaned preview text unless it duplicates the displayed title.
    public static func deduplicatedPreview(_ preview: String?, againstTitle title: String?) -> String? {
        guard let cleaned = cleanedPreviewText(preview) else { return nil }
        guard let titleRaw = title?.trimmingCharacters(in: .whitespacesAndNewlines),
              !titleRaw.isEmpty else {
            return cleaned
        }
        let normPreview = cleaned.lowercased()
        var normTitle = titleRaw.lowercased()
        if normTitle.hasSuffix("…") {
            normTitle = String(normTitle.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if normTitle.hasSuffix("...") {
            normTitle = String(normTitle.dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if !normTitle.isEmpty && (normPreview == normTitle || (normTitle.count >= 8 && normPreview.hasPrefix(normTitle))) {
            return nil
        }
        return cleaned
    }

    /// Derives a concise headline fallback from the user's prompt when the
    /// session has no explicit title, stripping leading markdown `#` prefixes.
    public static func fallbackPromptHeadline(_ prompt: String?, maxLength: Int = 34) -> String? {
        guard var cleaned = cleanedPreviewText(prompt), maxLength > 1 else { return nil }
        while cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        if cleaned.count <= maxLength {
            return cleaned
        }
        return cleaned.prefix(maxLength - 1).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
}
