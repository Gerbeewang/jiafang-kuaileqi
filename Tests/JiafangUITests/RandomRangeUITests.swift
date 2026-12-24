import XCTest
@testable import JiafangCore
@testable import JiafangUI

@MainActor
final class RandomRangeUITests: XCTestCase {
    var fixtures: URL {
        guard let url = Bundle.module.url(forResource: "Fixtures", withExtension: nil) else {
            fatalError("Fixtures 资源缺失")
        }
        return url
    }

    func makeSandbox() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("jiafang-ui-random-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    func waitUntilNotExporting(_ model: AppModel, timeout: TimeInterval = 15) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while model.isExporting && Date() < deadline {
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        XCTAssertFalse(model.isExporting, "导出在限定时间内未结束")
    }

    func testRandomRangeValidationRules() {
        let model = AppModel(services: FakeServices())
        model.targetMode = .randomRange
        model.targetUnit = .mb
        model.targetInput = "5"
        model.targetUpperInput = "10"
        XCTAssertEqual(model.randomRangeValidation, .valid)
        XCTAssertNotNil(model.targetSpec)
        XCTAssertEqual(model.targetSpec?.kind, .randomRange)
        XCTAssertEqual(model.targetSpec?.bytes, 5 * 1024 * 1024)
        XCTAssertEqual(model.targetSpec?.upperBytes, 10 * 1024 * 1024)
        XCTAssertTrue(model.targetInputIsValid)
        XCTAssertEqual(model.targetBytesText, "每张随机 5.00 MB ～ 10.00 MB")
        XCTAssertTrue(model.randomRangeText?.contains("5.00 MB") == true)

        // 上限小于下限
        model.targetUpperInput = "3"
        XCTAssertFalse(model.targetInputIsValid)
        XCTAssertNil(model.targetSpec)
        XCTAssertEqual(model.randomRangeValidation, .upperLessThanLower)
        XCTAssertNotNil(model.randomRangeValidation.message)

        // 非法数字
        model.targetUpperInput = "abc"
        XCTAssertEqual(model.randomRangeValidation, .invalidInput)
        model.targetUpperInput = "10"
        model.targetInput = "0"
        XCTAssertEqual(model.randomRangeValidation, .lowerNotPositive)
        model.targetInput = ""
        XCTAssertEqual(model.randomRangeValidation, .invalidInput)

        // 上下限相等算合法（退化为固定大小）
        model.targetInput = "8"
        model.targetUpperInput = "8"
        XCTAssertEqual(model.randomRangeValidation, .valid)
        XCTAssertEqual(model.targetSpec?.upperBytes, 8 * 1024 * 1024)

        // 超出 4GB 上限
        model.targetInput = "5000"
        model.targetUpperInput = "6000"
        guard case .tooLarge = model.randomRangeValidation else {
            return XCTFail("应提示超出上限")
        }
    }

