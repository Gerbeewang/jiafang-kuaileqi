import XCTest
@testable import JiafangCore

final class FillEngineTests: XCTestCase {
    var fixtures: URL {
        guard let url = Bundle.module.url(forResource: "Fixtures", withExtension: nil) else {
            fatalError("Fixtures 资源缺失")
        }
        return url
    }

    func fixture(_ name: String) -> URL {
        fixtures.appendingPathComponent(name)
    }

    /// 复制一份原图到临时沙盒，避免测试修改固定样本。
    func copyFixture(_ name: String, to directory: URL) throws -> URL {
        let target = directory.appendingPathComponent(name)
        try FileManager.default.copyItem(at: fixture(name), to: target)
        return target
    }

    func makeSandbox() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("jiafang-engine-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    func testJPEGFillsExactlyAndKeepsOriginalBytesAtFront() throws {
        let sandbox = try makeSandbox()
        let source = try copyFixture("sample_exif_icc.jpg", to: sandbox)
        let original = try Data(contentsOf: source)
        let info = try ImageInspector().inspect(url: source)
        let target: UInt64 = 1_000_000
        let output = sandbox.appendingPathComponent("out.jpg")

        let result = try FillEngine().fill(
            info: info,
            target: TargetSpec(kind: .absolute, bytes: target),
            outputURL: output
        )

        XCTAssertTrue(result.verification.passed)
        XCTAssertEqual(result.targetBytes, target)
        XCTAssertEqual(result.paddingBytes, target - UInt64(original.count))
        XCTAssertEqual(try FileReadHelper.fileSize(of: output), target)
        let filled = try Data(contentsOf: output)
        XCTAssertEqual(filled.prefix(original.count), original, "原图字节必须逐字节保留")
        // EOI 就在原图末尾：追加区之前两个字节应为 FF D9
        XCTAssertEqual(Array(filled[(original.count - 2)..<original.count]), [0xFF, 0xD9])
        // 追加区以 UTF-8 BOM + 文本标记开头
        let markerStart = original.count
        XCTAssertEqual(Array(filled[markerStart..<(markerStart + 3)]), [0xEF, 0xBB, 0xBF])
        let marker = String(data: filled.subdata(in: (markerStart + 4)..<(markerStart + 4 + "# 甲方快乐器\n".utf8.count)), encoding: .utf8)
        XCTAssertEqual(marker, "# 甲方快乐器\n")
        let parsed = try ImageInspector().inspect(url: output)
        XCTAssertEqual(parsed.pixelWidth, 640)
        XCTAssertEqual(parsed.pixelHeight, 480)
        XCTAssertEqual(parsed.fileSize, target)
    }

    func testPNGInsertsCompliantChunkBeforeIENDAndPreservesOriginalBytesInOrder() throws {
        let sandbox = try makeSandbox()
        let source = try copyFixture("sample_alpha_text.png", to: sandbox)
        let original = try Data(contentsOf: source)
        let info = try ImageInspector().inspect(url: source)
        let target: UInt64 = 500_000
        let output = sandbox.appendingPathComponent("out.png")

        let result = try FillEngine().fill(
            info: info,
            target: TargetSpec(kind: .absolute, bytes: target),
            outputURL: output
        )

        XCTAssertTrue(result.verification.passed)
        XCTAssertEqual(try FileReadHelper.fileSize(of: output), target)
        let filled = try Data(contentsOf: output)

        let iendStart = original.count - 12
        let chunkLength = Int(filled.readUInt32BE(at: iendStart))
        // 原图 IEND 之前的所有字节（含 iCCP/iTXt/IDAT 等）原样保留
        XCTAssertEqual(filled.prefix(iendStart), original.prefix(iendStart))
        // 原图 IEND 块原样保留在末尾
        XCTAssertEqual(filled.suffix(12), original.suffix(12))
        XCTAssertEqual(String(data: filled.subdata(in: (iendStart + 4)..<(iendStart + 8)), encoding: .ascii), "jFkP")
        XCTAssertEqual(chunkLength, Int(target) - original.count - 12)
        let crcRange = (iendStart + 8 + chunkLength)..<(iendStart + 8 + chunkLength + 4)
        XCTAssertEqual(
            filled.readUInt32BE(at: crcRange.lowerBound),
            CRC32.checksum(filled.subdata(in: (iendStart + 4)..<(iendStart + 8 + chunkLength)))
        )
        let parsed = try ImageInspector().inspect(url: output)
        XCTAssertEqual(parsed.pixelWidth, 320)
        XCTAssertEqual(parsed.pixelHeight, 200)
    }

