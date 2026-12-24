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
    public func run(
        items: [BatchItem],
        target: TargetSpec,
        outputDirectory: URL?,
        onUpdate: @escaping @Sendable (BatchItem) -> Void
    ) async -> BatchSummary {
        var summary = BatchSummary()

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

            do {
                try engine.validate(info: original.info, target: target)
            } catch {
                var item = original
                let message = (error as? FillError)?.errorDescription ?? error.localizedDescription
                item.state = .waitingForTarget(reason: message)
                onUpdate(item)
                summary.skipped.append(original.info.url.lastPathComponent)
                continue
            }

            do {
                let result = try engine.fill(
                    info: original.info,
                    target: target,
                    outputURL: outputURL,
                    progress: { value in
                        var item = original
                        item.state = .processing(value)
                        onUpdate(item)
                    }
                )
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