    func testRandomRangePerImageValidation() throws {
        let sandbox = try makeSandbox()
        let jpg = sandbox.appendingPathComponent("small.jpg")
        let png = sandbox.appendingPathComponent("small.png")
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("sample_small.jpg"), to: jpg)
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("sample_gray.png"), to: png)
        let model = AppModel(services: FakeServices())
        model.addURLs([jpg, png])
        let jpgInfo = model.items[0].info
        let pngInfo = model.items[1].info

        model.targetMode = .randomRange
        model.targetUnit = .kb
        model.targetInput = "200"     // 下限 200KB，远大于两张原图
        model.targetUpperInput = "400"
        XCTAssertNil(model.validationMessage(for: jpgInfo))
        XCTAssertNil(model.validationMessage(for: pngInfo))
        XCTAssertEqual(model.validItemCount, 2)

        // 下限小于 JPG 原图大小 → JPG 不可处理，PNG 仍可
        model.targetInput = "1"       // 1024 字节
        model.targetUpperInput = "200"
        XCTAssertNotNil(model.validationMessage(for: jpgInfo))
        XCTAssertTrue(model.validationMessage(for: jpgInfo)?.contains("区间下限") == true)
        XCTAssertNil(model.validationMessage(for: pngInfo))
        XCTAssertEqual(model.validItemCount, 1)

        // PNG 下限刚好差 1 字节（108 + 12 = 120）→ 仍提示至少 +13
        model.targetMode = .absolute
        model.targetUnit = .kb
        model.targetInput = "0.11"    // 112 字节 = 108 + 4
        XCTAssertNotNil(model.validationMessage(for: pngInfo))
        model.targetMode = .randomRange
        model.targetInput = "0.11"
        model.targetUpperInput = "1"
        XCTAssertTrue(model.validationMessage(for: pngInfo)?.contains("至少需要比原图大 13 字节") == true)
    }

    func testExportRandomRangeGivesEachImageRandomSizeWithinRange() async throws {
        let sandbox = try makeSandbox()
        let jpg = sandbox.appendingPathComponent("a.jpg")
        let png = sandbox.appendingPathComponent("b.png")
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("sample_small.jpg"), to: jpg)
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("sample_gray.png"), to: png)
        let model = AppModel(services: FakeServices())
        model.addURLs([jpg, png])
        model.targetMode = .randomRange
        model.targetUnit = .mb
        model.targetInput = "1"
        model.targetUpperInput = "2"
        model.export()
        try await waitUntilNotExporting(model)

        XCTAssertEqual(model.lastSummary?.succeeded.count, 2)
        XCTAssertEqual(model.lastSummary?.failed.count, 0)
        let lower: UInt64 = 1 * 1024 * 1024
        let upper: UInt64 = 2 * 1024 * 1024
        for result in model.lastSummary?.succeeded ?? [] {
            XCTAssertTrue(result.verification.passed)
            XCTAssertTrue((lower...upper).contains(result.targetBytes), "随机结果越界：\(result.targetBytes)")
            let onDisk = try FileManager.default.attributesOfItem(atPath: result.outputURL.path)[.size] as? NSNumber
            XCTAssertEqual(onDisk?.uint64Value, result.targetBytes)
            // 界面记录的抽取结果与实际结果一致
            XCTAssertEqual(model.lastRandomTargets[result.info.url.standardizedFileURL], result.targetBytes)
        }
        XCTAssertEqual(model.lastRandomTargets.count, 2)
        XCTAssertEqual(model.banner?.style, .success)
    }

    func testRandomRangeCanProduceDifferentValuesAcrossRunsAndShowsStatus() async throws {
        let sandbox = try makeSandbox()
        let jpg = sandbox.appendingPathComponent("a.jpg")
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("sample_small.jpg"), to: jpg)
        let model = AppModel(services: FakeServices())
        model.addURLs([jpg])
        model.targetMode = .randomRange
        model.targetUnit = .kb
        model.targetInput = "100"
        model.targetUpperInput = "500"
        model.overwriteExisting = true

        var sizes = Set<UInt64>()
        for _ in 0..<6 {
            model.export()
            try await waitUntilNotExporting(model)
            if let result = model.lastSummary?.succeeded.first {
                XCTAssertTrue((100 * 1024...500 * 1024).contains(result.targetBytes))
                sizes.insert(result.targetBytes)
            }
        }
        XCTAssertEqual(model.lastSummary?.succeeded.count, 1)
        XCTAssertGreaterThan(sizes.count, 1, "多次随机导出应得到不同的体积")

        // 修改区间输入后清空上一次的随机结果
        model.targetUpperInput = "600"
        XCTAssertTrue(model.lastRandomTargets.isEmpty)
        // 切换模式后清空
        model.export()
        try await waitUntilNotExporting(model)
        XCTAssertFalse(model.lastRandomTargets.isEmpty)
        model.targetMode = .absolute
        XCTAssertTrue(model.lastRandomTargets.isEmpty)
    }
}
