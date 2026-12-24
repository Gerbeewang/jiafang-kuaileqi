import Foundation

/// 批量任务中单张图片的状态。
public enum BatchItemState: Equatable, Sendable {
    case pending
    case waitingForTarget(reason: String)
    case processing(Double)
    case success(FillResult)
    case skipped(String)
    case failure(String)

    public var isFinished: Bool {
        switch self {
        case .success, .skipped, .failure: return true
        default: return false
        }
    }
}

/// 批量列表中的一张图片。
public struct BatchItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let info: ImageInfo
    public var state: BatchItemState

    public init(id: UUID = UUID(), info: ImageInfo, state: BatchItemState = .pending) {
        self.id = id
        self.info = info
        self.state = state
    }
}

/// 批量导出的汇总结果。
public struct BatchSummary: Equatable, Sendable {
    public var succeeded: [FillResult] = []
    public var skipped: [String] = []
    public var failed: [String] = []

    public init() {}
}

/// 批量处理器：逐张调用填充引擎，互不影响；单张失败不会中断整批。
public struct BatchProcessor: Sendable {
    public let engine: FillEngine
    public let planner: OutputPlanner

    public init(engine: FillEngine = FillEngine(), planner: OutputPlanner = OutputPlanner()) {
        self.engine = engine
        self.planner = planner
    }

    /// 导出单张到默认命名位置（同目录 `原文件名_快乐版.扩展名`）。
    public func defaultOutputURL(for info: ImageInfo) -> URL {
        planner.outputURL(for: info.url, format: info.format)
    }

    /// 顺序处理一批图片；每张图片的状态变化通过 `onUpdate` 回传。
    /// - Parameters:
    ///   - outputDirectory: 为 nil 时输出到各自原图所在目录。
    ///   - randomBytes: 区间随机模式下为每张图片抽取的最终字节数（键为原图 URL）；nil 时使用系统随机源。
    public func run(
        items: [BatchItem],
        target: TargetSpec,
        outputDirectory: URL?,
        randomBytes: [URL: UInt64]? = nil,
        onUpdate: @escaping @Sendable (BatchItem) -> Void
    ) async -> BatchSummary {
        var summary = BatchSummary()
        var systemGenerator = SystemRandomNumberGenerator()

        for original in items {
            if Task.isCancelled {
                var cancelled = original
                cancelled.state = .skipped("已取消")
                onUpdate(cancelled)
                summary.skipped.append(original.info.url.lastPathComponent)
                continue
            }

            let outputURL: URL
            if let outputDirectory {
                let planned = planner.outputURL(for: original.info.url, format: original.info.format)
                outputURL = outputDirectory.appendingPathComponent(planned.lastPathComponent)
            } else {
                outputURL = planner.outputURL(for: original.info.url, format: original.info.format)
            }

            var working = original
            working.state = .processing(0)
            onUpdate(working)

            let pickedBytes: UInt64?
            if target.kind == .randomRange {
                if let provided = randomBytes?[original.info.url.standardizedFileURL] {
                    pickedBytes = provided
                } else {
                    pickedBytes = target.randomTargetBytes(using: &systemGenerator)
                }
                guard let pickedBytes, pickedBytes > original.info.fileSize else {
                    var item = original
                    item.state = .waitingForTarget(reason: "随机区间下界不大于原图大小，已跳过")
                    onUpdate(item)
                    summary.skipped.append(original.info.url.lastPathComponent)
                    continue
                }
            } else {
                pickedBytes = nil
            }

            do {
                if pickedBytes == nil {
                    try engine.validate(info: original.info, target: target)
                }
                // 随机模式：抽取到的字节数在 fillExact 内部完成同样的合法性校验
            } catch {
                var item = original
                let message = (error as? FillError)?.errorDescription ?? error.localizedDescription
                item.state = .waitingForTarget(reason: message)
                onUpdate(item)
                summary.skipped.append(original.info.url.lastPathComponent)
                continue
            }

            do {
                let progressHandler: @Sendable (Double) -> Void = { value in
                    var item = original
                    item.state = .processing(value)
                    onUpdate(item)
                }
                let result: FillResult
                if let pickedBytes {
                    result = try engine.fillExact(
                        info: original.info,
                        targetBytes: pickedBytes,
                        outputURL: outputURL,
                        progress: progressHandler
                    )
                } else {
                    result = try engine.fill(
                        info: original.info,
                        target: target,
                        outputURL: outputURL,
                        progress: progressHandler
                    )
                }
                var finished = original
                finished.state = .success(result)
                onUpdate(finished)
                summary.succeeded.append(result)
            } catch FillError.cancelled {
                var item = original
                item.state = .skipped("已取消")
                onUpdate(item)
                summary.skipped.append(original.info.url.lastPathComponent)
            } catch {
                var item = original
                let message = (error as? FillError)?.errorDescription ?? error.localizedDescription
                item.state = .failure(message)
                onUpdate(item)
                summary.failed.append("\(original.info.url.lastPathComponent)：\(message)")
            }
        }

        return summary
    }
}