    func testIncreaseModeUsesPerImageSize() throws {
        let sandbox = try makeSandbox()
        let source = try copyFixture("sample_small.jpg", to: sandbox)
        let info = try ImageInspector().inspect(url: source)
        let output = sandbox.appendingPathComponent("out.jpg")
        let result = try FillEngine().fill(
            info: info,
            target: TargetSpec(kind: .increase, bytes: 2 * 1024 * 1024),
            outputURL: output
        )
        XCTAssertEqual(result.targetBytes, info.fileSize + 2 * 1024 * 1024)
        XCTAssertTrue(result.verification.passed)
    }

    func testMultipleTargetsIncludingExactBoundary() throws {
        let sandbox = try makeSandbox()
        let source = try copyFixture("sample_progressive_small.jpg", to: sandbox)
        let info = try ImageInspector().inspect(url: source)
        // 原图本身是 1723 字节，追加 1 字节也要成功
        for extra in [UInt64(1), 2, 49, 50, 51, 4096, 1_048_576] {
            let output = sandbox.appendingPathComponent("out-\(extra).jpg")
            let result = try FillEngine().fill(
                info: info,
                target: TargetSpec(kind: .absolute, bytes: info.fileSize + extra),
                outputURL: output
            )
            XCTAssertEqual(result.targetBytes, info.fileSize + extra)
            XCTAssertEqual(result.paddingBytes, extra)
            XCTAssertTrue(result.verification.passed)
        }
    }

