import SwiftUI

struct MarkdownNote: View {
    let bodyText: String

    struct Block: Identifiable {
        enum Style: Equatable {
            case paragraph, heading(Int), quote, item(String), task(Bool), code, divider
        }

        let id: Int
        let text: String
        let style: Style
    }

    // Keep the source intact for editing. Interpret block markers separately
    // so the system's inline parser can preserve literal line breaks.
    static func blocks(_ markdown: String) -> [Block] {
        var parts: [Block] = []
        var lines: [String] = []
        var fence: String?
        func append(_ style: Block.Style, _ text: String) {
            parts.append(Block(id: parts.count, text: text, style: style))
        }
        func flush() {
            if !lines.isEmpty || fence != nil {
                append(fence == nil ? .paragraph : .code, lines.joined(separator: "\n"))
                lines.removeAll(keepingCapacity: true)
            }
        }
        let source = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        for line in source.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let current = fence {
                if trimmed.count >= current.count && trimmed.allSatisfy({ $0 == current.first }) {
                    flush()
                    fence = nil
                } else {
                    lines.append(line)
                }
            } else if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flush()
                fence = String(trimmed.prefix { $0 == trimmed.first })
            } else if let (style, content) = marker(trimmed) {
                flush()
                append(style, content)
            } else {
                lines.append(line)
            }
        }
        flush()
        return parts
    }

    private static func marker(_ text: String) -> (Block.Style, String)? {
        if ["---", "***", "___"].contains(text) {
            return (.divider, "")
        }
        guard let space = text.firstIndex(of: " ") else { return nil }
        let prefix = text[..<space]
        let content = String(text[text.index(after: space)...])
        if (1 ... 6).contains(prefix.count), prefix.allSatisfy({ $0 == "#" }) {
            return (.heading(prefix.count), content)
        }
        if prefix == ">" {
            return (.quote, content)
        }
        if prefix == "-" || prefix == "*" || prefix == "+" {
            if content.hasPrefix("[ ] ") || content.hasPrefix("[x] ") || content.hasPrefix("[X] ") {
                return (.task(!content.hasPrefix("[ ] ")), String(content.dropFirst(4)))
            }
            return (.item("•"), content)
        }
        if (2 ... 10).contains(prefix.count), prefix.last == "." || prefix.last == ")",
           prefix.dropLast().allSatisfy(\.isNumber)
        {
            return (.item(String(prefix)), content)
        }
        return nil
    }

    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false, interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        guard var parsed = try? AttributedString(markdown: text, options: options)
        else { return AttributedString(text) }
        // Preserve image descriptions without giving Text a remote resource.
        parsed.imageURL = nil
        for run in parsed.runs {
            if let url = run.link, webURL(url.absoluteString) == nil {
                parsed[run.range].link = nil
            }
        }
        return parsed
    }

    @ViewBuilder private func render(_ block: Block) -> some View {
        switch block.style {
        case .code:
            ScrollView(.horizontal) {
                Text(verbatim: block.text).font(.system(.callout, design: .monospaced)).fixedSize()
            }.padding(9).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 7))
        case .paragraph:
            Text(Self.inline(block.text))
        case let .heading(level):
            Text(Self.inline(block.text)).font(level == 1 ? .title2 : level == 2 ? .title3 : .headline)
                .fontWeight(.semibold).accessibilityAddTraits(.isHeader)
        case .quote:
            Text(Self.inline(block.text)).foregroundStyle(.secondary).padding(.leading, 11)
                .overlay(alignment: .leading) { Capsule().fill(.tertiary).frame(width: 3) }
        case let .item(marker):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: marker).foregroundStyle(.secondary)
                Text(Self.inline(block.text))
            }
        case let .task(done):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: done ? "checkmark.square" : "square")
                    .foregroundStyle(.secondary).accessibilityLabel(done ? "Checked" : "Unchecked")
                Text(Self.inline(block.text))
            }
        case .divider: Divider()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Self.blocks(bodyText)) { block in
                render(block).fixedSize(horizontal: false, vertical: true)
            }
        }
        .lineSpacing(3)
        .environment(\.openURL, OpenURLAction { url in
            webURL(url.absoluteString) == nil ? .discarded : .systemAction
        })
    }
}

struct PromptSheet: View {
    @Environment(Workspace.self) private var model
    let prompt: PromptVersion
    @State private var copied = false
    private var current: Bool {
        model.detail?.prompts.first?.id == prompt.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Master Prompt · Version \(prompt.version)").font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if current {
                    Text("Current").foregroundStyle(.green)
                }
            }
            Text([prompt.tool, Day.event(prompt.created_at)?.formatted()].compactMap { $0 }
                .joined(separator: " · "))
                .foregroundStyle(.secondary)
            if let summary = prompt.summary {
                Text(summary)
            }
            ScrollView {
                Text(verbatim: prompt.body)
                    .font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading).padding(12)
            }
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Button(current ? "Revise…" : "Restore as New Version…") {
                    guard let detail = model.detail else { return }
                    let draft = Draft(.prompts, in: detail, changes: [
                        "body": .text(prompt.body), "tool": .optional(prompt.tool),
                        "summary": current ? .null : .text("Restored from version \(prompt.version)")
                    ])
                    model.promptPreview = nil
                    Task { @MainActor in
                        await Task.yield()
                        if model.account != nil {
                            model.edit(draft)
                        }
                    }
                }
                Spacer()
                Button(copied ? "Copied" : "Copy Prompt", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    copied = model.copy(prompt.body, message: "Prompt copied")
                }
                Button("Done") { model.promptPreview = nil }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 600, height: 525)
    }
}

