import XCTest
@testable import JiafangCore

/// 固定序列随机源，方便测试区间抽样的边界。
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }
}

final class RandomRangeTests: XCTestCase {
    var fixtures: URL {
        guard let url = Bundle.module.url(forResource: "Fixtures", withExtension: nil) else {
            fatalError("Fixtures 资源缺失")
        }
        return url
    }

    func fixture(_ name: String) -> URL {
        fixtures.appendingPathComponent(name)
    }

    func testRandomTargetBytesBounds() {
        let spec = TargetSpec.randomRange(lowerBytes: 1000, upperBytes: 2000)
        var generator = SeededGenerator(seed: 42)
        var seenLower = false
        var seenUpper = false
        for _ in 0..<2000 {
            let value = spec.randomTargetBytes(using: &generator)
            guard let value else { return XCTFail("区间抽样不应为 nil") }
            XCTAssertTrue((1000...2000).contains(value), "抽样值越界：\(value)")
            if value == 1000 { seenLower = true }
            if value == 2000 { seenUpper = true }
        }
        XCTAssertTrue(seenLower && seenUpper, "两端都应有机会取到")

        // 退化区间（上下界相同）固定返回该值
        let fixed = TargetSpec.randomRange(lowerBytes: 4096, upperBytes: 4096)
        XCTAssertEqual(fixed.randomTargetBytes(using: &generator), 4096)

        // 非法区间返回 nil
        XCTAssertNil(TargetSpec.randomRange(lowerBytes: 2000, upperBytes: 1000).randomTargetBytes(using: &generator))
        XCTAssertNil(TargetSpec(kind: .absolute, bytes: 100).randomTargetBytes(using: &generator))
    }

    func testRandomRangeTargetBytesAndValidation() {
        let spec = TargetSpec.randomRange(lowerBytes: 5 * 1024 * 1024, upperBytes: 10 * 1024 * 1024)
        XCTAssertEqual(spec.targetBytes(forOriginal: 1234), 5 * 1024 * 1024)
        XCTAssertNil(TargetSpec.randomRange(lowerBytes: 10, upperBytes: 5).targetBytes(forOriginal: 1))

        XCTAssertNil(RandomRangeValidation.valid.message)
        XCTAssertNotNil(RandomRangeValidation.invalidInput.message)
        XCTAssertNotNil(RandomRangeValidation.lowerNotPositive.message)
        XCTAssertNotNil(RandomRangeValidation.upperLessThanLower.message)
        XCTAssertNotNil(RandomRangeValidation.tooLarge(4 * 1024 * 1024 * 1024).message)
    }

