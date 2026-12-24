import Foundation

/// 单张图片填充成功后的结果。
public struct FillResult: Equatable, Sendable {
    public let info: ImageInfo
    public let outputURL: URL
    public let targetBytes: UInt64
    public let paddingBytes: UInt64
    public let verification: VerificationReport

    public init(
        info: ImageInfo,
        outputURL: URL,
        targetBytes: UInt64,
        paddingBytes: UInt64,
        verification: VerificationReport
    ) {
        self.info = info
        self.outputURL = outputURL
        self.targetBytes = targetBytes
        self.paddingBytes = paddingBytes
        self.verification = verification
    }
}

/// 图片体积填充引擎。
///
/// 工作方式：按格式处理器给出的拼接方案（原图保留区 → 填充流 → 原图尾部）流式写出输出，
/// 字节级自检通过后才落盘到最终文件名。先写到同目录隐藏临时文件，任何一步失败都会清理临时文件，绝不留下半成品。
public struct FillEngine: Sendable {
    public let registry: FormatRegistry
    public let limits: FillerLimits
    private let chunkSize = 1 << 20

    public init(registry: FormatRegistry = .standard, limits: FillerLimits = .standard) {
        self.registry = registry
        self.limits = limits
    }

    /// 校验目标大小是否可用于这张图片（不实际写入）。
    public func validate(info: ImageInfo, target: TargetSpec) throws {
        let targetBytes = try resolveTargetBytes(for: info, target: target)
        let handler = try registry.handler(for: info.url)
        _ = try handler.makeAppendPlan(for: info.url, paddingBytes: targetBytes - info.fileSize)
    }

    /// 生成默认输出路径（同目录 `原文件名_快乐版.扩展名`）。
    public func defaultOutputURL(for info: ImageInfo) -> URL {
        OutputPlanner().outputURL(for: info.url, format: info.format)
    }

    /// 执行填充。
    /// - Parameter overwriteExisting: 默认 false，目标已存在时报错；为 true 时在校验通过后原子替换。
    /// - Parameter targetBytesOverride: 直接指定最终字节数（供区间随机模式在调用方先抽好随机值再写入时使用）。
    /// - Parameter randomGenerator: 区间随机模式使用的随机源；默认系统随机源。
    public func fill<G: RandomNumberGenerator>(
        info: ImageInfo,
        target: TargetSpec,
        outputURL: URL,
        overwriteExisting: Bool = false,
        targetBytesOverride: UInt64? = nil,
        using randomGenerator: inout G,
        progress: (@Sendable (Double) -> Void)? = nil
    ) throws -> FillResult {
        let targetBytes: UInt64
        if let targetBytesOverride {
            targetBytes = targetBytesOverride
        } else if target.kind == .randomRange {
            guard let picked = target.randomTargetBytes(using: &randomGenerator) else {
                throw FillError.targetNotPositive
            }
            targetBytes = picked
        } else {
            targetBytes = try resolveTargetBytes(for: info, target: target)
        }
        return try fillResolved(
            info: info,
            targetBytes: targetBytes,
            outputURL: outputURL,
            overwriteExisting: overwriteExisting,
            progress: progress
        )
    }

    /// 执行填充（非随机模式 / 已确定目标字节数）。
    public func fill(
        info: ImageInfo,
        target: TargetSpec,
        outputURL: URL,
        overwriteExisting: Bool = false,
        dryRun: Bool = false,
        progress: (@Sendable (Double) -> Void)? = nil
    ) throws -> FillResult {
        let targetBytes: UInt64
        if target.kind == .randomRange {
            // 没有提供随机源时使用系统随机源
            var generator = SystemRandomNumberGenerator()
            guard let picked = target.randomTargetBytes(using: &generator) else {
                throw FillError.targetNotPositive
            }
            targetBytes = picked
        } else {
            targetBytes = try resolveTargetBytes(for: info, target: target)
        }
        return try fillResolved(
            info: info,
            targetBytes: targetBytes,
            outputURL: outputURL,
            overwriteExisting: overwriteExisting,
            dryRun: dryRun,
            progress: progress
        )
    }

