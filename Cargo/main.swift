import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { ScratchFile.endSession() }
}

struct CargoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        Window("Cargo", id: "cargo") {
            Editor()
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1110, height: 780)
        .windowResizability(.contentMinSize)
    }
}

let args = Array(CommandLine.arguments.dropFirst())
if args.first != "render" && args.first != "--help" {
    CargoApp.main()
} else {
    do { try await CLI.run(args) } catch {
        FileHandle.standardError.write(Data(("Cargo · " + error.localizedDescription + "\n").utf8))
        exit(EXIT_FAILURE)
    }
}
