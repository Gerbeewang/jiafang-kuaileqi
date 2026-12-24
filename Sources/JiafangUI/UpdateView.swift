import AppKit
import JiafangCore
import SwiftUI

/// 「检查更新」弹窗：显示当前版本、检查结果、更新说明与「立即更新 / 在浏览器中下载」。
public struct UpdateView: View {
    @EnvironmentObject private var model: AppModel

    public init() {}

    private var currentVersionText: String {
        "v\(AppInfo.versionString)"
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
                .frame(maxWidth: .infinity, minHeight: 240, alignment: .top)
            Divider()
            footer
        }
        .frame(width: 540)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - 顶部

    private var header: some View {
        HStack(spacing: 12) {
            if let icon = AppIconProvider.current() {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 44, height: 44)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(AppInfo.displayName)
                    .font(.system(size: 17, weight: .semibold))
                Text("当前版本 " + currentVersionText)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: - 中间内容

    @ViewBuilder
    private var content: some View {
        switch model.updatePhase {
        case .idle, .checking:
            centered {
                ProgressView()
                Text("正在检查更新…")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        case .upToDate(_, let latest):
            VStack(spacing: 14) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.green)
                Text("已是最新版本")
                    .font(.system(size: 15, weight: .semibold))
                if let latest {
                    Text("最新版本：v" + latest.version.description + "（" + latest.tagName + "）")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    Text("项目仓库还没有发布新的 Release")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Text("有新版本时会第一时间提醒你")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
        case .available(let current, let release):
            releaseContent(current: current, release: release, showNotes: true)
        case .downloading(let release, let progress):
            VStack(spacing: 14) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(Color.accentColor)
                Text("正在下载 v" + release.version.description + "…")
                    .font(.system(size: 15, weight: .semibold))
                ProgressView(value: progress)
                    .frame(width: 320)
                Text("下载完成后会校验 SHA-256，然后重启并自动安装")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 30)
        case .readyToRestart(let release):
            VStack(spacing: 14) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.green)
                Text("v" + release.version.description + " 已下载并校验完成")
                    .font(.system(size: 15, weight: .semibold))
                Text("点击「重启并更新」，应用会自动替换为新版本并重新打开。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Text("下载文件：\(release.downloadName ?? "DMG")")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 30)
        case .installing(let release):
            VStack(spacing: 14) {
                ProgressView()
                Text("正在安装 v" + release.version.description + "…")
                    .font(.system(size: 15, weight: .semibold))
                Text("应用即将退出并自动重新打开")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
        case .failed(let message):
            VStack(spacing: 14) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 38))
                    .foregroundStyle(.orange)
                Text("检查更新失败")
                    .font(.system(size: 15, weight: .semibold))
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .frame(maxWidth: 420)
                Text("请检查网络后重试；也可以到 GitHub Releases 手动下载最新版本。")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 26)
        }
    }

    private func centered<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 14) {
            content()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    private func releaseContent(current: AppVersion, release: UpdateRelease, showNotes: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 26))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("发现新版本 v" + release.version.description)
                        .font(.system(size: 16, weight: .semibold))
                    Text("当前 v" + current.description + "  →  最新 v" + release.version.description + (release.tagName != "v" + release.version.description ? "（" + release.tagName + "）" : ""))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let size = release.downloadSize {
                    Text(ByteFormatter.human(size))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color(nsColor: .controlBackgroundColor)))
                }
            }
            if showNotes {
                Text("更新说明")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                ScrollView {
                    Text(release.notes.isEmpty ? "（该版本没有填写更新说明）" : release.notes)
                        .font(.system(size: 12))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(maxHeight: 130)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                if release.downloadURL == nil {
                    Label("该版本没有附带 DMG 安装包，请到 GitHub Releases 页面下载。", systemImage: "info.circle")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                } else if release.checksumURL == nil {
                    Label("该版本没有提供 SHA256SUMS.txt，自动更新已停用；可到 GitHub Releases 手动下载并自行核对。", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                }
            }
        }
        .padding(20)
    }

    // MARK: - 底部按钮

    private var footer: some View {
        HStack(spacing: 10) {
            Button("在 GitHub 上查看") {
                model.openReleasesPage()
            }
            .buttonStyle(.link)
            Spacer()
            switch model.updatePhase {
            case .downloading, .installing:
                Button("请稍候…") {}
                    .disabled(true)
            case .readyToRestart:
                Button("稍后") {
                    model.dismissUpdateSheet()
                }
                Button("重启并更新") {
                    model.restartToPrepareUpdate()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            case .available(_, let release):
                Button("稍后") {
                    model.dismissUpdateSheet()
                }
                .keyboardShortcut(.cancelAction)
                Button("在浏览器中下载") {
                    model.openReleasesPage()
                }
                if release.downloadURL != nil && release.checksumURL != nil {
                    Button("立即更新") {
                        model.startUpdate()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button("立即更新") {}
                        .buttonStyle(.borderedProminent)
                        .disabled(true)
                        .help("该版本缺少 DMG 或校验文件，请使用浏览器下载")
                }
            case .checking:
                Button("稍后") {
                    model.closeUpdateSheet()
                }
                .keyboardShortcut(.cancelAction)
            default:
                Button("重新检查") {
                    model.checkForUpdates(showUpToDate: true)
                }
                Button("关闭") {
                    model.dismissUpdateSheet()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}
