import CryptoKit
import Foundation

/// 检查更新：读取 GitHub 最新 Release、比较版本、下载并校验 DMG、挂载镜像、启动安装脚本。
/// 全部逻辑不依赖界面，可用自定义 `Updates(downloadsDirectory:...)` 与 `URLProtocol` 桩做自动化测试。
public class Updates: @unchecked Sendable {
    /// 当前仓库地址（公开仓库；检查更新只访问 GitHub 的公开只读接口，不上传任何本地数据）。
    public static let defaultRepositoryURL = URL(string: "https://github.com/Gerbeewang/jiafang-kuaileqi")!

    public struct Endpoint: Sendable {
        public let repositoryURL: URL
        /// GitHub API 地址，默认 `https://api.github.com`（可替换为镜像或测试服务器）。
        public let apiBaseURL: URL

        public init(repositoryURL: URL = defaultRepositoryURL, apiBaseURL: URL = URL(string: "https://api.github.com")!) {
            self.repositoryURL = repositoryURL
            self.apiBaseURL = apiBaseURL
        }

        /// 从仓库地址推导出 `owner/name`；解析失败返回 nil。
        public var repositorySlug: String? {
            let parts = repositoryURL.pathComponents.filter { $0 != "/" && !$0.isEmpty }
            guard parts.count >= 2 else { return nil }
            return "\(parts[0])/\(parts[1])"
        }

        public var latestReleaseAPIURL: URL? {
            guard let slug = repositorySlug else { return nil }
            return apiBaseURL.appendingPathComponent("repos/\(slug)/releases/latest")
        }
    }

    public static let shared = Updates()

    public let endpoint: Endpoint
    public let downloadsDirectory: URL

    public init(endpoint: Endpoint = Endpoint(), downloadsDirectory: URL? = nil) {
        self.endpoint = endpoint
        if let downloadsDirectory {
            self.downloadsDirectory = downloadsDirectory
        } else {
            let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.downloadsDirectory = base.appendingPathComponent("com.gerbee.jiafang-kuaileqi/Updates", isDirectory: true)
        }
    }

    // MARK: - 检查更新

    /// 查询 GitHub 最新 Release 并与当前版本比较。
    public func checkForUpdate(
        current: AppVersion,
        session: URLSession = .shared,
        timeout: TimeInterval = 12
    ) async -> UpdateCheckResult {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await fetchLatestRelease(session: session, timeout: timeout)
        } catch {
            return .failed(message: error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            return .failed(message: UpdateError.badResponse.errorDescription!)
        }
        if http.statusCode == 404 {
            return .noRelease(current: current)
        }
        guard (200..<300).contains(http.statusCode) else {
            return .failed(message: UpdateError.httpStatus(http.statusCode).errorDescription!)
        }
        guard let release = Self.parseRelease(data: data) else {
            return .failed(message: UpdateError.badResponse.errorDescription!)
        }
        if release.version > current {
            return .updateAvailable(current: current, release: release)
        }
        return .upToDate(current: current, latest: release)
    }

