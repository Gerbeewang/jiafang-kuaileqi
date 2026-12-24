import XCTest
@testable import JiafangCore
@testable import JiafangUI

/// 测试用的更新服务假实现。
final class FakeUpdateService: UpdateService, @unchecked Sendable {
    var checkResult: UpdateCheckResult = .upToDate(current: AppVersion("1.1.0")!, latest: nil)
    var prepareResult: Result<(release: UpdateRelease, appURL: URL), Error>?
    var launchedSourceURLs: [URL] = []
    var launchedDestinationURLs: [URL] = []
    var checkCallCount = 0
    var prepareCallCount = 0

    nonisolated(unsafe) private var mutableState = 0

    func check(current: AppVersion) async -> UpdateCheckResult {
        checkCallCount += 1
        return checkResult
    }

    func prepare(current: AppVersion, progress: (@Sendable (Double) -> Void)?) async throws -> (release: UpdateRelease, appURL: URL) {
        prepareCallCount += 1
        progress?(0.5)
        progress?(1.0)
        guard let prepareResult else {
            throw UpdateError.ioFailure("未配置 prepareResult")
        }
        return try prepareResult.get()
    }

    func launchInstaller(appURL: URL, destinationApp: URL) throws {
        launchedSourceURLs.append(appURL)
        launchedDestinationURLs.append(destinationApp)
    }
}

@MainActor
final class UpdateAndCoffeeTests: XCTestCase {
    func makeRelease(version: String = "1.2.0", dmg: Bool = true, checksum: Bool = true, notes: String = "修复若干问题") -> UpdateRelease {
        UpdateRelease(
            version: AppVersion(version)!,
            tagName: "v" + version,
            title: "甲方快乐器 v" + version,
            notes: notes,
            htmlURL: URL(string: "https://github.com/example/repo/releases/tag/v" + version)!,
            publishedAt: Date(timeIntervalSince1970: 1_800_000_000),
            downloadURL: dmg ? URL(string: "https://example.test/甲方快乐器.dmg") : nil,
            downloadName: dmg ? "甲方快乐器.dmg" : nil,
            downloadSize: dmg ? 1234567 : nil,
            checksumURL: checksum ? URL(string: "https://example.test/SHA256SUMS.txt") : nil
        )
    }

    func makeModel(updateService: FakeUpdateService) -> (AppModel, FakeServices) {
        let services = FakeServices()
        let model = AppModel(services: services, updateService: updateService)
        return (model, services)
    }

    func waitForUpdate(_ model: AppModel, timeout: TimeInterval = 5) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        // 等待 updateTask 结束（AppModel 内部任务）
        await model.waitForUpdateTask()
        while model.isExporting && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    // MARK: - 检查更新（界面模型）

    func testOpenUpdateSheetShowsUpToDate() async throws {
        let fake = FakeUpdateService()
        fake.checkResult = .upToDate(current: AppVersion("1.1.0")!, latest: makeRelease(version: "1.1.0"))
        let (model, _) = makeModel(updateService: fake)
        model.openUpdateSheet()
        XCTAssertTrue(model.showUpdateSheet)
        XCTAssertEqual(model.updatePhase, .checking)
        await model.waitForUpdateTask()
        guard case .upToDate(let current, let latest) = model.updatePhase else {
            return XCTFail("应显示已是最新，实际：\(model.updatePhase)")
        }
        XCTAssertEqual(current, AppVersion("1.1.0")!)
        XCTAssertEqual(latest?.version, AppVersion("1.1.0")!)
        XCTAssertEqual(fake.checkCallCount, 1)
    }

    func testOpenUpdateSheetShowsAvailableRelease() async throws {
        let fake = FakeUpdateService()
        let release = makeRelease()
        fake.checkResult = .updateAvailable(current: AppVersion("1.1.0")!, release: release)
        let (model, _) = makeModel(updateService: fake)
        model.openUpdateSheet()
        await model.waitForUpdateTask()
        XCTAssertEqual(model.updatePhase, .available(current: AppVersion("1.1.0")!, release: release))
        XCTAssertTrue(model.showUpdateSheet)
    }

