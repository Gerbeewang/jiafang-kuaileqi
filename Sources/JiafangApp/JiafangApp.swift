import AppKit
import JiafangCore
import JiafangUI
import SwiftUI

@main
struct JiafangKuaileqiApp: App {
    @StateObject private var model = AppModel()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .onAppear {
                    appDelegate.model = model
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1040, height: 680)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("添加图片…") {
                    model.pickFiles(forBatch: false)
                }
                .keyboardShortcut("o", modifiers: .command)
                Button("批量添加图片…") {
                    model.pickFiles(forBatch: true)
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                Button("添加文件夹…") {
                    model.pickFolder()
                }
                .keyboardShortcut("f", modifiers: [.command, .option])
            }
            CommandGroup(after: .appInfo) {
                Button("清空列表") {
                    model.clearAll()
                }
                .keyboardShortcut("k", modifiers: .command)
            }
        }
    }
}

/// 接收“打开方式 / 拖到 Dock 图标”传入的文件。
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?
    private var pendingURLs: [URL] = []

    func application(_ application: NSApplication, open urls: [URL]) {
        if let model {
            model.addURLs(urls)
        } else {
            pendingURLs.append(contentsOf: urls)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        if !pendingURLs.isEmpty, let model {
            model.addURLs(pendingURLs)
            pendingURLs.removeAll()
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
