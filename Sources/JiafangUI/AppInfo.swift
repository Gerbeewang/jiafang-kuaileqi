import AppKit
import Foundation
import JiafangCore
import SwiftUI

/// 界面内展示的版本信息与常用链接（读取 Info.plist，缺失时回退）。
public enum AppInfo {
    public static var displayName: String {
        (Bundle.main.infoDictionary?["CFBundleDisplayName"] as? String) ?? "甲方快乐器"
    }

    public static var versionString: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    public static var version: AppVersion {
        AppVersion(versionString) ?? AppVersion(major: 1, minor: 0, patch: 0)
    }

    public static let repositoryURL = URL(string: "https://github.com/Gerbeewang/jiafang-kuaileqi")!
    public static let releasesURL = URL(string: "https://github.com/Gerbeewang/jiafang-kuaileqi/releases/latest")!
}

/// 读取 JiafangUI 资源包里的图片（wechat_pay.png / alipay.jpg）。
public enum UIResources {
    public static func image(named name: String, withExtension ext: String) -> NSImage? {
        if let url = Bundle.module.url(forResource: name, withExtension: ext),
           let image = NSImage(contentsOf: url) {
            return image
        }
        // 兜底：SwiftPM 资源 bundle 放在应用包 Contents/Resources 下
        if let resourceRoot = Bundle.main.resourceURL {
            let candidate = resourceRoot
                .appendingPathComponent("JiafangKuaileqi_JiafangUI.bundle")
                .appendingPathComponent("\(name).\(ext)")
            if let image = NSImage(contentsOf: candidate) {
                return image
            }
        }
        return nil
    }

    public static var wechatPayImage: NSImage? { image(named: "wechat_pay", withExtension: "png") }
    public static var alipayImage: NSImage? { image(named: "alipay", withExtension: "jpg") }
}

/// 应用图标（弹窗里展示；应用尚未完成启动时回退到按路径加载图标）。
@MainActor
public enum AppIconProvider {
    public static func current() -> NSImage? {
        if let icon = NSApp?.applicationIconImage, icon.size.width > 16 {
            return icon
        }
        if Bundle.main.bundleURL.pathExtension.lowercased() == "app" {
            let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
            icon.size = NSSize(width: 96, height: 96)
            return icon
        }
        return nil
    }
}

/// 以指定参数重新启动当前应用（自动更新时用）。
@MainActor
public enum AppRelauncher {
    public static func relaunch(arguments: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        var args: [String] = []
        if Bundle.main.bundleURL.pathExtension.lowercased() == "app" {
            args = ["-n", "-a", Bundle.main.bundlePath, "--args"] + arguments
        } else {
            args = ["-n", Bundle.main.executableURL?.path ?? Bundle.main.bundlePath, "--args"] + arguments
        }
        process.arguments = args
        try? process.run()
    }
}