    func testAutoCheckOnlyShowsSheetWhenUpdateAvailable() async throws {
        // 静默检查：已是最新 → 不弹窗
        let upToDate = FakeUpdateService()
        upToDate.checkResult = .upToDate(current: AppVersion("1.1.0")!, latest: makeRelease(version: "1.1.0"))
        let (model1, _) = makeModel(updateService: upToDate)
        let handled1 = model1.handleLaunchArguments([UpdateLaunchArguments.autoCheck])
        XCTAssertTrue(handled1)
        await model1.waitForUpdateTask()
        XCTAssertFalse(model1.showUpdateSheet)
        XCTAssertEqual(model1.banner, nil)

        // 有新版本 → 自动弹出更新窗口
        let available = FakeUpdateService()
        available.checkResult = .updateAvailable(current: AppVersion("1.1.0")!, release: makeRelease())
        let (model2, _) = makeModel(updateService: available)
        model2.handleLaunchArguments([UpdateLaunchArguments.autoCheck])
        await model2.waitForUpdateTask()
        XCTAssertTrue(model2.showUpdateSheet)
        guard case .available = model2.updatePhase else {
            return XCTFail("应展示可用更新")
        }

        // 检查失败 → 静默，不打扰
        let failing = FakeUpdateService()
        failing.checkResult = .failed(message: "离线")
        let (model3, _) = makeModel(updateService: failing)
        model3.handleLaunchArguments([UpdateLaunchArguments.autoCheck])
        await model3.waitForUpdateTask()
        XCTAssertFalse(model3.showUpdateSheet)
    }

    func testManualCheckFailureShowsSheet() async throws {
        let fake = FakeUpdateService()
        fake.checkResult = .failed(message: "网络不可用")
        let (model, _) = makeModel(updateService: fake)
        model.openUpdateSheet()
        await model.waitForUpdateTask()
        XCTAssertTrue(model.showUpdateSheet)
        XCTAssertEqual(model.updatePhase, .failed(message: "网络不可用"))
    }

    func testStartUpdateDownloadsThenAsksForRestart() async throws {
        let fake = FakeUpdateService()
        let release = makeRelease()
        fake.checkResult = .updateAvailable(current: AppVersion("1.1.0")!, release: release)
        fake.prepareResult = .success((release: release, appURL: URL(fileURLWithPath: "/Volumes/甲方快乐器/甲方快乐器.app")))
        let (model, _) = makeModel(updateService: fake)
        model.openUpdateSheet()
        await model.waitForUpdateTask()
        model.startUpdate()
        if case .downloading = model.updatePhase {} else {
            return XCTFail("开始下载后应进入 downloading 阶段，实际：\(model.updatePhase)")
        }
        await model.waitForUpdateTask()
        XCTAssertEqual(model.updatePhase, .readyToRestart(release: release))
        XCTAssertEqual(fake.prepareCallCount, 1)
        // 下载阶段不允许关闭弹窗
        model.closeUpdateSheet()
        XCTAssertTrue(model.showUpdateSheet)
        // 完成后可以稍后关闭
        model.dismissUpdateSheet()
        XCTAssertFalse(model.showUpdateSheet)
    }

    func testStartUpdateFailureSurfacesMessage() async throws {
        let fake = FakeUpdateService()
        let release = makeRelease()
        fake.checkResult = .updateAvailable(current: AppVersion("1.1.0")!, release: release)
        fake.prepareResult = .failure(UpdateError.checksumMismatch)
        let (model, _) = makeModel(updateService: fake)
        model.openUpdateSheet()
        await model.waitForUpdateTask()
        model.startUpdate()
        await model.waitForUpdateTask()
        guard case .failed(let message) = model.updatePhase else {
            return XCTFail("应进入 failed，实际：\(model.updatePhase)")
        }
        XCTAssertTrue(message.contains("SHA-256"))
        XCTAssertTrue(model.showUpdateSheet)
    }

    func testPrepareAndInstallLaunchesInstallerThenRequestsTerminate() async throws {
        let fake = FakeUpdateService()
        let release = makeRelease()
        fake.checkResult = .updateAvailable(current: AppVersion("1.1.0")!, release: release)
        fake.prepareResult = .success((release: release, appURL: URL(fileURLWithPath: "/Volumes/甲方快乐器/甲方快乐器.app")))
        let services = FakeServices()
        var launched: [(URL, URL)] = []
        let model = AppModel(
            services: services,
            updateService: fake,
            installerLauncher: { source, destination in
                launched.append((source, destination))
            }
        )

        let expectation = expectation(description: "terminate requested")
        let token = NotificationCenter.default.addObserver(forName: .jiafangRequestTerminate, object: nil, queue: .main) { _ in
            expectation.fulfill()
        }
        defer { NotificationCenter.default.removeObserver(token) }

        model.handleLaunchArguments([UpdateLaunchArguments.prepare])
        await model.waitForUpdateTask()
        await fulfillment(of: [expectation], timeout: 3)

        XCTAssertEqual(launched.count, 1)
        XCTAssertEqual(launched.first?.0.path, "/Volumes/甲方快乐器/甲方快乐器.app")
        XCTAssertEqual(launched.first?.1.path, "/Applications/甲方快乐器.app")
        XCTAssertEqual(model.updatePhase, .installing(release: release))
        XCTAssertTrue(model.showUpdateSheet)
    }