struct HandoffSheet: View {
    @Environment(Workspace.self) private var model
    let detail: Detail
    @State private var scope = HandoffScope()
    @State private var next: HandoffScope?
    @State private var custom: String?
    @State private var previewRevision = 0
    private struct PromptLoad: Equatable {
        let id: UUID?
        let retry: Int
    }

    @State private var loaded: PromptVersion?
    @State private var failure = false
    @State private var copyFailed = false
    @State private var discard = false
    @State private var retry = 0

    private var ready: Bool {
        !scope.prompt || scope.matches(loaded, in: detail)
    }

    private var preview: Binding<String> {
        Binding(get: { custom ?? Handoff.text(detail, scope: scope, prompt: loaded) }, set: { custom = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Copy Handoff").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text(
                "Choose private context and edit the Markdown before copying. Check the preview for sensitive text."
            )
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 20) {
                Toggle("Notes", isOn: binding(\.notes)).disabled(detail.notes.isEmpty)
                Toggle("Prompt Text", isOn: binding(\.prompt)).disabled(detail.prompts.isEmpty)
                Toggle("Private Links", isOn: binding(\.links))
            }
            if scope.notes && detail.notes.count > 1 {
                Picker("Notes to Include", selection: binding(\.selection)) {
                    ForEach(Array(detail.notes.enumerated()), id: \.element.id) { index, note in
                        let title = note.title ?? "Note " + String(detail.notes.count - index)
                        let label = (index == 0 ? "Latest · " : "") + Day.label(note.note_date) + " · " + title
                        Text(label).lineLimit(1).tag(index == 0 ? HandoffScope.Selection.latest : .single(note.id))
                    }
                    Divider()
                    Text("All \(detail.notes.count) notes").tag(HandoffScope.Selection.all)
                }
            }
            if detail.prompts.count > 1 {
                VStack(alignment: .leading, spacing: 5) {
                    Picker("Prompt Version", selection: binding(\.promptID)) {
                        ForEach(Array(detail.prompts.enumerated()), id: \.element.id) { index, item in
                            let version = "Version \(item.version)" + (index == 0 ? " (current)" : "")
                            let date = Day.event(item.created_at)?.formatted(date: .abbreviated, time: .omitted)
                            let label = [version, date, item.tool, item.summary].compactMap { $0 }
                                .joined(separator: " · ")
                            Text(verbatim: label).lineLimit(1).tag(index == 0 ? nil as UUID? : item.id)
                        }
                    }
                    if !scope.prompt {
                        Text("Check Prompt Text to include this version.").foregroundStyle(.secondary)
                            .font(.callout)
                    }
                }
            }
            if !ready {
                if failure {
                    Banner(text: "Couldn’t load this prompt.", icon: "exclamationmark.triangle") {
                        Button("Retry") { retry += 1 }
                    }
                } else {
                    ProgressView("Opening Prompt…")
                }
            }
            PlainEditor(text: preview, label: "Markdown Preview")
                .id(previewRevision).disabled(!ready)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator, lineWidth: 1))
            if copyFailed {
                Text("Couldn’t access the clipboard. Select and copy the preview manually.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") {
                    if custom == nil {
                        model.handoff = nil
                    } else {
                        next = nil
                        discard = true
                    }
                }.keyboardShortcut(.cancelAction)
                Button("Copy Markdown", systemImage: "doc.on.clipboard") {
                    copyFailed = !model.copy(preview.wrappedValue, message: "Handoff copied")
                    if !copyFailed {
                        model.handoff = nil
                    }
                }
                .keyboardShortcut(.defaultAction).disabled(!ready || preview.wrappedValue.isEmpty)
            }
        }
        .padding(22).frame(width: 600, height: 540)
        .interactiveDismissDisabled(custom != nil)
        .onChange(of: custom != nil) { _, value in model.handoffChanged = value }
        .onDisappear { model.handoffChanged = false }
        .task(id: PromptLoad(id: scope.selectedPrompt(in: detail)?.id, retry: retry)) {
            loaded = nil
            failure = false
            guard scope.prompt else { return }
            guard let api = model.api, let info = scope.selectedPrompt(in: detail) else {
                failure = true
                return
            }
            do {
                let prompt = try await api.prompt(info.id)
                guard !Task.isCancelled, scope.selectedPrompt(in: detail)?.id == info.id else { return }
                if scope.matches(prompt, in: detail) {
                    loaded = prompt
                } else {
                    failure = true
                }
            } catch {
                if !Task.isCancelled {
                    failure = true
                }
            }
        }
        .confirmationDialog("Discard your preview edits?", isPresented: $discard) {
            Button("Discard Edits", role: .destructive) {
                custom = nil
                if let next {
                    // Start a fresh undo history even if the user edited the old
                    // preview to exactly match the newly generated Markdown.
                    previewRevision += 1
                    copyFailed = false
                    scope = next
                } else {
                    model.handoff = nil
                }
            }
        }
    }

    private func binding<T>(_ path: WritableKeyPath<HandoffScope, T>) -> Binding<T> {
        Binding(get: { scope[keyPath: path] }, set: { checked in
            var updated = scope
            updated[keyPath: path] = checked
            if !updated.notes {
                updated.selection = .latest
            }
            if scope.prompt && !updated.prompt {
                updated.promptID = nil
            }
            if !updated.prompt, updated.promptID != scope.promptID {
                // Picking a version while inclusion is off is metadata only.
                scope.promptID = updated.promptID
                return
            }
            if custom != nil {
                next = updated
                discard = true
            } else {
                copyFailed = false
                scope = updated
            }
        })
    }
}