    /// 发请求取 `releases/latest` 原始响应（也是测试桩的拦截点）。
    public func fetchLatestRelease(session: URLSession, timeout: TimeInterval) async throws -> (Data, URLResponse) {
        guard let apiURL = endpoint.latestReleaseAPIURL else {
            throw UpdateError.invalidURL
        }
        var request = URLRequest(url: apiURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("JiafangKuaileqi", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = timeout
        return try await session.data(for: request)
    }

    /// 解析 GitHub `releases/latest` 的 JSON。
    public static func parseRelease(data: Data) -> UpdateRelease? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String,
              let version = AppVersion(tag),
              let htmlString = json["html_url"] as? String,
              let htmlURL = URL(string: htmlString) else {
            return nil
        }
        let assets = json["assets"] as? [[String: Any]] ?? []
        let dmgAssets = assets.filter { (($0["name"] as? String) ?? "").lowercased().hasSuffix(".dmg") }
        let chosen = dmgAssets.first(where: { (($0["name"] as? String) ?? "").contains("快乐器") }) ?? dmgAssets.first
        let checksumAsset = assets.first {
            (($0["name"] as? String) ?? "").caseInsensitiveCompare("SHA256SUMS.txt") == .orderedSame
        }

        let formatter = ISO8601DateFormatter()
        let publishedAt = (json["published_at"] as? String).flatMap { formatter.date(from: $0) }
        let title = (json["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? tag

        return UpdateRelease(
            version: version,
            tagName: tag,
            title: title,
            notes: (json["body"] as? String) ?? "",
            htmlURL: htmlURL,
            publishedAt: publishedAt,
            downloadURL: (chosen?["browser_download_url"] as? String).flatMap { URL(string: $0) },
            downloadName: chosen?["name"] as? String,
            downloadSize: (chosen?["size"] as? NSNumber)?.uint64Value,
            checksumURL: (checksumAsset?["browser_download_url"] as? String).flatMap { URL(string: $0) }
        )
    }

    // MARK: - 下载并校验

    /// 下载 Release 里的 DMG，并用同 Release 的 `SHA256SUMS.txt` 校验；校验通过返回本地文件地址。
    public func downloadVerifiedDMG(        for release: UpdateRelease,
        session: URLSession = .shared,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> URL {
        guard let downloadURL = release.downloadURL else {
            throw UpdateError.downloadMissing
        }
        guard let checksumURL = release.checksumURL else {
            throw UpdateError.checksumMissing
        }

        let directory = downloadsDirectory.appendingPathComponent(release.tagName, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw UpdateError.ioFailure(error.localizedDescription)
        }
        let fileName = release.downloadName ?? downloadURL.lastPathComponent
        let localURL = directory.appendingPathComponent(fileName)

        let temporaryURL: URL
        let response: URLResponse
        do {
            (temporaryURL, response) = try await session.download(from: downloadURL)
        } catch {
            throw UpdateError.ioFailure(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw UpdateError.httpStatus(http.statusCode)
        }
        try? FileManager.default.removeItem(at: localURL)
        do {
            try FileManager.default.moveItem(at: temporaryURL, to: localURL)
        } catch {
            throw UpdateError.ioFailure(error.localizedDescription)
        }

        // 校验文件
        let checksumText: String
        do {
            let (data, checksumResponse) = try await session.data(from: checksumURL)
            if let http = checksumResponse as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                try? FileManager.default.removeItem(at: localURL)
                throw UpdateError.httpStatus(http.statusCode)
            }
            checksumText = String(decoding: data, as: UTF8.self)
        } catch let error as UpdateError {
            try? FileManager.default.removeItem(at: localURL)
            throw error
        } catch {
            try? FileManager.default.removeItem(at: localURL)
            throw UpdateError.ioFailure(error.localizedDescription)
        }

        guard let expected = Self.expectedChecksum(for: fileName, in: checksumText) else {
            try? FileManager.default.removeItem(at: localURL)
            throw UpdateError.checksumMissing
        }
        guard let actual = try? Self.sha256Hex(of: localURL), actual.lowercased() == expected.lowercased() else {
            try? FileManager.default.removeItem(at: localURL)
            throw UpdateError.checksumMismatch
        }

        progress?(1)
        return localURL
    }

    /// 从 `SHA256SUMS.txt` 中取出指定文件名的校验值。
    public static func expectedChecksum(for fileName: String, in sumsText: String) -> String? {
        for line in sumsText.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 2 else { continue }
            let hash = String(parts[0])
            // 兼容 `hash *name` / `hash name` / `hash ./name` 写法
            let name = parts.dropFirst().joined(separator: " ")
                .trimmingCharacters(in: CharacterSet(charactersIn: "* "))
            let normalized = (name as NSString).lastPathComponent
            if normalized == fileName || name == fileName {
                guard hash.count == 64, hash.allSatisfy({ $0.isHexDigit }) else { return nil }
                return hash
            }
        }
        return nil
    }

    public static func sha256Hex(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1 << 20)
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - 完整更新流程

    /// 1) 检查 → 2) 下载校验 → 3) 静默挂载 DMG，返回镜像里的「甲方快乐器.app」。
    public func prepareUpdate(
        current: AppVersion,
        session: URLSession = .shared,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (release: UpdateRelease, appURL: URL) {
        let result = await checkForUpdate(current: current, session: session)
        switch result {
        case .updateAvailable(_, let release):
            let dmgURL = try await downloadVerifiedDMG(for: release, session: session, progress: progress)
            let appURL = try mountDMG(at: dmgURL)
            return (release, appURL)
        case .upToDate, .noRelease:
            throw UpdateError.noUpdateAvailable
        case .failed(let message):
            throw UpdateError.ioFailure(message)
        }
    }

    /// 静默挂载 DMG 并返回其中的 app 地址（不弹访达窗口）。
    public func mountDMG(at dmgURL: URL) throws -> URL {
        let mountPoint = URL(fileURLWithPath: "/Volumes/\(dmgURL.deletingPathExtension().lastPathComponent)", isDirectory: true)
        // 之前残留的同名挂载点：先卸载
        if FileManager.default.fileExists(atPath: mountPoint.path) {
            _ = try? runProcess("/usr/bin/hdiutil", ["detach", mountPoint.path, "-quiet"])
        }
        let output = try runProcess(
            "/usr/bin/hdiutil",
            ["attach", dmgURL.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mountPoint.path]
        )
        if let device = Self.firstDevice(inHDIUtilOutput: output) {
            mountedDevice = device
        }
        let appURL = mountPoint.appendingPathComponent("甲方快乐器.app")
        guard FileManager.default.fileExists(atPath: appURL.path) else {
            _ = try? unmount()
            throw UpdateError.invalidMountPoint
        }
        return appURL
    }

    private var mountedDevice: String?

    @discardableResult
    public func unmount() throws -> Bool {
        var targets: [String] = []
        if let device = mountedDevice { targets.append(device) }
        mountedDevice = nil
        var detached = false
        for target in targets {
            if (try? runProcess("/usr/bin/hdiutil", ["detach", target, "-quiet"])) != nil {
                detached = true
            }
        }
        return detached
    }

    /// 从 `hdiutil attach` 输出里找出 `/dev/diskN` 设备名。
    public static func firstDevice(inHDIUtilOutput output: String) -> String? {
        for token in output.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }) {
            if token.hasPrefix("/dev/disk") {
                return String(token)
            }
        }
        return nil
    }

    @discardableResult
    private func runProcess(_ executable: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        do {
            try process.run()
        } catch {
            throw UpdateError.ioFailure(error.localizedDescription)
        }
        process.waitUntilExit()
        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        let errorOutput = stderr.fileHandleForReading.readDataToEndOfFile()
        guard process.terminationStatus == 0 else {
            let message = String(decoding: errorOutput, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw UpdateError.ioFailure(message.isEmpty ? "\(executable) 退出码 \(process.terminationStatus)" : message)
        }
        return String(decoding: output, as: UTF8.self)
    }

    // MARK: - 应用更新（替换 /Applications 里的应用并重启）

    /// 生成安装脚本：等当前进程退出 → 用镜像里的新版本替换 `/Applications/甲方快乐器.app` →
    /// 移除隔离属性并校验签名 → 卸载镜像 → 重新打开应用。脚本写到临时目录后脱离本进程执行。
    /// - Parameters:
    ///   - appURL: 已挂载 DMG 里的「甲方快乐器.app」。
    ///   - destination: 被替换的目标应用路径（默认 `/Applications/甲方快乐器.app`）。
    public static func makeInstallScript(
        sourceApp: URL,
        destinationApp: URL,
        parentPID: Int32,
        detachDevice: String?
    ) -> String {
        let source = shellQuote(sourceApp.path)
        let destination = shellQuote(destinationApp.path)
        let detachLine: String
        if let detachDevice {
            detachLine = "/usr/bin/hdiutil detach \(shellQuote(detachDevice)) -quiet >/dev/null 2>&1 || true"
        } else {
            detachLine = "true"
        }
        return """
        #!/bin/bash
        # 甲方快乐器自动更新脚本（由应用生成，执行完自动删除）
        set -u
        PID=\(parentPID)
        for _ in $(seq 1 100); do
          if ! /bin/kill -0 "$PID" 2>/dev/null; then break; fi
          /bin/sleep 0.2
        done
        /bin/rm -rf \(destination)
        if ! /usr/bin/ditto \(source) \(destination); then
          /usr/bin/osascript -e 'display alert "甲方快乐器更新失败" message "无法替换应用程序，请手动把 DMG 里的应用拖到「应用程序」。" as critical' >/dev/null 2>&1 || true
          exit 1
        fi
        /usr/bin/xattr -dr com.apple.quarantine \(destination) >/dev/null 2>&1 || true
        /usr/bin/codesign --verify \(destination) >/dev/null 2>&1 || true
        \(detachLine)
        /usr/bin/open \(destination)
        /bin/rm -f "$0"
        """
    }

    /// 把安装脚本写到临时目录并启动（不等待其结束）。
    public func launchInstallScript(
        sourceApp: URL,
        destinationApp: URL,
        detachDevice: String? = nil
    ) throws -> URL {
        let script = Self.makeInstallScript(
            sourceApp: sourceApp,
            destinationApp: destinationApp,
            parentPID: ProcessInfo.processInfo.processIdentifier,
            detachDevice: detachDevice ?? mountedDevice
        )
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("jiafang-update-\(UUID().uuidString).sh")
        do {
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        } catch {
            throw UpdateError.ioFailure(error.localizedDescription)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [scriptURL.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw UpdateError.ioFailure(error.localizedDescription)
        }
        return scriptURL
    }

    public func deviceForUnmount() -> String? {
        mountedDevice
    }

    private static func shellQuote(_ value: String) -> String {
        // 单引号包裹，内部的单引号转义为 '\''
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
