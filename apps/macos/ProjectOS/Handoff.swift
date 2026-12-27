import Foundation

struct HandoffScope: Equatable, Sendable {
    var notes = false
    var prompt = false
    var links = false
    enum Selection: Hashable, Sendable { case latest, single(UUID), all }
    var selection = Selection.latest
    var promptID: UUID?

    func selectedPrompt(in detail: Detail) -> PromptInfo? {
        guard prompt else { return nil }
        guard let promptID else { return detail.prompts.first }
        return detail.prompts.first { $0.id == promptID }
    }

    func matches(_ response: PromptVersion?, in detail: Detail) -> Bool {
        guard let selected = selectedPrompt(in: detail), let response else { return false }
        return selected.matches(response, in: detail)
    }

    func includedNotes(_ history: [Note]) -> [Note] {
        guard notes else { return [] }
        switch selection {
        case .latest: return Array(history.prefix(1))
        case let .single(id): return history.filter { $0.id == id }
        case .all: return history
        }
    }
}

enum Handoff {
    private static let credential = #"(?i)(?:\b(?:sb_secret_|sk-|sk_live_|rk_live_|gh[pousr]_|github_pat_|npm_|xox[baprs]-|AIza)[a-z0-9_-]{16,}|\bAKIA[A-Z0-9]{16}\b|\bbearer\s+[a-z0-9._~+/=-]{16,}|\beyJ[a-z0-9_-]{8,}\.[a-z0-9_-]{8,}\.[a-z0-9_-]{8,}|-----BEGIN (?:[A-Z0-9]+ )?PRIVATE KEY-----|(?:api[_-]?key|(?:auth|id|access|refresh)[_-]?token|client[_-]?secret|secret[_-]?access[_-]?key|password|passwd)["']?\s*[:=]\s*["']?[a-z0-9_+./=-]{20,}|\b[a-z][a-z0-9+.-]{0,31}://[^\s/?#@]*:[^\s/?#@]+@)"#

    private static let credentialPattern = try? NSRegularExpression(pattern: credential)

    static func containsCredential(_ value: Value) -> Bool {
        switch value {
        case let .text(text):
            credentialPattern?
                .firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil || credentialPattern ==
                nil
        case let .list(strings): strings.contains { containsCredential(.text($0)) }
        case let .object(object): object.values.contains(where: containsCredential)
        default: false
        }
    }

    static func text(_ detail: Detail, scope: HandoffScope = .init(), prompt: PromptVersion? = nil) -> String {
        let p = detail.project
        var sections: [String?] = ["# " + p.name, p.description, "Status · " + p.status.rawValue,
                                   p.stack.isEmpty ? nil : "Stack · " + p.stack.joined(separator: ", "),
                                   p.next_action.map { "## Next Action\n" + $0 }]
        let included = scope.includedNotes(detail.notes)
        if !included.isEmpty {
            let notes = included
                .map { [$0.note_date, $0.title, $0.body].compactMap { $0 }.joined(separator: "\n") }
            sections.append("## Notes\n" + notes.joined(separator: "\n\n"))
        }
        if let prompt, scope.matches(prompt, in: detail) {
            let version = detail.prompts.count > 1 ? " · Version \(prompt.version)" : ""
            sections.append("## Master Prompt" + version + "\n" + prompt.body)
        }
        if scope.links {
            var links = detail.links.map { ($0.label, $0.url) }
            links += detail.repositories.map { ($0.label, $0.url) }
            for release in detail.releases {
                if let url = release.url {
                    links.append((release.label, url))
                }
            }
            if !links.isEmpty {
                sections.append("## Links\n" + links.map { "- " + $0.0 + " · " + $0.1 }.joined(separator: "\n"))
            }
        }
        return redact(sections.compactMap { $0 }.joined(separator: "\n\n"), links: scope.links)
    }

