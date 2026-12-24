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
        didSet {
            persistMode()
            if !isRestoringSettings { lastRandomTargets = [:] }
        }
    }
    @Published public var targetInput: String = "5" {
        didSet {
            persistTargetInput()
            if !isRestoringSettings { lastRandomTargets = [:] }
        }
    }
    @Published public var targetUnit: SizeUnit = .mb {
        didSet { persistUnit() }
    }
    /// 区间随机模式的上限输入（下限复用 targetInput）。
    @Published public var targetUpperInput: String = "10" {
        didSet {
            persistTargetUpperInput()
            if !isRestoringSettings { lastRandomTargets = [:] }
        }
    }
    /// 每次成功导出时记录：原图 URL -> 实际随机到的目标字节数（界面展示与测试用）。
    @Published public var lastRandomTargets: [URL: UInt64] = [:]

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

    // MARK: - 检查更新 / 请作者喝咖啡 状态
    @Published public var showUpdateSheet = false
    @Published public var updatePhase: UpdatePhase = .idle
    @Published public var showCoffee = false
    @Published public var updateService: any UpdateService
    private let updatesDirectory: URL?
    private let installerLauncher: (@MainActor (_ sourceApp: URL, _ destinationApp: URL) throws -> Void)?
    private var updateTask: Task<Void, Never>?
    private var didRunLaunchUpdate = false

    public init(
        engine: FillEngine = FillEngine(registry: .standard),
        inspector: ImageInspector = ImageInspector(registry: .standard),
        processor: BatchProcessor = BatchProcessor(),
        services: AppServices? = nil,
        updateService: (any UpdateService)? = nil,
        installerLauncher: (@MainActor (_ sourceApp: URL, _ destinationApp: URL) throws -> Void)? = nil
    ) {
        self.engine = engine
        self.inspector = inspector
        self.processor = processor
        self.services = services ?? SystemAppServices()
        self.updateService = updateService ?? Updates.shared
        self.updatesDirectory = nil
        self.installerLauncher = installerLauncher
        restoreSettings()
    }

    /// 测试用初始化：使用独立的 Updates 实例与临时下载目录，不访问真实网络。
    public init(
        engine: FillEngine,
        services: AppServices,
        updates: Updates,
        installerLauncher: (@MainActor (_ sourceApp: URL, _ destinationApp: URL) throws -> Void)? = nil
    ) {
        self.engine = engine
        self.inspector = ImageInspector(registry: engine.registry)
        self.processor = BatchProcessor(engine: engine)
        self.services = services
        self.updateService = updates
        self.updatesDirectory = updates.downloadsDirectory
        self.installerLauncher = installerLauncher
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
        if let upper = services.loadSetting(forKey: "JiafangTargetUpperInput"), !upper.isEmpty {
            targetUpperInput = upper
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

    private func persistTargetUpperInput() {
        guard !isRestoringSettings else { return }
        services.saveSetting(targetUpperInput, forKey: "JiafangTargetUpperInput")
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
        if targetMode == .randomRange {
            guard let upper = ByteSizeParser.parse(targetUpperInput, unit: targetUnit), upper >= bytes else { return nil }
            return .randomRange(lowerBytes: bytes, upperBytes: upper)
        }
        return TargetSpec(kind: targetMode, bytes: bytes)
    }

    public var targetInputIsValid: Bool { targetSpec != nil }

    /// 区间随机模式的输入校验（与具体图片无关的部分）。
    public var randomRangeValidation: RandomRangeValidation {
        guard let lowerDecimal = ByteSizeParser.parseNonNegativeDecimal(targetInput),
              ByteSizeParser.parseNonNegativeDecimal(targetUpperInput) != nil else {
            return .invalidInput
        }
        guard lowerDecimal > 0 else { return .lowerNotPositive }
        guard let lower = ByteSizeParser.parse(targetInput, unit: targetUnit),
              let upper = ByteSizeParser.parse(targetUpperInput, unit: targetUnit) else {
            return .invalidInput
        }
        guard upper >= lower else { return .upperLessThanLower }
        guard upper <= engine.limits.maximumTargetBytes else { return .tooLarge(engine.limits.maximumTargetBytes) }
        return .valid
    }

    /// 区间说明文本，如「5.00 MB（5,242,880 字节）～ 10.00 MB（10,485,760 字节）」。
    public var randomRangeText: String? {
        guard targetMode == .randomRange,
              let lower = ByteSizeParser.parse(targetInput, unit: targetUnit),
              let upper = ByteSizeParser.parse(targetUpperInput, unit: targetUnit) else { return nil }
        return "\(ByteFormatter.detailed(lower)) ～ \(ByteFormatter.detailed(upper))"
    }

    public var targetBytesText: String? {
        guard let spec = targetSpec else { return nil }
        if spec.kind == .increase {
            if items.count == 1, let info = selectedItem?.info {
                return ByteFormatter.detailed(info.fileSize + spec.bytes)
            }
            return "每张 +\(ByteFormatter.detailed(spec.bytes))"
        }
        if spec.kind == .randomRange {
            if let upper = spec.upperBytes {
                return "每张随机 \(ByteFormatter.human(spec.bytes)) ～ \(ByteFormatter.human(upper))"
            }
            return nil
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
        if targetMode == .randomRange {
            if let message = randomRangeValidation.message {
                return message
            }
            guard let spec = targetSpec, let lower = spec.bytes as UInt64? else {
                return "请输入有效的区间数字（大于 0 的数字）"
            }
            guard lower > info.fileSize else {
                return "区间下限 \(ByteFormatter.human(lower)) 不大于原图 \(ByteFormatter.human(info.fileSize))，无法填充（不会截断或压缩原图）"
            }
            if info.format == .png {
                let minimum = info.fileSize + 13
                if lower < minimum {
                    return "PNG 至少需要比原图大 13 字节（区间下限不小于 \(ByteFormatter.human(minimum))）"
                }
            }
            return nil
        }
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
            lastRandomTargets = [:]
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
        lastRandomTargets = [:]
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

        // 区间随机模式：导出前先为每张图片抽好最终字节数，保证界面预览与最终结果一致。
        var pickedTargets: [URL: UInt64] = [:]
        if spec.kind == .randomRange {
            var generator = SystemRandomNumberGenerator()
            for item in runnable {
                if let picked = spec.randomTargetBytes(using: &generator) {
                    pickedTargets[item.info.url.standardizedFileURL] = picked
                }
            }
        }

        resetStatesForNewRun()
        lastRandomTargets = pickedTargets
        isExporting = true
        exportProgress = 0
        currentExportName = ""
        banner = nil

        let engine = self.engine
        let planner = OutputPlanner()
        let overwrite = overwriteExisting
        let relay = ExportProgressRelay(model: self)
        let runnableCount = runnable.count
        let targets = pickedTargets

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
                    let progressHandler: @Sendable (Double) -> Void = { fraction in
                        relay.report(
                            itemID: itemID,
                            overall: (Double(base) + fraction) / Double(total),
                            itemFraction: fraction
                        )
                    }
                    let result: FillResult
                    if let picked = targets[item.info.url.standardizedFileURL] {
                        result = try engine.fillExact(
                            info: item.info,
                            targetBytes: picked,
                            outputURL: outputURL,
                            overwriteExisting: overwrite,
                            progress: progressHandler
                        )
                    } else {
                        result = try engine.fill(
                            info: item.info,
                            target: spec,
                            outputURL: outputURL,
                            overwriteExisting: overwrite,
                            progress: progressHandler
                        )
                    }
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

    // MARK: - 检查更新

    /// 当前版本号（供界面显示）。
    public var currentVersion: AppVersion {
        AppInfo.version
    }

    public var currentVersionText: String {
        "v\(AppInfo.versionString)"
    }

    /// 手动打开「检查更新」弹窗并立即检查。
    public func openUpdateSheet() {
        showUpdateSheet = true
        checkForUpdates(showUpToDate: true)
    }

    /// 直接开始检查更新。
    /// - Parameter showUpToDate: false 时（启动静默检查）只在发现新版本时弹窗，失败不打扰。
    public func checkForUpdates(showUpToDate: Bool) {
        updateTask?.cancel()
        let service = updateService
        let current = AppInfo.version
        if showUpToDate || showUpdateSheet {
            updatePhase = .checking
        }
        updateTask = Task { [weak self] in
            let result = await service.check(current: current)
            guard let self, !Task.isCancelled else { return }
            switch result {
            case .updateAvailable(let current, let release):
                self.updatePhase = .available(current: current, release: release)
                self.showUpdateSheet = true
            case .upToDate(let current, let latest):
                self.updatePhase = .upToDate(current: current, latest: latest)
                if showUpToDate {
                    self.showUpdateSheet = true
                }
            case .noRelease(let current):
                self.updatePhase = .upToDate(current: current, latest: nil)
                if showUpToDate {
                    self.showUpdateSheet = true
                }
            case .failed(let message):
                self.updatePhase = .failed(message: message)
                if showUpToDate {
                    self.showUpdateSheet = true
                }
            }
        }
    }

    /// 等当前检查/下载任务结束（测试与启动流程用）。
    public func waitForUpdateTask() async {
        await updateTask?.value
    }

    /// 应用内「立即更新」第一步：后台下载 + 校验 + 挂载，随后重启进入准备安装模式。
    public func startUpdate() {
        guard case .available(_, let release) = updatePhase else { return }
        let service = updateService
        let current = AppInfo.version
        updatePhase = .downloading(release: release, progress: 0)
        let relay = UpdateProgressRelay(model: self)
        updateTask = Task { [weak self] in
            do {
                let result = try await service.prepare(current: current, progress: { fraction in
                    relay.report(fraction)
                })
                guard let self, !Task.isCancelled else { return }
                self.updatePhase = .readyToRestart(release: result.release)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.updatePhase = .failed(message: Self.updateErrorMessage(error))
            }
        }
    }

    /// 重启进入准备安装模式（`--update-prepare`）。
    public func restartToPrepareUpdate() {
        AppRelauncher.relaunch(arguments: [UpdateLaunchArguments.prepare])
        NotificationCenter.default.post(name: .jiafangRequestTerminate, object: nil)
    }

    /// 应用内「立即更新」第二步（在 `--update-prepare` 启动的实例里执行）：
    /// 检查 → 下载校验挂载 → 启动安装脚本（等本进程退出后替换应用并重开）→ 本进程退出。
    public func performPrepareAndInstall() {
        let service = updateService
        let current = AppInfo.version
        updatePhase = .checking
        showUpdateSheet = true
        updateTask = Task { [weak self] in
            let result = await service.check(current: current)
            guard let self, !Task.isCancelled else { return }
            switch result {
            case .updateAvailable(_, let release):
                self.updatePhase = .downloading(release: release, progress: 0)
                let relay = UpdateProgressRelay(model: self)
                do {
                    let prepared = try await service.prepare(current: current, progress: { fraction in
                        relay.report(fraction)
                    })
                    guard !Task.isCancelled else { return }
                    try self.launchInstaller(sourceApp: prepared.appURL)
                    self.updatePhase = .installing(release: prepared.release)
                    NotificationCenter.default.post(name: .jiafangRequestTerminate, object: nil)
                } catch {
                    self.updatePhase = .failed(message: Self.updateErrorMessage(error))
                }
            case .upToDate(let current, let latest):
                self.updatePhase = .upToDate(current: current, latest: latest)
            case .noRelease(let current):
                self.updatePhase = .upToDate(current: current, latest: nil)
            case .failed(let message):
                self.updatePhase = .failed(message: message)
            }
        }
    }

    private func launchInstaller(sourceApp: URL) throws {
        let destination = Bundle.main.bundleURL.pathExtension.lowercased() == "app"
            ? Bundle.main.bundleURL
            : URL(fileURLWithPath: "/Applications/甲方快乐器.app", isDirectory: true)
        if let installerLauncher {
            try installerLauncher(sourceApp, destination)
        } else {
            try updateService.launchInstaller(appURL: sourceApp, destinationApp: destination)
        }
    }

    /// 测试辅助：暴露安装脚本的生成（不真正启动）。
    public func installScriptForTesting(sourceApp: URL, destinationApp: URL) -> String {
        Updates.makeInstallScript(
            sourceApp: sourceApp,
            destinationApp: destinationApp,
            parentPID: 999_999_999,
            detachDevice: nil
        )
    }

    /// 处理启动参数：自动检查 / 准备安装 / 安装完成提示。返回 true 表示已进入自动更新流程。
    @discardableResult
    public func handleLaunchArguments(_ arguments: [String] = CommandLine.arguments) -> Bool {
        guard !didRunLaunchUpdate else { return false }
        didRunLaunchUpdate = true

        if arguments.contains(UpdateLaunchArguments.install) {
            if let version = UpdateLaunchArguments.updatedVersion(in: arguments) {
                banner = Banner(style: .success, text: "已更新到 v\(version)，继续快乐吧 🎉")
            } else {
                banner = Banner(style: .success, text: "已更新到最新版本 🎉")
            }
            return true
        }
        if arguments.contains(UpdateLaunchArguments.prepare) {
            performPrepareAndInstall()
            return true
        }
        if arguments.contains(UpdateLaunchArguments.autoCheck) {
            checkForUpdates(showUpToDate: false)
            return true
        }
        return false
    }

    /// 打开「检查更新」里的手动安装：用浏览器打开 Release 页面（GitHub 官方下载）。
    public func openReleasesPage() {
        services.open(AppInfo.releasesURL)
    }

    /// 关闭更新弹窗（下载/安装中不关闭）。
    public func closeUpdateSheet() {
        switch updatePhase {
        case .downloading, .installing, .readyToRestart:
            return
        default:
            showUpdateSheet = false
        }
    }

    public func dismissUpdateSheet() {
        showUpdateSheet = false
        if case .failed = updatePhase {
            updatePhase = .idle
        }
    }

    // MARK: - 请作者喝咖啡

    public func openCoffee() {
        showCoffee = true
    }

    static func updateErrorMessage(_ error: Error) -> String {
        if let updateError = error as? UpdateError {
            return updateError.errorDescription ?? "更新失败"
        }
        return error.localizedDescription
    }

    public func dismissBanner() {
        banner = nil
    }
}

public /// 把后台线程的更新进度安全地转回主线程。
final class UpdateProgressRelay: @unchecked Sendable {
    private weak var model: AppModel?

    init(model: AppModel) {
        self.model = model
    }

    nonisolated func report(_ fraction: Double) {
        Task { @MainActor in
            guard let model = self.model else { return }
            if case .downloading(let release, _) = model.updatePhase {
                model.updatePhase = .downloading(release: release, progress: min(1, max(0, fraction)))
            }
        }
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
