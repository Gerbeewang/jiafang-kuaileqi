import AppKit
import Foundation
import JiafangCore
import SwiftUI

/// 界面层状态与动作：把核心引擎的能力包装成可观察的 UI 模型。
/// 不直接调用系统面板或 NSWorkspace，全部经由 `AppServices`，便于自动化测试与后续扩展。
@MainActor
public final class AppModel: ObservableObject {
    // MARK: - 输入列表
    @Published public var items: [BatchItem] = []
    @Published public var selectedItemID: UUID?
    @Published public var isDragging = false

    // MARK: - 目标大小设置
    @Published public var targetMode: TargetKind = .absolute {
        didSet { persistMode() }
    }
    @Published public var targetInput: String = "5" {
        didSet { persistTargetInput() }
    }
    @Published public var targetUnit: SizeUnit = .mb {
        didSet { persistUnit() }
    }

    // MARK: - 导出设置与状态
    @Published public var overwriteExisting = false
    @Published public var isExporting = false
    @Published public var exportProgress: Double = 0
    @Published public var currentExportName: String = ""
    @Published public var lastSummary: BatchSummary?
    @Published public var banner: Banner?
    @Published public var errorMessage: String?
    @Published public var showError = false

    public let engine: FillEngine
    public let inspector: ImageInspector
    public let processor: BatchProcessor
    private let services: AppServices
    private var isRestoringSettings = false

    public init(
        engine: FillEngine = FillEngine(registry: .standard),
        inspector: ImageInspector = ImageInspector(registry: .standard),
        processor: BatchProcessor = BatchProcessor(),
        services: AppServices? = nil
    ) {
        self.engine = engine
        self.inspector = inspector
        self.processor = processor
        self.services = services ?? SystemAppServices()
        restoreSettings()
    }

    // MARK: - 设置持久化（记住上次用的目标与单位）

    private func restoreSettings() {
        isRestoringSettings = true
        defer { isRestoringSettings = false }
        if let mode = services.loadSetting(forKey: "JiafangTargetMode"), let value = TargetKind(rawValue: mode) {
            targetMode = value
        }
        if let unit = services.loadSetting(forKey: "JiafangTargetUnit"), let value = SizeUnit(rawValue: unit) {
            targetUnit = value
        }
        if let input = services.loadSetting(forKey: "JiafangTargetInput"), !input.isEmpty {
            targetInput = input
        }
    }

    private func persistMode() {
        guard !isRestoringSettings else { return }
        services.saveSetting(targetMode.rawValue, forKey: "JiafangTargetMode")
    }

    private func persistTargetInput() {
        guard !isRestoringSettings else { return }
        services.saveSetting(targetInput, forKey: "JiafangTargetInput")
    }

    private func persistUnit() {
        guard !isRestoringSettings else { return }
        services.saveSetting(targetUnit.rawValue, forKey: "JiafangTargetUnit")
    }

    // MARK: - 派生状态

    public var selectedItem: BatchItem? {
        items.first { $0.id == selectedItemID } ?? items.first
    }

    public var targetSpec: TargetSpec? {
        guard let bytes = ByteSizeParser.parse(targetInput, unit: targetUnit) else { return nil }
        return TargetSpec(kind: targetMode, bytes: bytes)
    }

    public var targetInputIsValid: Bool { targetSpec != nil }

    public var targetBytesText: String? {
        guard let spec = targetSpec else { return nil }
        if spec.kind == .increase {
            if items.count == 1, let info = selectedItem?.info {
                return ByteFormatter.detailed(info.fileSize + spec.bytes)
            }
            return "每张 +\(ByteFormatter.detailed(spec.bytes))"
        }
        return ByteFormatter.detailed(spec.bytes)
    }

    /// 当前设置下某张图片的目标字节数；nil 表示输入无效。
    public func targetBytes(for info: ImageInfo) -> UInt64? {
        guard let spec = targetSpec else { return nil }
        return spec.targetBytes(forOriginal: info.fileSize)
    }

    /// 对某张图片的输入校验提示（无问题返回 nil）。
    public func validationMessage(for info: ImageInfo) -> String? {
        guard let spec = targetSpec, let bytes = spec.targetBytes(forOriginal: info.fileSize) else {
            return "请输入有效的目标大小（大于 0 的数字）"
        }
        guard bytes <= engine.limits.maximumTargetBytes else {
            return "目标超出上限（最大 \(ByteFormatter.human(engine.limits.maximumTargetBytes))）"
        }
        guard bytes > info.fileSize else {
            return "目标 \(ByteFormatter.human(bytes)) 不大于原图 \(ByteFormatter.human(info.fileSize))，无法填充（不会截断或压缩原图）"
        }
        if info.format == .png {
            let minimum = info.fileSize + 13
            if bytes < minimum {
                return "PNG 至少需要比原图大 13 字节（目标不小于 \(ByteFormatter.human(minimum))）"
            }
        }
        return nil
    }