    func testPrepareWithoutAvailableUpdateDoesNotInstall() async throws {
        let fake = FakeUpdateService()
        fake.checkResult = .upToDate(current: AppVersion("1.1.0")!, latest: makeRelease(version: "1.1.0"))
        var launched = 0
        let model = AppModel(
            services: FakeServices(),
            updateService: fake,
            installerLauncher: { _, _ in launched += 1 }
        )
        model.handleLaunchArguments([UpdateLaunchArguments.prepare])
        await model.waitForUpdateTask()
        XCTAssertEqual(launched, 0)
        guard case .upToDate = model.updatePhase else {
            return XCTFail("应显示已是最新，实际：\(model.updatePhase)")
        }
        XCTAssertTrue(model.showUpdateSheet)
    }

    func testInstallLaunchArgumentShowsUpdatedBanner() {
        let fake = FakeUpdateService()
        let (model, _) = makeModel(updateService: fake)
        let handled = model.handleLaunchArguments([UpdateLaunchArguments.install, "--updated-version=1.2.0"])
        XCTAssertTrue(handled)
        XCTAssertEqual(model.banner?.style, .success)
        XCTAssertEqual(model.banner?.text, "已更新到 v1.2.0，继续快乐吧 🎉")
        XCTAssertEqual(model.updatePhase, .idle)

        let (model2, _) = makeModel(updateService: FakeUpdateService())
        model2.handleLaunchArguments([UpdateLaunchArguments.install])
        XCTAssertTrue(model2.banner?.text.contains("已更新到最新版本") == true)
    }

    func testLaunchArgumentsHandledOnlyOnce() {
        let fake = FakeUpdateService()
        let (model, _) = makeModel(updateService: fake)
        XCTAssertTrue(model.handleLaunchArguments([UpdateLaunchArguments.install]))
        model.banner = nil
        XCTAssertFalse(model.handleLaunchArguments([UpdateLaunchArguments.install]))
        XCTAssertNil(model.banner)
    }

    func testOpenReleasesPageUsesServices() {
        let fake = FakeUpdateService()
        let (model, services) = makeModel(updateService: fake)
        model.openReleasesPage()
        XCTAssertEqual(services.opened, [AppInfo.releasesURL])
    }

    // MARK: - 请作者喝咖啡

    func testCoffeeSheetStateAndImagesAvailable() {
        let fake = FakeUpdateService()
        let (model, _) = makeModel(updateService: fake)
        XCTAssertFalse(model.showCoffee)
        model.openCoffee()
        XCTAssertTrue(model.showCoffee)

        // 两张收款码图片必须能从资源包加载
        XCTAssertNotNil(UIResources.wechatPayImage, "微信收款码图片缺失")
        XCTAssertNotNil(UIResources.alipayImage, "支付宝收款码图片缺失")
        XCTAssertGreaterThan(UIResources.wechatPayImage?.size.width ?? 0, 100)
        XCTAssertGreaterThan(UIResources.alipayImage?.size.width ?? 0, 100)

        // 两个平台都有文案与图片
        for platform in CoffeePlatform.allCases {
            XCTAssertNotNil(platform.image)
            XCTAssertFalse(platform.title.isEmpty)
            XCTAssertFalse(platform.caption.isEmpty)
        }
        XCTAssertEqual(CoffeePlatform.allCases.map(\.title), ["微信支付", "支付宝"])
    }

    func testCurrentVersionComesFromBundle() {
        // 测试环境下 Bundle.main 是测试包，回退默认值也要能解析
        XCTAssertNotNil(AppVersion(AppInfo.versionString))
        XCTAssertFalse(AppInfo.versionString.isEmpty)
    }
}