    func testFillEngineRandomRangeAlwaysWithinBoundsAndExact() throws {
        let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("jiafang-random-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: sandbox) }

        let source = sandbox.appendingPathComponent("sample_small.jpg")
        try FileManager.default.copyItem(at: fixture("sample_small.jpg"), to: source)
        let info = try ImageInspector().inspect(url: source)
        let lower = info.fileSize + 100_000
        let upper = info.fileSize + 400_000
        let spec = TargetSpec.randomRange(lowerBytes: lower, upperBytes: upper)

        var generator = SeededGenerator(seed: 7)
        var sizes: [UInt64] = []
        for index in 0..<8 {
            let output = sandbox.appendingPathComponent("out-\(index).jpg")
            let result = try FillEngine().fill(
                info: info,
                target: spec,
                outputURL: output,
                using: &generator
            )
            XCTAssertTrue(result.verification.passed)
            XCTAssertTrue((lower...upper).contains(result.targetBytes), "目标越界：\(result.targetBytes)")
            XCTAssertEqual(try FileReadHelper.fileSize(of: output), result.targetBytes)
            sizes.append(result.targetBytes)
        }
        XCTAssertGreaterThan(Set(sizes).count, 1, "多次导出应得到不同的随机值")
    }

    func testFillExactUsesExactTargetAndAppliesValidation() throws {
        let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("jiafang-exact-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: sandbox) }

        let source = sandbox.appendingPathComponent("sample_gray.png")
        try FileManager.default.copyItem(at: fixture("sample_gray.png"), to: source)
        let info = try ImageInspector().inspect(url: source)
        let output = sandbox.appendingPathComponent("exact.png")
        let result = try FillEngine().fillExact(info: info, targetBytes: info.fileSize + 15, outputURL: output)
        XCTAssertEqual(result.targetBytes, info.fileSize + 15)
        XCTAssertTrue(result.verification.passed)
        XCTAssertEqual(try FileReadHelper.fileSize(of: output), info.fileSize + 15)

        // 小于等于原图 → 拒绝
        let badOutput = sandbox.appendingPathComponent("bad.png")
        XCTAssertThrowsError(try FillEngine().fillExact(info: info, targetBytes: info.fileSize, outputURL: badOutput))
        XCTAssertFalse(FileManager.default.fileExists(atPath: badOutput.path))
    }

    func testBatchProcessorRandomRangePicksPerImageAndRespectsFixedPicks() async throws {
        let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("jiafang-batch-random-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: sandbox) }

        let jpg = sandbox.appendingPathComponent("a.jpg")
        let png = sandbox.appendingPathComponent("b.png")
        try FileManager.default.copyItem(at: fixture("sample_small.jpg"), to: jpg)
        try FileManager.default.copyItem(at: fixture("sample_gray.png"), to: png)
        let jpgInfo = try ImageInspector().inspect(url: jpg)
        let pngInfo = try ImageInspector().inspect(url: png)

        let lower: UInt64 = 200_000
        let upper: UInt64 = 400_000
        let spec = TargetSpec.randomRange(lowerBytes: lower, upperBytes: upper)
        // 指定每张的随机结果，验证“先抽好随机值”的流程
        let picks: [URL: UInt64] = [
            jpg.standardizedFileURL: lower + 1234,
            png.standardizedFileURL: upper - 4321,
        ]
        let items = [BatchItem(info: jpgInfo), BatchItem(info: pngInfo)]
        let summary = await BatchProcessor().run(
            items: items,
            target: spec,
            outputDirectory: nil,
            randomBytes: picks
        ) { _ in }

        XCTAssertEqual(summary.succeeded.count, 2)
        for result in summary.succeeded {
            XCTAssertTrue(result.verification.passed)
            let expected = picks[result.info.url.standardizedFileURL]
            XCTAssertEqual(result.targetBytes, expected)
            XCTAssertEqual(try FileReadHelper.fileSize(of: result.outputURL), expected)
        }

        // 不给随机值：每张在区间内随机、体积精确
        for (jpgPath, pngPath) in [(jpg, png)] {
            for name in ["a_快乐版.jpg", "b_快乐版.png"] {
                try? FileManager.default.removeItem(at: sandbox.appendingPathComponent(name))
            }
            _ = (jpgPath, pngPath)
        }
        let fresh = [BatchItem(info: jpgInfo), BatchItem(info: pngInfo)]
        let summary2 = await BatchProcessor().run(items: fresh, target: spec, outputDirectory: nil) { _ in }
        XCTAssertEqual(summary2.succeeded.count, 2)
        for result in summary2.succeeded {
            XCTAssertTrue((lower...upper).contains(result.targetBytes))
            XCTAssertTrue(result.verification.passed)
        }
    }

    func testBatchProcessorRandomRangeSkipsImagesLargerThanLowerBound() async throws {
        let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("jiafang-batch-random2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: sandbox) }

        let jpg = sandbox.appendingPathComponent("small.jpg")
        try FileManager.default.copyItem(at: fixture("sample_small.jpg"), to: jpg) // 4036 bytes
        let big = sandbox.appendingPathComponent("big.png")
        var bigData = try Data(contentsOf: fixture("sample_gray.png"))
        bigData.append(Data(count: 500_000))
        try bigData.write(to: big)
        let bigInfo = try ImageInspector().inspect(url: big)
        let jpgInfo = try ImageInspector().inspect(url: jpg)

        let spec = TargetSpec.randomRange(lowerBytes: 300_000, upperBytes: 400_000)
        let summary = await BatchProcessor().run(
            items: [BatchItem(info: jpgInfo), BatchItem(info: bigInfo)],
            target: spec,
            outputDirectory: nil
        ) { _ in }
        XCTAssertEqual(summary.succeeded.count, 1)
        XCTAssertEqual(summary.skipped.count, 1)
        XCTAssertEqual(summary.succeeded.first?.info.url.lastPathComponent, "small.jpg")
    }
}