    /// 直接按已确定的最终字节数执行填充（区间随机模式先抽好随机值后使用）。
    public func fillExact(
        info: ImageInfo,
        targetBytes: UInt64,
        outputURL: URL,
        overwriteExisting: Bool = false,
        progress: (@Sendable (Double) -> Void)? = nil
    ) throws -> FillResult {
        try fillResolved(
            info: info,
            targetBytes: targetBytes,
            outputURL: outputURL,
            overwriteExisting: overwriteExisting,
            progress: progress
        )
    }

    private func fillResolved(
        info: ImageInfo,
        targetBytes: UInt64,
        outputURL: URL,
        overwriteExisting: Bool,
        dryRun: Bool = false,
        progress: (@Sendable (Double) -> Void)?
    ) throws -> FillResult {
        guard targetBytes > 0 else {
            throw FillError.targetNotPositive
        }
        guard targetBytes <= limits.maximumTargetBytes else {
            throw FillError.targetExceedsLimit(maximumBytes: limits.maximumTargetBytes)
        }
        guard targetBytes > info.fileSize else {
            throw FillError.targetNotLarger(originalBytes: info.fileSize, targetBytes: targetBytes)
        }
        let handler = try registry.handler(for: info.url)
        let paddingCount = targetBytes - info.fileSize
        let plan = try handler.makeAppendPlan(for: info.url, paddingBytes: paddingCount)
        let stream = plan.padding

        if dryRun {
            return FillResult(
                info: info,
                outputURL: outputURL,
                targetBytes: targetBytes,
                paddingBytes: paddingCount,
                verification: VerificationReport(
                    originalPrefixPreserved: true,
                    originalTailPreserved: true,
                    targetSizeReached: true,
                    paddingVerified: true,
                    imageInfoPreserved: true
                )
            )
        }

        let fileManager = FileManager.default
        let destinationExists = fileManager.fileExists(atPath: outputURL.path)
        if destinationExists && !overwriteExisting {
            throw FillError.outputAlreadyExists(outputURL.path)
        }

        let directory = outputURL.deletingLastPathComponent()
        try checkDiskSpace(requiredBytes: targetBytes, directory: directory)
        guard fileManager.isWritableFile(atPath: directory.path) else {
            throw FillError.writeFailed("目标文件夹不可写：\(directory.path)")
        }

        // 同目录隐藏临时文件：校验全部通过后才替换为正式输出。
        let temporaryURL = directory.appendingPathComponent(".\(outputURL.lastPathComponent).\(UUID().uuidString).tmp")
        guard fileManager.createFile(atPath: temporaryURL.path, contents: nil) else {
            throw FillError.writeFailed("无法在目标位置创建文件：\(directory.path)")
        }

        do {
            try writeOutput(
                sourceURL: info.url,
                outputURL: temporaryURL,
                insertOffset: plan.insertOffset,
                stream: stream,
                targetBytes: targetBytes,
                progress: progress
            )

            let report = Verifier.verify(
                original: info,
                outputURL: temporaryURL,
                insertOffset: plan.insertOffset,
                stream: stream,
                expectedTotalBytes: targetBytes,
                handler: handler
            )
            guard report.passed else {
                try? fileManager.removeItem(at: temporaryURL)
                throw FillError.verificationFailed(report.issues)
            }

            try finalize(temporaryURL: temporaryURL, outputURL: outputURL, directory: directory)

            progress?(1)
            return FillResult(
                info: info,
                outputURL: outputURL,
                targetBytes: targetBytes,
                paddingBytes: paddingCount,
                verification: report
            )
        } catch {
            try? fileManager.removeItem(at: temporaryURL)
            if let fillError = error as? FillError {
                throw fillError
            }
            throw FillError.writeFailed(error.localizedDescription)
        }
    }

    // MARK: - 内部实现

    private func finalize(temporaryURL: URL, outputURL: URL, directory: URL) throws {
        let fileManager = FileManager.default
        do {
            if fileManager.fileExists(atPath: outputURL.path) {
                // 仅在调用方明确允许覆盖时才会走到这里
                _ = try fileManager.replaceItemAt(outputURL, withItemAt: temporaryURL)
            } else {
                try fileManager.moveItem(at: temporaryURL, to: outputURL)
            }
        } catch {
            throw FillError.writeFailed("无法保存输出文件：\(error.localizedDescription)")
        }
    }