    func testPNGTooSmallIncrementIsRejected() throws {
        let sandbox = try makeSandbox()
        let source = try copyFixture("sample_gray.png", to: sandbox)
        let info = try ImageInspector().inspect(url: source)
        for extra in UInt64(1)...UInt64(12) {
            let output = sandbox.appendingPathComponent("out-\(extra).png")
            XCTAssertThrowsError(try FillEngine().fill(
                info: info,
                target: TargetSpec(kind: .absolute, bytes: info.fileSize + extra),
                outputURL: output
            )) { error in
                XCTAssertEqual(error as? FillError, .incrementTooSmallForFormat(format: .png, minimumBytes: 13))
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), "失败时不应留下任何输出文件")
        }
        let output = sandbox.appendingPathComponent("out-ok.png")
        let result = try FillEngine().fill(
            info: info,
            target: TargetSpec(kind: .absolute, bytes: info.fileSize + 13),
            outputURL: output
        )
        XCTAssertTrue(result.verification.passed)
        XCTAssertEqual(result.paddingBytes, 13)
    }

    func testTargetNotLargerIsRejectedAndNothingWritten() throws {
        let sandbox = try makeSandbox()
        let source = try copyFixture("sample_small.jpg", to: sandbox)
        let info = try ImageInspector().inspect(url: source)
        for target in [info.fileSize, info.fileSize - 1, 1] {
            let output = sandbox.appendingPathComponent("out-\(target).jpg")
            XCTAssertThrowsError(try FillEngine().fill(
                info: info,
                target: TargetSpec(kind: .absolute, bytes: target),
                outputURL: output
            )) { error in
                XCTAssertEqual(error as? FillError, .targetNotLarger(originalBytes: info.fileSize, targetBytes: target))
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        }
    }

    func testZeroAndOversizedTargetsAreRejected() throws {
        let sandbox = try makeSandbox()
        let source = try copyFixture("sample_small.jpg", to: sandbox)
        let info = try ImageInspector().inspect(url: source)
        let output = sandbox.appendingPathComponent("out.jpg")
        XCTAssertThrowsError(try FillEngine().fill(info: info, target: TargetSpec(kind: .absolute, bytes: 0), outputURL: output)) { error in
            XCTAssertEqual(error as? FillError, .targetNotPositive)
        }
        XCTAssertThrowsError(try FillEngine().fill(
            info: info,
            target: TargetSpec(kind: .absolute, bytes: UInt64(5) * 1024 * 1024 * 1024),
            outputURL: output
        )) { error in
            XCTAssertEqual(error as? FillError, .targetExceedsLimit(maximumBytes: FillerLimits.standard.maximumTargetBytes))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    func testExistingOutputIsNeverOverwritten() throws {
        let sandbox = try makeSandbox()
        let source = try copyFixture("sample_small.jpg", to: sandbox)
        let info = try ImageInspector().inspect(url: source)
        let output = sandbox.appendingPathComponent("existing.jpg")
        try Data("keep me".utf8).write(to: output)
        XCTAssertThrowsError(try FillEngine().fill(
            info: info,
            target: TargetSpec(kind: .absolute, bytes: 1_000_000),
            outputURL: output
        )) { error in
            XCTAssertEqual(error as? FillError, .outputAlreadyExists(output.path))
        }
        XCTAssertEqual(try Data(contentsOf: output), Data("keep me".utf8))
    }

    func testExistingOutputCanBeReplacedWhenExplicitlyAllowed() throws {
        let sandbox = try makeSandbox()
        let source = try copyFixture("sample_small.jpg", to: sandbox)
        let info = try ImageInspector().inspect(url: source)
        let output = sandbox.appendingPathComponent("out.jpg")
        try Data("old".utf8).write(to: output)
        let result = try FillEngine().fill(
            info: info,
            target: TargetSpec(kind: .absolute, bytes: 20_000),
            outputURL: output,
            overwriteExisting: true
        )
        XCTAssertTrue(result.verification.passed)
        XCTAssertEqual(try FileReadHelper.fileSize(of: output), 20_000)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: sandbox.path).filter { $0.hasSuffix(".tmp") }.count, 0)
    }

    func testPNGWithGarbageAfterIENDStaysStructurallyValid() throws {
        let sandbox = try makeSandbox()
        let source = try copyFixture("sample_gray.png", to: sandbox)
        var original = try Data(contentsOf: source)
        original.append(Data("trailing-garbage".utf8))
        try original.write(to: source)
        let info = try ImageInspector().inspect(url: source)
        let output = sandbox.appendingPathComponent("out.png")
        let result = try FillEngine().fill(
            info: info,
            target: TargetSpec(kind: .absolute, bytes: 10_000),
            outputURL: output
        )
        XCTAssertTrue(result.verification.passed)
        let filled = try Data(contentsOf: output)
        XCTAssertEqual(filled.count, 10_000)
        // 新块插在原图 IEND 之前，IEND 及其后的原有字节整体后移
        let iendPosition = original.count - "trailing-garbage".count - 12
        let chunkLength = Int(filled.readUInt32BE(at: iendPosition))
        XCTAssertEqual(String(data: filled.subdata(in: (iendPosition + 4)..<(iendPosition + 8)), encoding: .ascii), "jFkP")
        XCTAssertEqual(chunkLength, 10_000 - original.count - 12)
        let movedTail = (iendPosition + chunkLength + 12)..<filled.count
        XCTAssertEqual(filled.subdata(in: movedTail), original.subdata(in: iendPosition..<original.count))
    }

    func testProgressIsMonotonicAndReachesOne() throws {
        let sandbox = try makeSandbox()
        let source = try copyFixture("sample_alpha_text.png", to: sandbox)
        let info = try ImageInspector().inspect(url: source)
        let output = sandbox.appendingPathComponent("out.png")
        final class Box: @unchecked Sendable { var values: [Double] = [] }
        let box = Box()
        _ = try FillEngine().fill(
            info: info,
            target: TargetSpec(kind: .absolute, bytes: 3_000_000),
            outputURL: output,
            progress: { value in
                box.values.append(value)
            }
        )
        XCTAssertEqual(box.values.last, 1.0)
        XCTAssertEqual(box.values, box.values.sorted())
        XCTAssertGreaterThan(box.values.count, 2)
    }

    func testBatchProcessorContinuesAfterPerItemProblems() async throws {
        let sandbox = try makeSandbox()
        let ok = try copyFixture("sample_small.jpg", to: sandbox)
        let png = try copyFixture("sample_gray.png", to: sandbox)

        var items: [BatchItem] = []
        items.append(BatchItem(info: try ImageInspector().inspect(url: ok)))
        items.append(BatchItem(info: try ImageInspector().inspect(url: png)))

        let processor = BatchProcessor()
        let target = TargetSpec(kind: .absolute, bytes: 1_000_000)
        let summary = await processor.run(items: items, target: target, outputDirectory: nil) { _ in }

        XCTAssertEqual(summary.succeeded.count, 2)
        XCTAssertTrue(summary.failed.isEmpty)
        XCTAssertTrue(summary.skipped.isEmpty)
        for result in summary.succeeded {
            XCTAssertEqual(result.targetBytes, 1_000_000)
            XCTAssertTrue(result.verification.passed)
            XCTAssertEqual(result.outputURL.lastPathComponent.contains("_快乐版"), true)
            XCTAssertEqual(try FileReadHelper.fileSize(of: result.outputURL), 1_000_000)
        }

        // 目标小于其中一张原图时：该张被跳过，其余照常成功
        let bigPNGSource = sandbox.appendingPathComponent("big.png")
        var big = try Data(contentsOf: png)
        big.append(Data(count: 2_000_000))
        try big.write(to: bigPNGSource)
        for result in summary.succeeded { try FileManager.default.removeItem(at: result.outputURL) }

        let smallTarget = TargetSpec(kind: .absolute, bytes: 500_000)
        var secondRound: [BatchItem] = []
        secondRound.append(BatchItem(info: try ImageInspector().inspect(url: ok)))
        secondRound.append(BatchItem(info: try ImageInspector().inspect(url: bigPNGSource)))
        let summary2 = await processor.run(items: secondRound, target: smallTarget, outputDirectory: nil) { _ in }
        XCTAssertEqual(summary2.succeeded.count, 1)
        XCTAssertEqual(summary2.skipped.count, 1)
        XCTAssertEqual(summary2.succeeded.first?.info.url.lastPathComponent, "sample_small.jpg")
    }

    func testBatchProcessorReportsProgressAndFinalState() async throws {
        let sandbox = try makeSandbox()
        let source = try copyFixture("sample_small.jpg", to: sandbox)
        let info = try ImageInspector().inspect(url: source)
        let processor = BatchProcessor()
        let item = BatchItem(info: info)
        final class Box: @unchecked Sendable { var states: [BatchItemState] = [] }
        let box = Box()
        let summary = await processor.run(
            items: [item],
            target: TargetSpec(kind: .absolute, bytes: 2_000_000),
            outputDirectory: nil
        ) { updated in
            box.states.append(updated.state)
        }
        XCTAssertEqual(summary.succeeded.count, 1)
        XCTAssertTrue(summary.succeeded[0].verification.passed)
        guard case .success = box.states.last else {
            return XCTFail("最后一条状态应为 success")
        }
        XCTAssertEqual(box.states.first, .processing(0))
    }
}
