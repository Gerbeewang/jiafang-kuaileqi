import XCTest
@testable import JiafangCore

/// 拦截 URLSession 请求的测试桩：按 URL 返回预设响应。
final class StubURLProtocol: URLProtocol {
    struct Stub {
        let statusCode: Int
        let headers: [String: String]
        let body: Data
    }

    nonisolated(unsafe) static var stubs: [String: Stub] = [:]
    nonisolated(unsafe) static var requestedURLs: [URL] = []
    private static let lock = NSLock()

    static func reset() {
        lock.lock()
        stubs = [:]
        requestedURLs = []
        lock.unlock()
    }

    static func set(_ url: String, status: Int = 200, body: Data, headers: [String: String] = ["Content-Type": "application/json"]) {
        lock.lock()
        stubs[urlKey(url)] = Stub(statusCode: status, headers: headers, body: body)
        lock.unlock()
    }

    /// 统一 URL 键：中文等非 ASCII 字符在 URL 里可能被百分号编码，按解码后的绝对字符串做键。
    static func urlKey(_ url: String) -> String {
        if let parsed = URL(string: url) {
            return parsed.absoluteString.removingPercentEncoding ?? url
        }
        return url.removingPercentEncoding ?? url
    }

    static func set(_ url: String, status: Int = 200, text: String) {
        set(url, status: status, body: Data(text.utf8), headers: ["Content-Type": "text/plain"])
    }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        Self.lock.lock()
        Self.requestedURLs.append(url)
        let stub = Self.stubs[url.absoluteString.removingPercentEncoding ?? url.absoluteString]
        Self.lock.unlock()
        guard let stub else {
            let response = HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("{}".utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: stub.statusCode, httpVersion: nil, headerFields: stub.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: stub.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class UpdatesTests: XCTestCase {
    override func setUp() {
        super.setUp()
        StubURLProtocol.reset()
    }

    override func tearDown() {
        StubURLProtocol.reset()
        super.tearDown()
    }

    func releaseJSON(
        tag: String,
        name: String = "",
        body: String = "修复若干问题",
        dmg: String? = "甲方快乐器.dmg",
        withChecksum: Bool = true,
        publishedAt: String = "2026-12-24T06:00:00Z"
    ) -> Data {
        var assets: [[String: Any]] = []
        if let dmg {
            assets.append([
                "name": dmg,
                "browser_download_url": "https://example.test/download/\(dmg)",
                "size": 1234567,
            ])
        }
        if withChecksum {
            assets.append([
                "name": "SHA256SUMS.txt",
                "browser_download_url": "https://example.test/download/SHA256SUMS.txt",
                "size": 128,
            ])
        }
        let json: [String: Any] = [
            "tag_name": tag,
            "name": name.isEmpty ? "甲方快乐器 \(tag)" : name,
            "body": body,
            "html_url": "https://github.com/example/repo/releases/tag/\(tag)",
            "published_at": publishedAt,
            "assets": assets,
        ]
        return try! JSONSerialization.data(withJSONObject: json)
    }

    // MARK: - 版本号

    func testAppVersionParsingAndComparison() {
        XCTAssertEqual(AppVersion("v1.1.0"), AppVersion(major: 1, minor: 1, patch: 0))
        XCTAssertEqual(AppVersion("1.10.2"), AppVersion(major: 1, minor: 10, patch: 2))
        XCTAssertEqual(AppVersion("2.0.0-beta.1"), AppVersion(major: 2, minor: 0, patch: 0))
        XCTAssertEqual(AppVersion("  v0.0.1+build5 "), AppVersion(major: 0, minor: 0, patch: 1))
        XCTAssertNil(AppVersion("abc"))
        XCTAssertEqual(AppVersion("1.2"), AppVersion(major: 1, minor: 2, patch: 0))
        XCTAssertEqual(AppVersion("7"), AppVersion(major: 7, minor: 0, patch: 0))
        XCTAssertNil(AppVersion("1.2.x"))
        XCTAssertNil(AppVersion("1.2.3.4"))
        XCTAssertNil(AppVersion(""))
        XCTAssertTrue(AppVersion(major: 1, minor: 0, patch: 9) < AppVersion(major: 1, minor: 1, patch: 0))
        XCTAssertTrue(AppVersion(major: 1, minor: 9, patch: 0) < AppVersion(major: 2, minor: 0, patch: 0))
        XCTAssertFalse(AppVersion(major: 1, minor: 1, patch: 0) < AppVersion(major: 1, minor: 1, patch: 0))
        XCTAssertEqual(AppVersion(major: 1, minor: 2, patch: 3).description, "1.2.3")
    }

    // MARK: - 解析 Release JSON

    func testParseReleasePicksDMGAndChecksum() {
        let release = Updates.parseRelease(data: releaseJSON(tag: "v1.2.0", body: "新功能\n- 修复"))
        XCTAssertNotNil(release)
        XCTAssertEqual(release?.version, AppVersion(major: 1, minor: 2, patch: 0))
        XCTAssertEqual(release?.tagName, "v1.2.0")
        XCTAssertEqual(release?.title, "甲方快乐器 v1.2.0")
        XCTAssertEqual(release?.notes, "新功能\n- 修复")
        XCTAssertEqual(release?.downloadName, "甲方快乐器.dmg")
        XCTAssertEqual(release?.downloadURL?.absoluteString.removingPercentEncoding, "https://example.test/download/甲方快乐器.dmg")
        XCTAssertEqual(release?.downloadSize, 1234567)
        XCTAssertEqual(release?.checksumURL?.absoluteString, "https://example.test/download/SHA256SUMS.txt")
        XCTAssertNotNil(release?.publishedAt)
    }

    func testParseReleaseRejectsInvalidJSON() {
        XCTAssertNil(Updates.parseRelease(data: Data("not json".utf8)))
        XCTAssertNil(Updates.parseRelease(data: Data(#"{"tag_name":"oops"}"#.utf8)))
    }

    func testParseReleaseWithoutAssetsStillAllowsBrowserDownload() {
        let release = Updates.parseRelease(data: releaseJSON(tag: "v2.0.0", dmg: nil, withChecksum: false))
        XCTAssertNotNil(release)
        XCTAssertNil(release?.downloadURL)
        XCTAssertNil(release?.checksumURL)
    }

    // MARK: - 检查更新

    func testCheckFindsNewerRelease() async {
        let endpoint = Updates.Endpoint(
            repositoryURL: URL(string: "https://github.com/example/repo")!,
            apiBaseURL: URL(string: "https://api.example.test")!
        )
        StubURLProtocol.set("https://api.example.test/repos/example/repo/releases/latest", body: releaseJSON(tag: "v1.2.0"))
        let updates = Updates(endpoint: endpoint, downloadsDirectory: FileManager.default.temporaryDirectory)
        let result = await updates.checkForUpdate(current: AppVersion("1.1.0")!, session: StubURLProtocol.session())
        guard case .updateAvailable(let current, let release) = result else {
            return XCTFail("应发现新版本，实际：\(result)")
        }
        XCTAssertEqual(current, AppVersion("1.1.0")!)
        XCTAssertEqual(release.version, AppVersion("1.2.0")!)
    }

    func testCheckReportsUpToDateWhenSameOrOlder() async {
        let endpoint = Updates.Endpoint(
            repositoryURL: URL(string: "https://github.com/example/repo")!,
            apiBaseURL: URL(string: "https://api.example.test")!
        )
        StubURLProtocol.set("https://api.example.test/repos/example/repo/releases/latest", body: releaseJSON(tag: "v1.1.0"))
        let updates = Updates(endpoint: endpoint, downloadsDirectory: FileManager.default.temporaryDirectory)
        let result = await updates.checkForUpdate(current: AppVersion("1.1.0")!, session: StubURLProtocol.session())
        guard case .upToDate(let current, let latest) = result else {
            return XCTFail("应判定已是最新，实际：\(result)")
        }
        XCTAssertEqual(current, AppVersion("1.1.0")!)
        XCTAssertEqual(latest?.version, AppVersion("1.1.0")!)

        StubURLProtocol.set("https://api.example.test/repos/example/repo/releases/latest", body: releaseJSON(tag: "v1.0.5"))
        let older = await updates.checkForUpdate(current: AppVersion("1.1.0")!, session: StubURLProtocol.session())
        guard case .upToDate = older else {
            return XCTFail("旧版本不应提示更新，实际：\(older)")
        }
    }

    func testCheckHandlesNoReleaseAndServerErrors() async {
        let endpoint = Updates.Endpoint(
            repositoryURL: URL(string: "https://github.com/example/repo")!,
            apiBaseURL: URL(string: "https://api.example.test")!
        )
        let apiURL = "https://api.example.test/repos/example/repo/releases/latest"
        let updates = Updates(endpoint: endpoint, downloadsDirectory: FileManager.default.temporaryDirectory)

        // 404 → 还没有 Release
        let noRelease = await updates.checkForUpdate(current: AppVersion("1.1.0")!, session: StubURLProtocol.session())
        guard case .noRelease = noRelease else {
            return XCTFail("应返回 noRelease，实际：\(noRelease)")
        }

        // 500 → failed
        StubURLProtocol.set(apiURL, status: 500, body: Data("{}".utf8))
        let serverError = await updates.checkForUpdate(current: AppVersion("1.1.0")!, session: StubURLProtocol.session())
        guard case .failed(let message) = serverError else {
            return XCTFail("应返回 failed，实际：\(serverError)")
        }
        XCTAssertTrue(message.contains("500"))

        // 200 但 JSON 不合法 → failed
        StubURLProtocol.set(apiURL, status: 200, body: Data("<html>oops</html>".utf8))
        let badBody = await updates.checkForUpdate(current: AppVersion("1.1.0")!, session: StubURLProtocol.session())
        guard case .failed = badBody else {
            return XCTFail("应返回 failed，实际：\(badBody)")
        }
    }

    // MARK: - SHA256SUMS.txt 解析与校验

    func testExpectedChecksumParsesCommonFormats() {
        let hash = String(repeating: "a1", count: 32)
        let other = String(repeating: "b2", count: 32)
        let text = """
        \(other)  其他文件.zip
        \(hash) *甲方快乐器.dmg
        \(String(repeating: "c3", count: 32))  甲方快乐器.dmg
        """
        // 匹配第一个包含该文件名的行
        XCTAssertEqual(Updates.expectedChecksum(for: "甲方快乐器.dmg", in: text), hash)
        // 标准 `hash  filename` 与 `hash ./filename` 写法
        XCTAssertEqual(
            Updates.expectedChecksum(for: "甲方快乐器.dmg", in: "\(other)  ./甲方快乐器.dmg\n"),
            other
        )
        // 非法 hash / 不存在的文件
        XCTAssertNil(Updates.expectedChecksum(for: "甲方快乐器.dmg", in: "xyz  甲方快乐器.dmg\n"))
        XCTAssertNil(Updates.expectedChecksum(for: "不存在.dmg", in: "\(hash)  甲方快乐器.dmg\n"))
        XCTAssertNil(Updates.expectedChecksum(for: "甲方快乐器.dmg", in: ""))
    }

    func testDownloadVerifiesChecksumAndRejectsMismatch() async throws {
        let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("jiafang-updates-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: sandbox) }

        let endpoint = Updates.Endpoint(
            repositoryURL: URL(string: "https://github.com/example/repo")!,
            apiBaseURL: URL(string: "https://api.example.test")!
        )
        let updates = Updates(endpoint: endpoint, downloadsDirectory: sandbox)
        let release = try XCTUnwrap(Updates.parseRelease(data: releaseJSON(tag: "v1.2.0")))
        let payload = Data("fake dmg bytes".utf8)

        // 正确校验
        let goodSession = StubURLProtocol.session()
        let dmgURL = "https://example.test/download/甲方快乐器.dmg"
        let sumsURL = "https://example.test/download/SHA256SUMS.txt"
        StubURLProtocol.set(dmgURL, body: payload)
        let tempPayloadURL = try writeTemp(payload, in: sandbox)
        StubURLProtocol.set(sumsURL, text: "\(try Updates.sha256Hex(of: tempPayloadURL))  甲方快乐器.dmg\n")
        let local = try await updates.downloadVerifiedDMG(for: release, session: goodSession)
        XCTAssertEqual(try Data(contentsOf: local), payload)
        XCTAssertTrue(local.path.hasPrefix(sandbox.path))

        // 错误的校验值 → 拒绝并删除下载文件
        StubURLProtocol.set(sumsURL, text: "\(String(repeating: "0", count: 64))  甲方快乐器.dmg\n")
        do {
            _ = try await updates.downloadVerifiedDMG(for: release, session: StubURLProtocol.session())
            XCTFail("校验不匹配时应抛错")
        } catch let error as UpdateError {
            XCTAssertEqual(error, .checksumMismatch)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: local.path), "校验失败的文件必须删除")

        // 没有提供校验文件 → 拒绝自动下载
        let noChecksum = Updates.parseRelease(data: releaseJSON(tag: "v1.2.0", withChecksum: false))!
        do {
            _ = try await updates.downloadVerifiedDMG(for: noChecksum, session: StubURLProtocol.session())
            XCTFail("缺少 SHA256SUMS.txt 时应抛错")
        } catch let error as UpdateError {
            XCTAssertEqual(error, .checksumMissing)
        }

        // Release 里没有 DMG → 提示无下载包
        let noDMG = Updates.parseRelease(data: releaseJSON(tag: "v1.2.0", dmg: nil))!
        do {
            _ = try await updates.downloadVerifiedDMG(for: noDMG, session: StubURLProtocol.session())
            XCTFail("没有 DMG 时应抛错")
        } catch let error as UpdateError {
            XCTAssertEqual(error, .downloadMissing)
        }
    }

    private func writeTemp(_ data: Data, in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent("tmp-\(UUID().uuidString)")
        try data.write(to: url)
        return url
    }

    // MARK: - hdiutil 输出解析 / 安装脚本

    func testFirstDeviceParsingFromHDIUtilOutput() {
        let sample = """
        expected   CRC32 $ABCDEF01
        /dev/disk4           GUID_partition_scheme                        *82.0 MB   disk4
        /dev/disk4s1         Apple_HFS                                    /Volumes/甲方快乐器
        """
        XCTAssertEqual(Updates.firstDevice(inHDIUtilOutput: sample), "/dev/disk4")
        XCTAssertNil(Updates.firstDevice(inHDIUtilOutput: "no device here"))
    }

    func testInstallScriptEscapesPathsAndEmbedsPIDAndDetach() {
        let script = Updates.makeInstallScript(
            sourceApp: URL(fileURLWithPath: "/Volumes/甲方快乐器/甲方快乐器.app"),
            destinationApp: URL(fileURLWithPath: "/Applications/甲方快乐器.app"),
            parentPID: 4321,
            detachDevice: "/dev/disk4"
        )
        XCTAssertTrue(script.hasPrefix("#!/bin/bash"))
        XCTAssertTrue(script.contains("PID=4321"))
        XCTAssertTrue(script.contains("/usr/bin/ditto '/Volumes/甲方快乐器/甲方快乐器.app' '/Applications/甲方快乐器.app'"))
        XCTAssertTrue(script.contains("/usr/bin/hdiutil detach '/dev/disk4' -quiet"))
        XCTAssertTrue(script.contains("xattr -dr com.apple.quarantine"))
        XCTAssertTrue(script.contains("/usr/bin/open '/Applications/甲方快乐器.app'"))
        XCTAssertTrue(script.contains("rm -f \"$0\""))

        // 带单引号的路径要正确转义
        let quoted = Updates.makeInstallScript(
            sourceApp: URL(fileURLWithPath: "/tmp/it's app/甲方快乐器.app"),
            destinationApp: URL(fileURLWithPath: "/Applications/甲方快乐器.app"),
            parentPID: 1,
            detachDevice: nil
        )
        XCTAssertTrue(quoted.contains("'/tmp/it'\\''s app/甲方快乐器.app'"))
        XCTAssertTrue(quoted.contains("true"))
    }

    func testInstallScriptActuallyReplacesAppAfterProcessExit() throws {
        // 真实执行生成的脚本：验证“等进程退出 → 替换 → 清理”的完整逻辑，但把目标应用和 open 调用替换为沙盒路径
        let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("jiafang-install-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: sandbox) }

        let sourceApp = sandbox.appendingPathComponent("新版本.app")
        let destinationApp = sandbox.appendingPathComponent("已安装.app")
        try FileManager.default.createDirectory(at: sourceApp.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try Data("new version binary".utf8).write(to: sourceApp.appendingPathComponent("Contents/version.txt"))
        try FileManager.default.createDirectory(at: destinationApp.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try Data("old version".utf8).write(to: destinationApp.appendingPathComponent("Contents/version.txt"))

        // /usr/bin/open 会尝试打开应用；测试里生成脚本后把 open 那行替换为 true，避免真的弹出窗口
        let script = Updates.makeInstallScript(
            sourceApp: sourceApp,
            destinationApp: destinationApp,
            parentPID: 999_999_999, // 不存在的 PID，等待循环立即通过
            detachDevice: nil
        ).replacingOccurrences(of: "/usr/bin/open '\(destinationApp.path)'", with: "true")

        let scriptURL = sandbox.appendingPathComponent("install.sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [scriptURL.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)

        let installed = try String(contentsOf: destinationApp.appendingPathComponent("Contents/version.txt"), encoding: .utf8)
        XCTAssertEqual(installed, "new version binary")
        XCTAssertFalse(FileManager.default.fileExists(atPath: scriptURL.path), "脚本执行完应自删")
    }

    // MARK: - 安装脚本生成后主流程

    func testPrepareUpdateFlowDownloadsVerifiesAndMountsRealDMG() async throws {
        // 用现有 build 里的 DMG（若存在）走一遍完整流程：检查 → 下载 → 校验 → 挂载 → 卸载
        let dmgPath = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/甲方快乐器.dmg")
        guard FileManager.default.fileExists(atPath: dmgPath.path),
              let dmgData = try? Data(contentsOf: dmgPath) else {
            throw XCTSkip("需要先运行 Scripts/build_app.sh 生成 build/甲方快乐器.dmg")
        }
        let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("jiafang-prepare-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: sandbox) }
        let tempDMG = sandbox.appendingPathComponent("甲方快乐器.dmg")
        try dmgData.write(to: tempDMG)
        let hash = try Updates.sha256Hex(of: tempDMG)

        let endpoint = Updates.Endpoint(
            repositoryURL: URL(string: "https://github.com/example/repo")!,
            apiBaseURL: URL(string: "https://api.example.test")!
        )
        StubURLProtocol.set("https://api.example.test/repos/example/repo/releases/latest", body: releaseJSON(tag: "v9.9.9"))
        StubURLProtocol.set("https://example.test/download/甲方快乐器.dmg", body: dmgData, headers: ["Content-Type": "application/octet-stream"])
        StubURLProtocol.set("https://example.test/download/SHA256SUMS.txt", text: "\(hash)  甲方快乐器.dmg\n")

        let updates = Updates(endpoint: endpoint, downloadsDirectory: sandbox.appendingPathComponent("downloads"))
        let prepared = try await updates.prepareUpdate(current: AppVersion("1.1.0")!, session: StubURLProtocol.session())
        XCTAssertEqual(prepared.release.version, AppVersion("9.9.9")!)
        XCTAssertTrue(FileManager.default.fileExists(atPath: prepared.appURL.path))
        XCTAssertEqual(prepared.appURL.lastPathComponent, "甲方快乐器.app")
        XCTAssertNotNil(updates.deviceForUnmount())
        let unmounted = try updates.unmount()
        XCTAssertTrue(unmounted)
        XCTAssertNil(updates.deviceForUnmount())
    }
}
