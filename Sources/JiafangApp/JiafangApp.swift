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
            CommandGroup(replacing: .importExport) {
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
            CommandGroup(replacing: .appSettings) {
                Button("检查更新…") {
                    model.openUpdateSheet()
                }
                .keyboardShortcut(",", modifiers: [.command])
                Divider()
                Button("请作者喝咖啡…") {
                    model.openCoffee()
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                Divider()
                Button("清空列表") {
                    model.clearAll()
                }
                .keyboardShortcut("k", modifiers: .command)
            }
        }
    }
}

/// 接收“打开方式 / 拖到 Dock 图标”传入的文件，以及自动更新的启动参数与退出请求。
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

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTerminateRequest),
            name: .jiafangRequestTerminate,
            object: nil
        )

        if !pendingURLs.isEmpty, let model {
            model.addURLs(pendingURLs)
            pendingURLs.removeAll()
        }
        model?.handleLaunchArguments(CommandLine.arguments)

        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func handleTerminateRequest() {
        // 自动更新：等安装脚本接替后自己退出
        DispatchQueue.main.async {
            NSApp.terminate(nil)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
