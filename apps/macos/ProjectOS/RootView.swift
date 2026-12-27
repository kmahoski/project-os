import SwiftUI

private struct WorkspaceFocus: FocusedValueKey {
    typealias Value = Bool
}

extension FocusedValues {
    var inWorkspace: Bool? {
        get { self[WorkspaceFocus.self] }
        set { self[WorkspaceFocus.self] = newValue }
    }
}

struct WorkspaceCommands: Commands {
    var model: Workspace
    @FocusedValue(\.inWorkspace) private var inWorkspace

    private var workspaceUnavailable: Bool {
        inWorkspace != true || model.account == nil || model.showingSheet
    }

    private func resize(width: CGFloat, height: CGFloat) {
        guard let window = NSApp.keyWindow, let screen = window.screen,
              !window.styleMask.contains(.fullScreen) else { return }
        let desktop = screen.visibleFrame
        var frame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: width, height: height))
        frame.size.width = min(frame.width, desktop.width)
        frame.size.height = min(frame.height, desktop.height)
        frame.origin.x = max(desktop.minX, min(window.frame.minX, desktop.maxX - frame.width))
        frame.origin.y = max(desktop.minY, min(window.frame.maxY, desktop.maxY) - frame.height)
        window.setFrame(frame, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    var body: some Commands {
        CommandGroup(after: .windowSize) {
            Menu("Workspace Size") {
                Button("Compact") { resize(width: 740, height: 620) }
                Button("Standard") { resize(width: 1240, height: 820) }
            }
            .disabled(inWorkspace != true || model.showingSheet)
        }
        CommandGroup(replacing: .newItem) {
            Button("New Project…", systemImage: "plus") { model.edit(Draft(.projects)) }
                .keyboardShortcut("n").disabled(workspaceUnavailable)
        }
        CommandGroup(after: .textEditing) {
            Button("Search or Jump…", systemImage: "magnifyingglass") {
                model.clearPromptRequest()
                model.showingJump = true
            }
            .keyboardShortcut("k").disabled(workspaceUnavailable)
            Button(model.searchLabel, systemImage: "magnifyingglass") { model.search() }
                .keyboardShortcut("f").disabled(workspaceUnavailable)
        }
        CommandMenu("Project") {
            Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.refresh(manual: true) } }
                .keyboardShortcut("r").disabled(model.account == nil)
            Divider()
            Button("Edit Project…", systemImage: "pencil") {
                if let detail = model.detail {
                    model.edit(Draft(detail.project))
                }
            }.keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(workspaceUnavailable || model.detail == nil)
            Button("New Note…", systemImage: "square.and.pencil") {
                if let detail = model.detail {
                    model.edit(Draft(.notes, in: detail))
                }
            }.keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(workspaceUnavailable || model.detail == nil)
            Divider()
            Button("Copy Prompt", systemImage: "doc.on.doc") {
                if let info = model.detail?.prompts.first {
                    model.loadPrompt(info, copyOnly: true)
                }
            }.keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(workspaceUnavailable || model.detail?.prompts.first == nil || model.pendingPrompt != nil)
            Button("Copy Handoff…", systemImage: "doc.on.clipboard") {
                model.clearPromptRequest()
                model.handoff = model.detail
            }
            .keyboardShortcut("h", modifiers: [.command, .shift])
            .disabled(workspaceUnavailable || model.detail == nil)
        }
        SidebarCommands()
    }
}

struct RootView: View {
    @Environment(Workspace.self) private var model
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if model.api == nil {
                ContentUnavailableView("Connect Project OS", systemImage: "network",
                                       description: Text(
                                           "Configure the Supabase URL and publishable key in the local xcconfig, then rebuild."
                                       ))
            } else if model.authenticating {
                ProgressView("Opening Workspace…")
            } else if model.account == nil {
                Login()
            } else {
                MainWindow()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusedSceneValue(\.inWorkspace, true)
        .task { await model.start() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            model.refreshRelativeTargets()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            model.refreshRelativeTargets()
        }
        .onChange(of: phase) { _, value in
            if value == .active && model.account != nil {
                Task { await model.refresh() }
            }
        }
    }
}

struct Login: View {
    @Environment(Workspace.self) private var model
    @State private var email = ""
    @State private var password = ""
    private enum Field { case email, password }
    @FocusState private var focused: Field?
    private var address: String {
        email.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func submit() {
        guard !address.isEmpty, !password.isEmpty, !model.signingIn else { return }
        Task {
            await model.login(address, password)
            password = ""
            if model.account == nil {
                focused = .password
            }
        }
    }

    var body: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().scaledToFit().frame(width: 74, height: 74).accessibilityHidden(true)
            Text("Project OS").font(.largeTitle.bold())
            VStack(alignment: .leading, spacing: 12) {
                TextField("Email", text: $email).textContentType(.username)
                    .focused($focused, equals: .email)
                    .onSubmit { focused = .password }
                SecureField("Password", text: $password).textContentType(.password)
                    .focused($focused, equals: .password)
                    .onSubmit(submit)
                if !model.online {
                    Label("Offline. Reconnect to sign in.", systemImage: "wifi.slash").foregroundStyle(.secondary)
                }
                if let message = model.authMessage {
                    Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if model.canRetrySession {
                        Button("Retry Session") { Task { await model.restore() } }
                    }
                }
            }.textFieldStyle(.roundedBorder).disabled(model.signingIn)
            Button(action: submit) {
                Text(model.signingIn ? "Signing In…" : "Sign In").frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .disabled(address.isEmpty || password.isEmpty || model.signingIn)
            Text("Use your existing Project OS account.").font(.callout).foregroundStyle(.secondary)
        }
        .controlSize(.large).frame(width: 310).padding(32)
        .onAppear { focused = .email }
    }
}

struct Preferences: View {
    @Environment(Workspace.self) private var model
    @AppStorage("appearance") private var appearance = "System"
    @State private var signingOut = false
    @State private var recovering = false
    @State private var recovered = false

    var body: some View {
        Form {
            Section("Account") {
                LabeledContent("Signed In", value: model.account?.email ?? "Signed out")
                if model.account != nil {
                    HStack {
                        Button("Refresh", systemImage: "arrow.clockwise") {
                            Task { await model.refresh(manual: true) }
                        }
                        Spacer()
                        Button("Sign Out…", role: .destructive) { signingOut = true }
                    }
                }
            }
            Section("Appearance") {
                Picker("Theme", selection: $appearance) {
                    ForEach(["System", "Light", "Dark"], id: \.self) { Text($0) }
                }.pickerStyle(.segmented)
            }
            if let account = model.account {
                Section("Workspace Data") {
                    Button("Import JSON…", systemImage: "square.and.arrow.down") {
                        recovered = false
                        recovering = true
                    }.disabled(model.saving)
                    if recovered {
                        Label("Workspace restored", systemImage: "checkmark.circle")
                    }
                    Text("Export shared data from Settings on the web. Folder links stay on this Mac.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .sheet(isPresented: $recovering) {
                    RecoverySheet(account: account) { recovered = true }
                }
            }
        }
        .formStyle(.grouped).frame(width: 460, height: 434)
        .onChange(of: model.account?.id) { _, _ in
            recovering = false
            recovered = false
        }
        .confirmationDialog("Sign out of Project OS?", isPresented: $signingOut) {
            Button("Sign Out", role: .destructive) { Task { await model.signOut() } }
        } message: { Text("Unsaved drafts will be discarded. Folder links stay with this account.") }
    }
}