    // Match complete targets, including parentheses inside Markdown links.
    // Only opted-in, validated HTTP(S) paths may leave the preview. Keep
    // closing Markdown punctuation separate from the query and fragment.
    private static func previewLink(_ raw: Substring, links: Bool) -> String {
        var value = raw
        while let last = value.last, ".,;!".contains(last) {
            value.removeLast()
        }
        var excess = value.reduce(0) { $0 + ($1 == ")" ? 1 : $1 == "(" ? -1 : 0) }
        while excess > 0, value.last == ")" {
            value.removeLast()
            excess -= 1
        }
        let suffix = raw[value.endIndex...]
        let address = String(value)
        guard links, webURL(address) != nil, !containsCredential(.text(address)) else {
            return "[link omitted]" + suffix
        }
        let clean = String(value.prefix { $0 != "?" && $0 != "#" })
        guard let scheme = clean.range(of: "://") else { return "[link omitted]" + suffix }
        let destination = clean[scheme.upperBound...]
        if destination.range(
            of: #"(?:[a-z][a-z0-9+.-]{0,31}://|mailto:|@|%40)"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil ||
            clean.range(of: credentialLine, options: [.regularExpression, .caseInsensitive]) != nil
        {
            return "[link omitted]" + suffix
        }
        return clean + suffix
    }

    // Use one pass so paths in safe links (such as /home/ or /users/) are
    // never mistaken for a local folder. A secret assignment masks its value.
    private static let privateLink = #"(?:https?://|\b(?!file:)[a-z][a-z0-9+.-]{0,31}://|(?<![\w:/])//|\b(?:mailto:|www\.|(?:git|hg)@)|(?<![\p{L}\p{N}\p{M}._%+'-])[\p{L}\p{N}\p{M}._%+'-]{1,128}@[\p{L}\p{N}\p{M}-]{1,63}(?:\.[\p{L}\p{N}\p{M}-]{1,63})+|(?<![\w.-])(?:[a-z0-9-]{1,63}\.){1,16}(?:[a-z]{2,63}(?=[/?#]|:[0-9])|(?:com|org|net|edu|gov|io|dev|test|invalid|internal|local)\b))[^\s<>]*"#
    private static let devicePath = #"(?:\bfile:\/|(?:~[\w.-]*|\.\.?|/Users|/Volumes|/home|/private|/tmp|/var|/opt|/etc|/usr|/Library|/Applications|/mnt|/srv)/|\b[A-Za-z]:[\\/]|\\\\[^\s\\]+\\|(?<![\w:/])/(?!/)[^\s/]+/)[^\r\n]*"#
    private static let credentialLine = #"(?:(?:\b|_)(?:password|passwd|secret|token|api[_-]?key|authorization|access[_-]?key|(?:auth|id|access|refresh)[_-]?token|client[_-]?secret|secret[_-]?access[_-]?key)["']?\s*[:=]\s*|\bbearer\s+|\b(?:sb_secret_|sk-|sk_live_|rk_live_|gh[pousr]_|github_pat_|npm_|xox[baprs]-|AKIA[A-Z0-9]{16}|AIza[a-z0-9_-]{16,}|eyJ[A-Za-z0-9_-]+\.))[^\r\n]*"#
    private static let sensitiveText = try? NSRegularExpression(
        pattern: "(" + privateLink + ")|(" + devicePath + ")|" + credentialLine, options: .caseInsensitive
    )

    static func redact(_ text: String, links: Bool) -> String {
        let content = text.replacingOccurrences(
            of: #"(?i)-----BEGIN (?:[A-Z0-9]+ )?PRIVATE KEY-----[\s\S]*?(?:-----END (?:[A-Z0-9]+ )?PRIVATE KEY-----|$)"#,
            with: "[credential removed]", options: .regularExpression
        )
        guard let sensitiveText else { return "" }
        var result = ""
        var start = content.startIndex
        for match in sensitiveText.matches(in: content, range: NSRange(content.startIndex..., in: content)) {
            guard let range = Range(match.range, in: content) else { return "" }
            result += content[start ..< range.lowerBound]
            if match.range(at: 1).location != NSNotFound {
                result += previewLink(content[range], links: links)
            } else {
                result += match.range(at: 2).location != NSNotFound ? "[local path removed]" : "[credential removed]"
            }
            start = range.upperBound
        }
        result += content[start...]
        return result
    }
}
