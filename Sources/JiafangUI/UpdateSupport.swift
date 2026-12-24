import AppKit
import Foundation
import JiafangCore

/// 更新服务抽象：正式实现是 `AppModel` 内部调用的 `Updates`；测试里可替换为假实现。
public protocol UpdateService: Sendable {
    func check(current: AppVersion) async -> UpdateCheckResult
    func prepare(current: AppVersion, progress: (@Sendable (Double) -> Void)?) async throws -> (release: UpdateRelease, appURL: URL)
    /// 生成并脱离进程启动安装脚本（脚本等本进程退出后替换应用并重开）。
    /// 默认实现直接调用 `Updates`；界面模型在真机上调用 `launchLocalInstall`（路径以当前运行的应用为准）。
    func launchInstaller(appURL: URL, destinationApp: URL) throws
}

extension Updates: UpdateService {
    public func check(current: AppVersion) async -> UpdateCheckResult {
        await checkForUpdate(current: current)
    }

    public func prepare(current: AppVersion, progress: (@Sendable (Double) -> Void)?) async throws -> (release: UpdateRelease, appURL: URL) {
        try await prepareUpdate(current: current, progress: progress)
    }

    public func launchInstaller(appURL: URL, destinationApp: URL) throws {
        _ = try launchInstallScript(sourceApp: appURL, destinationApp: destinationApp, detachDevice: deviceForUnmount())
    }
}

/// 启动参数：配合自动更新使用。
public enum UpdateLaunchArguments {
    /// 启动时静默检查更新（有新版本才提示，失败不打扰）。
    public static let autoCheck = "--update-check=auto"
    /// 应用内点了「立即更新」后重启进入：继续下载并安装。
    public static let prepare = "--update-prepare"
    /// 安装脚本替换应用后重启进入：展示「已更新到 vX.Y.Z」。
    public static let install = "--update-install"
    public static let updatedVersionPrefix = "--updated-version="

    public static var isAutoCheck: Bool { CommandLine.arguments.contains(autoCheck) }
    public static var isPrepare: Bool { CommandLine.arguments.contains(prepare) }
    public static var isInstall: Bool { CommandLine.arguments.contains(install) }

    /// `--updated-version=1.2.0`
    public static var updatedVersion: String? {
        for argument in CommandLine.arguments where argument.hasPrefix(updatedVersionPrefix) {
            return String(argument.dropFirst(updatedVersionPrefix.count))
        }
        return nil
    }

    /// 从给定参数里解析 `--updated-version=`。
    public static func updatedVersion(in arguments: [String]) -> String? {
        for argument in arguments where argument.hasPrefix(updatedVersionPrefix) {
            return String(argument.dropFirst(updatedVersionPrefix.count))
        }
        return nil
    }
}

public extension Notification.Name {
    /// 请求关闭当前应用（自动更新前发出）。
    static let jiafangRequestTerminate = Notification.Name("com.gerbee.jiafang-kuaileqi.request-terminate")
}

/// 检查更新的各个阶段（界面直接根据它渲染）。
public enum UpdatePhase: Equatable {
    case idle
    case checking
    case upToDate(current: AppVersion, latest: UpdateRelease?)
    case available(current: AppVersion, release: UpdateRelease)
    case downloading(release: UpdateRelease, progress: Double)
    case readyToRestart(release: UpdateRelease)
    case installing(release: UpdateRelease)
    case failed(message: String)
}
