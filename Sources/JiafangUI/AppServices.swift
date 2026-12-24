import AppKit
import Foundation

/// 抽象的界面服务（文件选择面板、访达、弹窗），让界面模型可以在测试中完全脱离真实 UI 运行。
@MainActor
public protocol AppServices {
    /// 打开文件选择面板，返回用户选中的文件；取消返回空数组。
    func pickFiles(allowMultiple: Bool) -> [URL]
    /// 打开文件夹选择面板，返回用户选中的文件夹；取消返回 nil。
    func pickFolder() -> URL?
    func revealInFinder(_ urls: [URL])
    func open(_ url: URL)
    func presentError(_ message: String)
    func saveSetting(_ value: String, forKey key: String)
    func loadSetting(forKey key: String) -> String?
}

/// 正式运行时的实现：使用系统面板与 NSWorkspace。
@MainActor
public final class SystemAppServices: AppServices {
    public init() {}

    public func pickFiles(allowMultiple: Bool) -> [URL] {
        let panel = NSOpenPanel()
        panel.title = allowMultiple ? "批量选择图片" : "选择图片"
        panel.allowsMultipleSelection = allowMultiple
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.jpeg, .png]
        panel.directoryURL = SettingsStore.loadLastDirectory()
        let response = panel.runModal()
        guard response == .OK else { return [] }
        SettingsStore.saveLastDirectory(panel.url?.deletingLastPathComponent())
        return panel.urls
    }

    public func pickFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "选择文件夹"
        panel.prompt = "选择"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.directoryURL = SettingsStore.loadLastDirectory()
        let response = panel.runModal()
        guard response == .OK, let url = panel.url else { return nil }
        SettingsStore.saveLastDirectory(url)
        return url
    }

    public func revealInFinder(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    public func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    public func presentError(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "提示"
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    public func saveSetting(_ value: String, forKey key: String) {
        UserDefaults.standard.set(value, forKey: key)
    }

    public func loadSetting(forKey key: String) -> String? {
        UserDefaults.standard.string(forKey: key)
    }
}

/// 仅负责记住上次打开目录的小工具。
public enum SettingsStore {
    private static let lastDirectoryKey = "JiafangLastDirectory"

    public static func loadLastDirectory() -> URL? {
        guard let path = UserDefaults.standard.string(forKey: lastDirectoryKey), !path.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    public static func saveLastDirectory(_ url: URL?) {
        guard let url else { return }
        UserDefaults.standard.set(url.path, forKey: lastDirectoryKey)
    }
}
