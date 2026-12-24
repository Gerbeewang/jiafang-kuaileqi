import XCTest
@testable import JiafangCore
@testable import JiafangUI

/// 模拟的系统服务：记录调用、返回预设文件。
@MainActor
final class FakeServices: AppServices {
    var filesToPick: [URL] = []
    var folderToPick: URL?
    var revealed: [[URL]] = []
    var opened: [URL] = []
    var errors: [String] = []
    var settings: [String: String] = [:]

    func pickFiles(allowMultiple: Bool) -> [URL] { filesToPick }
    func pickFolder() -> URL? { folderToPick }
    func revealInFinder(_ urls: [URL]) { revealed.append(urls) }
    func open(_ url: URL) { opened.append(url) }
    func presentError(_ message: String) { errors.append(message) }
    func saveSetting(_ value: String, forKey key: String) { settings[key] = value }
    func loadSetting(forKey key: String) -> String? { settings[key] }
}

@MainActor
final class AppModelTests: XCTestCase {
    var fixtures: URL {
        guard let url = Bundle.module.url(forResource: "Fixtures", withExtension: nil) else {
            fatalError("Fixtures 资源缺失")
        }
        return url
    }

    func makeSandbox() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("jiafang-ui-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    func copyFixture(_ name: String, to directory: URL) throws -> URL {
        let target = directory.appendingPathComponent(name)
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent(name), to: target)
        return target
    }

    /// 等待导出结束（轮询主线程状态）。
    func waitUntilNotExporting(_ model: AppModel, timeout: TimeInterval = 10) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while model.isExporting && Date() < deadline {
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        XCTAssertFalse(model.isExporting, "导出在限定时间内未结束")
    }

    func testAddFilesAndRejectUnsupported() throws {
        let sandbox = try makeSandbox()
        let jpg = try copyFixture("sample_small.jpg", to: sandbox)
        let png = try copyFixture("sample_gray.png", to: sandbox)
        let text = sandbox.appendingPathComponent("note.txt")
        try Data("hello".utf8).write(to: text)

        let services = FakeServices()
        let model = AppModel(services: services)
        model.addURLs([jpg, png, text, jpg])

        XCTAssertEqual(model.items.count, 2, "重复文件与不支持的格式不应加入列表")
        XCTAssertEqual(model.selectedItem?.info.url.lastPathComponent, "sample_small.jpg")
        XCTAssertEqual(model.banner?.style, .warning)
        XCTAssertTrue(model.banner?.text.contains("note.txt") == true)

        // 元信息展示
        let info = model.items[0].info
        XCTAssertEqual(info.format, .jpeg)
        XCTAssertEqual(info.pixelWidth, 240)
        XCTAssertEqual(info.pixelHeight, 180)
        XCTAssertEqual(info.fileSize, 4036)
        XCTAssertEqual(model.items[1].info.format, .png)
        XCTAssertEqual(model.items[1].info.pixelWidth, 64)
        XCTAssertEqual(model.items[1].info.pixelHeight, 48)
    }

    func testPickFilesUsesServices() throws {
        let sandbox = try makeSandbox()
        let jpg = try copyFixture("sample_small.jpg", to: sandbox)
        let services = FakeServices()
        services.filesToPick = [jpg]
        let model = AppModel(services: services)
        model.pickFiles(forBatch: false)
        XCTAssertEqual(model.items.count, 1)
    }

    func testAddFolderImportsAllImagesRecursivelyAndSkipsExports() throws {
        let sandbox = try makeSandbox()
        let nested = sandbox.appendingPathComponent("子目录/再一层", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        _ = try copyFixture("sample_small.jpg", to: sandbox)
        _ = try copyFixture("sample_gray.png", to: nested)
        try Data("not image".utf8).write(to: sandbox.appendingPathComponent("readme.txt"))
        try Data("hidden".utf8).write(to: sandbox.appendingPathComponent(".secret.jpg"))
        // 之前导出的「_快乐版」文件不应被再次导入
        try Data("already exported".utf8).write(to: sandbox.appendingPathComponent("sample_small_快乐版.jpg"))

        let services = FakeServices()
        services.folderToPick = sandbox
        let model = AppModel(services: services)
        model.pickFolder()

        XCTAssertEqual(model.items.map { $0.info.url.lastPathComponent }, ["sample_small.jpg", "sample_gray.png"])
        XCTAssertEqual(model.banner?.style, .info)
        XCTAssertTrue(model.banner?.text.contains("已从文件夹导入 2 张图片") == true)

        // 导出后再次添加同一文件夹：新生成的 _快乐版 不会被重复加入
        model.targetMode = .absolute
        model.targetInput = "2"
        model.targetUnit = .mb
        model.overwriteExisting = true
        model.export()
        let deadline = Date().addingTimeInterval(10)
        while model.isExporting && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        model.clearAll()
        model.pickFolder()
        XCTAssertEqual(model.items.map { $0.info.url.lastPathComponent }, ["sample_small.jpg", "sample_gray.png"])
    }

    func testAddFolderWithNoImagesShowsWarningAndEmptyFolderDoesNothing() throws {
        let sandbox = try makeSandbox()
        let services = FakeServices()
        services.folderToPick = sandbox
        let model = AppModel(services: services)
        model.pickFolder()
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertEqual(model.banner?.style, .warning)
        XCTAssertTrue(model.banner?.text.contains("没有找到 JPG / PNG 图片") == true)
    }

    func testTargetValidationRules() throws {
        let sandbox = try makeSandbox()
        let jpg = try copyFixture("sample_small.jpg", to: sandbox)
        let png = try copyFixture("sample_gray.png", to: sandbox)
        let model = AppModel(services: FakeServices())
        model.addURLs([jpg, png])
        let jpgInfo = model.items[0].info
        let pngInfo = model.items[1].info

        // 小于等于原图大小 → 明确提示，禁止导出（PNG 108 字节仍可填充，故只有 JPG 不可处理）
        model.targetMode = .absolute
        model.targetInput = "1"
        model.targetUnit = .kb
        XCTAssertEqual(model.validationMessage(for: jpgInfo), "目标 1.00 KB 不大于原图 3.94 KB，无法填充（不会截断或压缩原图）")
        XCTAssertFalse(model.canProcess(jpgInfo))
        XCTAssertTrue(model.canProcess(pngInfo))
        XCTAssertEqual(model.validItemCount, 1)
        XCTAssertEqual(model.exportButtonTitle, "开始批量快乐（1 张）")

        // 两张都无法处理时禁止导出
        model.targetUnit = .kb
        model.targetInput = "0.05"
        XCTAssertEqual(model.validItemCount, 0)
        XCTAssertFalse(model.canExport)
        XCTAssertEqual(model.exportButtonTitle, "开始批量快乐（0 张）")
        model.targetInput = "1"
        model.targetUnit = .kb

        // 等于原图大小同样被拒绝
        model.targetUnit = .kb
        model.targetInput = "3.94140625"
        XCTAssertEqual(model.targetBytes(for: jpgInfo), jpgInfo.fileSize)
        XCTAssertNotNil(model.validationMessage(for: jpgInfo))

        // PNG 增量不足 13 字节
        model.targetMode = .absolute
        model.targetUnit = .kb
        model.targetInput = "0.1"
        XCTAssertEqual(model.targetBytes(for: pngInfo), 102)
        XCTAssertNotNil(model.validationMessage(for: pngInfo))

        // 非法输入
        for bad in ["", "abc", "-3", "0", "1.2.3"] {
            model.targetInput = bad
            XCTAssertFalse(model.targetInputIsValid, "输入 \(bad) 应判定为无效")
            XCTAssertNotNil(model.validationMessage(for: jpgInfo))
            XCTAssertEqual(model.targetBytesText, nil)
        }

        // 合法输入
        model.targetInput = "5"
        model.targetUnit = .mb
        XCTAssertTrue(model.targetInputIsValid)
        XCTAssertNil(model.validationMessage(for: jpgInfo))
        XCTAssertNil(model.validationMessage(for: pngInfo))
        XCTAssertEqual(model.targetBytesText, "5.00 MB（5,242,880 字节）")
        XCTAssertEqual(model.canExport, true)
        XCTAssertEqual(model.exportButtonTitle, "开始批量快乐（2 张）")

        // 增加模式：每张图片按各自原图大小计算
        model.targetMode = .increase
        model.targetInput = "1"
        XCTAssertEqual(model.targetBytes(for: jpgInfo), jpgInfo.fileSize + 1024 * 1024)
        XCTAssertEqual(model.targetBytes(for: pngInfo), pngInfo.fileSize + 1024 * 1024)
        XCTAssertEqual(model.targetBytesText, "每张 +1.00 MB（1,048,576 字节）")
        XCTAssertEqual(model.targetBytes(for: jpgInfo)! - jpgInfo.fileSize, 1024 * 1024)
    }

    func testHardcodedTierOffsetsWork() throws {
        let sandbox = try makeSandbox()
        let jpg = try copyFixture("sample_small.jpg", to: sandbox)
        let model = AppModel(services: FakeServices())
        model.addURLs([jpg])
        let info = model.items[0].info
        for mb in [1, 5, 10, 20] {
            model.targetMode = .increase
            model.targetInput = "\(mb)"
            model.targetUnit = .mb
            XCTAssertEqual(model.targetBytes(for: info), info.fileSize + UInt64(mb) * 1024 * 1024)
            XCTAssertNil(model.validationMessage(for: info))
        }
    }

    func testExportSingleImageWritesSameFolderWithExpectedNameAndSize() async throws {
        let sandbox = try makeSandbox()
        let jpg = try copyFixture("sample_small.jpg", to: sandbox)
        let model = AppModel(services: FakeServices())
        model.addURLs([jpg])
        model.targetMode = .absolute
        model.targetInput = "2"
        model.targetUnit = .mb
        let expectedOutput = sandbox.appendingPathComponent("sample_small_快乐版.jpg")
        XCTAssertEqual(model.defaultOutputURL(for: model.items[0].info), expectedOutput)

        model.export()
        XCTAssertTrue(model.isExporting)
        try await waitUntilNotExporting(model)

        XCTAssertEqual(model.banner?.style, .success)
        XCTAssertNotNil(model.lastSummary)
        XCTAssertEqual(model.lastSummary?.succeeded.count, 1)
        XCTAssertEqual(model.lastSummary?.succeeded.first?.outputURL, expectedOutput)
        let attrs = try FileManager.default.attributesOfItem(atPath: expectedOutput.path)
        XCTAssertEqual((attrs[.size] as? NSNumber)?.uint64Value, 2 * 1024 * 1024)
        guard case .success(let result) = model.items[0].state else {
            return XCTFail("列表应显示成功状态")
        }
        XCTAssertTrue(result.verification.passed)
        XCTAssertEqual(model.exportProgress, 1)
        XCTAssertFalse(model.canExport == false)
    }

    func testExportMultipleImagesWithIncreaseModeLeavesEachAtOriginalPlusOffset() async throws {
        let sandbox = try makeSandbox()
        let jpg = try copyFixture("sample_small.jpg", to: sandbox)
        let png = try copyFixture("sample_gray.png", to: sandbox)
        let model = AppModel(services: FakeServices())
        model.addURLs([jpg, png])
        model.targetMode = .increase
        model.targetInput = "1"
        model.targetUnit = .mb
        model.export()
        try await waitUntilNotExporting(model)

        XCTAssertEqual(model.lastSummary?.succeeded.count, 2)
        let outJPG = sandbox.appendingPathComponent("sample_small_快乐版.jpg")
        let outPNG = sandbox.appendingPathComponent("sample_gray_快乐版.png")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: outJPG.path)[.size] as? Int, 4036 + 1024 * 1024)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: outPNG.path)[.size] as? Int, 108 + 1024 * 1024)
        XCTAssertEqual(model.banner?.style, .success)
        XCTAssertTrue(model.banner?.text.contains("共 2 张") == true)
    }

    func testExportSkipsTooSmallButExportsOthersThenExistingNeedsOverwrite() async throws {
        let sandbox = try makeSandbox()
        let jpg = try copyFixture("sample_small.jpg", to: sandbox)
        let model = AppModel(services: FakeServices())
        model.addURLs([jpg])
        model.targetMode = .absolute
        model.targetInput = "2"
        model.targetUnit = .mb
        model.export()
        try await waitUntilNotExporting(model)

        // 第二次导出：输出已存在且未勾选覆盖 → 该张失败并弹窗提示
        model.export()
        try await waitUntilNotExporting(model)
        XCTAssertEqual(model.lastSummary?.failed.count, 1)
        XCTAssertEqual(model.lastSummary?.succeeded.count, 0)
        XCTAssertTrue(model.errorMessage?.contains("已存在同名文件") == true)
        XCTAssertEqual(model.showError, true)
        XCTAssertEqual(model.lastSummary?.failed.count, 1)

        // 勾选覆盖后再导出成功
        model.overwriteExisting = true
        model.export()
        try await waitUntilNotExporting(model)
        XCTAssertEqual(model.lastSummary?.succeeded.count, 1)
        XCTAssertEqual(model.banner?.style, .success)
    }

    func testExportWithInvalidInputShowsErrorAndDoesNotRun() throws {
        let sandbox = try makeSandbox()
        let jpg = try copyFixture("sample_small.jpg", to: sandbox)
        let services = FakeServices()
        let model = AppModel(services: services)
        model.addURLs([jpg])
        model.targetInput = "abc"
        XCTAssertFalse(model.canExport)
        model.export()
        XCTAssertFalse(model.isExporting)
        XCTAssertEqual(services.errors.count, 1)
        XCTAssertTrue(services.errors[0].contains("有效的目标大小"))

        // 目标小于原图
        services.errors.removeAll()
        model.targetInput = "1"
        model.targetUnit = .kb
        model.export()
        XCTAssertFalse(model.isExporting)
        XCTAssertEqual(services.errors.count, 1)
        XCTAssertTrue(services.errors[0].contains("没有可以导出的图片"))
    }

    func testRemoveAndClearList() throws {
        let sandbox = try makeSandbox()
        let jpg = try copyFixture("sample_small.jpg", to: sandbox)
        let png = try copyFixture("sample_gray.png", to: sandbox)
        let model = AppModel(services: FakeServices())
        model.addURLs([jpg, png])
        let first = model.items[0]
        model.remove(first)
        XCTAssertEqual(model.items.count, 1)
        XCTAssertEqual(model.selectedItem?.info.url.lastPathComponent, "sample_gray.png")
        model.clearAll()
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertNil(model.selectedItem)
        XCTAssertNil(model.lastSummary)
    }

    func testRevealAllOutputsUsesServices() async throws {
        let sandbox = try makeSandbox()
        let jpg = try copyFixture("sample_small.jpg", to: sandbox)
        let services = FakeServices()
        let model = AppModel(services: services)
        model.addURLs([jpg])
        model.targetMode = .absolute
        model.targetInput = "2"
        model.targetUnit = .mb
        model.export()
        try await waitUntilNotExporting(model)
        model.revealAllOutputs()
        XCTAssertEqual(services.revealed.count, 1)
        XCTAssertEqual(services.revealed.first?.first?.lastPathComponent, "sample_small_快乐版.jpg")
    }

    func testSettingsArePersistedAndRestored() throws {
        let services = FakeServices()
        let model = AppModel(services: services)
        model.targetMode = .increase
        model.targetInput = "10"
        model.targetUnit = .kb
        XCTAssertEqual(services.settings["JiafangTargetMode"], "increase")
        XCTAssertEqual(services.settings["JiafangTargetInput"], "10")
        XCTAssertEqual(services.settings["JiafangTargetUnit"], "KB")

        let restored = AppModel(services: services)
        XCTAssertEqual(restored.targetMode, .increase)
        XCTAssertEqual(restored.targetInput, "10")
        XCTAssertEqual(restored.targetUnit, .kb)
    }
}