    private func resolveTargetBytes(for info: ImageInfo, target: TargetSpec) throws -> UInt64 {
        guard target.bytes > 0 else {
            throw FillError.targetNotPositive
        }
        guard let bytes = target.targetBytes(forOriginal: info.fileSize) else {
            throw FillError.targetExceedsLimit(maximumBytes: limits.maximumTargetBytes)
        }
        guard bytes <= limits.maximumTargetBytes else {
            throw FillError.targetExceedsLimit(maximumBytes: limits.maximumTargetBytes)
        }
        guard bytes > info.fileSize else {
            throw FillError.targetNotLarger(originalBytes: info.fileSize, targetBytes: bytes)
        }
        return bytes
    }

    private func checkDiskSpace(requiredBytes: UInt64, directory: URL) throws {
        guard let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let available = values.volumeAvailableCapacityForImportantUsage else {
            return
        }
        let margin: UInt64 = 16 * 1024 * 1024
        let needed = requiredBytes.addingReportingOverflow(margin)
        if needed.overflow || available < Int64(needed.partialValue) {
            throw FillError.insufficientDiskSpace(
                requiredBytes: needed.partialValue,
                availableBytes: UInt64(max(0, available))
            )
        }
    }

    /// 输出 = 原图 [0, insertOffset) + 填充流 + 原图 [insertOffset, 末尾)。
    private func writeOutput(
        sourceURL: URL,
        outputURL: URL,
        insertOffset: UInt64,
        stream: PaddingStream,
        targetBytes: UInt64,
        progress: (@Sendable (Double) -> Void)?
    ) throws {
        let source: FileHandle
        do {
            source = try FileHandle(forReadingFrom: sourceURL)
        } catch {
            throw FillError.unreadableFile(sourceURL.path)
        }
        let destination: FileHandle
        do {
            destination = try FileHandle(forWritingTo: outputURL)
        } catch {
            try? source.close()
            throw FillError.writeFailed("无法打开输出文件：\(outputURL.path)")
        }

        var sourceClosed = false
        var destinationClosed = false
        defer {
            if !sourceClosed { try? source.close() }
            if !destinationClosed { try? destination.close() }
        }

        var written: UInt64 = 0

        func emitProgress() {
            if let progress {
                progress(min(1, Double(written) / Double(targetBytes)))
            }
        }

        func copyFromSource(count: UInt64) throws {
            var copied: UInt64 = 0
            while copied < count {
                if Task.isCancelled { throw FillError.cancelled }
                let want = Int(min(UInt64(chunkSize), count - copied))
                let chunk: Data
                do {
                    guard let data = try source.read(upToCount: want), data.count == want else {
                        throw FillError.writeFailed("读取原文件时意外结束")
                    }
                    chunk = data
                } catch let error as FillError {
                    throw error
                } catch {
                    throw FillError.unreadableFile(sourceURL.path)
                }
                try write(chunk, to: destination)
                copied += UInt64(chunk.count)
                written += UInt64(chunk.count)
                emitProgress()
            }
        }

        // 1) 原图插入点之前的字节：原样复制
        try copyFromSource(count: insertOffset)

        // 2) 格式处理器生成的填充流
        var offset: UInt64 = 0
        while offset < stream.byteCount {
            if Task.isCancelled { throw FillError.cancelled }
            let want = Int(min(UInt64(chunkSize), stream.byteCount - offset))
            let chunk = stream.read(offset: offset, length: want)
            try write(chunk, to: destination)
            offset += UInt64(chunk.count)
            written += UInt64(chunk.count)
            emitProgress()
        }

        // 3) 原图插入点之后的字节（JPG 为空；PNG 为 IEND 及其后原有字节）：原样复制
        if let tailSize = FileReadHelper.metadataSize(of: sourceURL), tailSize > insertOffset {
            try copyFromSource(count: tailSize - insertOffset)
        }

        do {
            try destination.synchronize()
            destinationClosed = true
            try destination.close()
        } catch {
            throw FillError.writeFailed("刷新输出文件失败：\(error.localizedDescription)")
        }
        sourceClosed = true
        try source.close()
    }

    private func write(_ data: Data, to handle: FileHandle) throws {
        do {
            try handle.write(contentsOf: data)
        } catch {
            throw FillError.writeFailed(error.localizedDescription)
        }
    }
}