    /// 默认输出路径：原图所在文件夹 + `原文件名_快乐版.扩展名`（默认原地址输出）。
    public func defaultOutputURL(for info: ImageInfo) -> URL {
        processor.defaultOutputURL(for: info)
    }

    public func canProcess(_ info: ImageInfo) -> Bool {
        validationMessage(for: info) == nil
    }

    /// 当前设置下可以导出的数量。
    public var validItemCount: Int {
        items.filter { canProcess($0.info) }.count
    }

    public var canExport: Bool {
        !items.isEmpty && !isExporting && validItemCount > 0
    }

    public var exportButtonTitle: String {
        if items.count > 1 { return "开始批量快乐（\(validItemCount) 张）" }
        return "开始快乐"
    }

    // MARK: - 选择文件 / 拖放

    public func pickFiles(forBatch: Bool) {
        guard !isExporting else { return }
        let urls = services.pickFiles(allowMultiple: forBatch)
        addURLs(urls)
    }

    /// 选择文件夹，一次性把里面的 JPG/JPEG/PNG（含子文件夹）全部加入列表。
    public func pickFolder() {
        guard !isExporting else { return }
        guard let directory = services.pickFolder() else { return }
        addURLs([directory])
    }

    public func addURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let scanner = ImageFileScanner()
        var expanded: [URL] = []
        var directoriesAdded = 0
        for url in urls {
            let standardized = url.standardizedFileURL
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: standardized.path, isDirectory: &isDirectory), isDirectory.boolValue {
                let found = scanner.images(in: standardized)
                if !found.isEmpty {
                    expanded.append(contentsOf: found)
                    directoriesAdded += 1
                } else {
                    directoriesAdded += 1
                    banner = Banner(style: .warning, text: "文件夹「\(standardized.lastPathComponent)」里没有找到 JPG / PNG 图片")
                }
            } else {
                expanded.append(standardized)
            }
        }
        guard !expanded.isEmpty else { return }

        var added: [URL] = []
        var rejected: [String] = []
        var seen = Set(items.map { $0.info.url.standardizedFileURL.path })
        var skippedExisting = 0

        for url in expanded {
            let standardized = url.standardizedFileURL
            if seen.contains(standardized.path) {
                skippedExisting += 1
                continue
            }
            do {
                let info = try inspector.inspect(url: standardized)
                seen.insert(standardized.path)
                items.append(BatchItem(info: info))
                added.append(standardized)
            } catch {
                rejected.append("\(url.lastPathComponent)：\((error as? FillError)?.errorDescription ?? error.localizedDescription)")
            }
        }

        if selectedItemID == nil {
            selectedItemID = items.first?.id
        }
        if let last = added.last {
            SettingsStore.saveLastDirectory(last.deletingLastPathComponent())
        }

        var notes: [String] = []
        if !added.isEmpty {
            notes.append(added.count == 1 ? "已添加 1 张图片" : "已添加 \(added.count) 张图片")
        }
        if directoriesAdded > 0 && !added.isEmpty {
            notes[0] = "已从文件夹导入 \(added.count) 张图片"
        }
        if skippedExisting > 0 {
            notes.append("跳过 \(skippedExisting) 个已在列表中的文件")
        }
        if !rejected.isEmpty {
            notes.append("有 \(rejected.count) 个文件无法添加：\n" + rejected.joined(separator: "\n"))
        }
        if !notes.isEmpty {
            let hasProblem = !rejected.isEmpty || (added.isEmpty && directoriesAdded > 0)
            banner = Banner(style: hasProblem ? .warning : .info, text: notes.joined(separator: "\n"))
        }
    }

    // MARK: - 列表操作

    public func remove(_ item: BatchItem) {
        guard !isExporting else { return }
        items.removeAll { $0.id == item.id }
        if selectedItemID == item.id {
            selectedItemID = items.first?.id
        }
    }

    public func clearAll() {
        guard !isExporting else { return }
        items.removeAll()
        selectedItemID = nil
        lastSummary = nil
        banner = nil
    }

    public func resetStatesForNewRun() {
        for index in items.indices {
            items[index].state = .pending
        }
        lastSummary = nil
    }

    // MARK: - 导出

    public func export() {
        guard !isExporting else { return }
        guard let spec = targetSpec else {
            presentError("请输入有效的目标大小（大于 0 的数字）")
            return
        }
        let runnable = items.filter { canProcess($0.info) }
        guard !runnable.isEmpty else {
            presentError("当前没有可以导出的图片：目标大小必须大于原图大小，且 PNG 至少增加 13 字节。")
            return
        }

        resetStatesForNewRun()
        isExporting = true
        exportProgress = 0
        currentExportName = ""
        banner = nil

        let engine = self.engine
        let planner = OutputPlanner()
        let overwrite = overwriteExisting
        let relay = ExportProgressRelay(model: self)
        let runnableCount = runnable.count

        exportTask = Task.detached(priority: .userInitiated) { [weak self] in
            var succeeded: [FillResult] = []
            var skipped: [String] = []
            var failed: [String] = []
            var finishedCount = 0

            for item in runnable {
                if Task.isCancelled {
                    await self?.markItem(item.id, state: .skipped("已取消"))
                    skipped.append(item.info.url.lastPathComponent)
                    finishedCount += 1
                    continue
                }
                let outputURL = planner.outputURL(for: item.info.url, format: item.info.format)
                await self?.markItem(item.id, state: .processing(0))
                await self?.setCurrentExportName(item.info.url.lastPathComponent)

                do {
                    let itemID = item.id
                    let base = finishedCount
                    let total = runnableCount
                    let result = try engine.fill(
                        info: item.info,
                        target: spec,
                        outputURL: outputURL,
                        overwriteExisting: overwrite,
                        progress: { fraction in
                            relay.report(
                                itemID: itemID,
                                overall: (Double(base) + fraction) / Double(total),
                                itemFraction: fraction
                            )
                        }
                    )
                    await self?.markItem(item.id, state: .success(result))
                    succeeded.append(result)
                } catch FillError.cancelled {
                    await self?.markItem(item.id, state: .skipped("已取消"))
                    skipped.append(item.info.url.lastPathComponent)
                } catch {
                    let message = (error as? FillError)?.errorDescription ?? error.localizedDescription
                    await self?.markItem(item.id, state: .failure(message))
                    failed.append("\(item.info.url.lastPathComponent)：\(message)")
                }
                finishedCount += 1
                await self?.setExportProgress(Double(finishedCount) / Double(runnableCount))
            }

            var summary = BatchSummary()
            summary.succeeded = succeeded
            summary.skipped = skipped
            summary.failed = failed
            await self?.finishExport(summary: summary)
        }
    }

    private var exportTask: Task<Void, Never>?

    public func cancelExport() {
        exportTask?.cancel()
    }

    private func markItem(_ id: UUID, state: BatchItemState) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].state = state
    }

    public func updateProcessingState(itemID: UUID, fraction: Double) {
        guard let index = items.firstIndex(where: { $0.id == itemID }),
              case .processing = items[index].state else { return }
        items[index].state = .processing(fraction)
    }

    public func setExportProgress(_ value: Double) {
        exportProgress = value
    }

    private func setCurrentExportName(_ name: String) {
        currentExportName = name
    }

    private func finishExport(summary: BatchSummary) {
        isExporting = false
        exportProgress = 1
        currentExportName = ""
        lastSummary = summary
        if summary.failed.isEmpty && summary.skipped.isEmpty {
            if summary.succeeded.count == 1, let result = summary.succeeded.first {
                banner = Banner(
                    style: .success,
                    text: "快乐完成：\(result.outputURL.lastPathComponent)（\(ByteFormatter.detailed(result.targetBytes))）"
                )
            } else {
                banner = Banner(style: .success, text: "批量快乐完成：共 \(summary.succeeded.count) 张")
            }
        } else {
            var lines: [String] = []
            if !summary.succeeded.isEmpty { lines.append("成功 \(summary.succeeded.count) 张") }
            if !summary.skipped.isEmpty { lines.append("跳过 \(summary.skipped.count) 张：\(summary.skipped.joined(separator: "、"))") }
            if !summary.failed.isEmpty { lines.append("失败 \(summary.failed.count) 张") }
            let style: BannerStyle = summary.succeeded.isEmpty ? .warning : .info
            banner = Banner(style: style, text: lines.joined(separator: "\n"))
            if !summary.failed.isEmpty {
                presentError(summary.failed.joined(separator: "\n"))
            }
        }
    }

    // MARK: - 快捷入口

    public func revealInFinder(_ url: URL) {
        services.revealInFinder([url])
    }

    public func revealAllOutputs() {
        guard let summary = lastSummary, !summary.succeeded.isEmpty else { return }
        services.revealInFinder(summary.succeeded.map { $0.outputURL })
    }

    public func openURL(_ url: URL) {
        services.open(url)
    }

    public func presentError(_ message: String) {
        errorMessage = message
        showError = true
        services.presentError(message)
    }

    public func dismissBanner() {
        banner = nil
    }
}

public struct Banner: Equatable, Identifiable {
    public let id = UUID()
    public let style: BannerStyle
    public let text: String

    public init(style: BannerStyle, text: String) {
        self.style = style
        self.text = text
    }
}

public enum BannerStyle {
    case info
    case success
    case warning
}

/// 把后台线程的导出进度安全地转回主线程。
final class ExportProgressRelay: @unchecked Sendable {
    private weak var model: AppModel?

    init(model: AppModel) {
        self.model = model
    }

    nonisolated func report(itemID: UUID, overall: Double, itemFraction: Double) {
        Task { @MainActor in
            self.model?.exportProgress = overall
            self.model?.updateProcessingState(itemID: itemID, fraction: itemFraction)
        }
    }
}
