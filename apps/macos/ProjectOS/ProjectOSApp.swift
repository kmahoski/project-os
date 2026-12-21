import SwiftUI

@main
struct ProjectOSApp: App {
    @NSApplicationDelegateAdaptor(ProjectOSDelegate.self) private var delegate
    @State private var workspace = Workspace(api: ProjectOSApp.appService)
    @AppStorage("appearance") private var appearance = "System"

    private static var appService: Service? {
        #if PROJECT_OS_TEST_HOST
            // The Testing configuration is also isolated if launched outside XCTest.
            return nil
        #else
            #if DEBUG
                // Hosted tests construct their own scoped clients. Never read a user's
                // desktop session merely because Xcode launched the app as a test host.
                if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
                    || NSClassFromString("XCTestCase") != nil
                {
                    return nil
                }
            #endif
            return Configuration.current.map { Service($0) }
        #endif
    }

    private var colorScheme: ColorScheme? {
        switch appearance {
        case "Dark": .dark
        case "Light": .light
        default: nil
        }
    }

    var body: some Scene {
        Window("Project OS", id: "workspace") {
            RootView()
                .onAppear { delegate.workspace = workspace }
                .environment(workspace)
                .preferredColorScheme(colorScheme)
                .frame(minWidth: 690, minHeight: 480)
        }
        .defaultSize(width: 1240, height: 820)
        .commands { WorkspaceCommands(model: workspace) }

        Settings {
            Preferences()
                .environment(workspace)
                .preferredColorScheme(colorScheme)
        }
    }
}

@MainActor final class ProjectOSDelegate: NSObject, NSApplicationDelegate {
    weak var workspace: Workspace?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let workspace, workspace.hasUnsavedChanges || workspace.saving else { return .terminateNow }
        let warning = NSAlert()
        warning.messageText = workspace.saving ? "A Save Is in Progress" : "Quit and Discard Unsaved Changes?"
        warning.informativeText = workspace.saving
            ? "Allow the save to finish before quitting."
            : "Drafts and handoff edits are kept in memory and will be lost if you quit."
        warning.addButton(withTitle: "Keep Working")
        warning.addButton(withTitle: "Quit Anyway").hasDestructiveAction = true
        return warning.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
}
