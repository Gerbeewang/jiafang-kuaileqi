import Foundation

/// 语义化版本号：`major.minor.patch`，可带 `v` 前缀或后缀标签（如 `v1.2.0`、`1.2.0-beta.1`）。
public struct AppVersion: Equatable, Comparable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public init?(_ raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") {
            text.removeFirst()
        }
        // 去掉预发布/构建后缀
        if let separator = text.firstIndex(where: { $0 == "-" || $0 == "+" }) {
            text = String(text[..<separator])
        }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count),
              let major = Int(parts[0]),
              major >= 0 else {
            return nil
        }
        let minor = parts.count > 1 ? Int(parts[1]) : 0
        let patch = parts.count > 2 ? Int(parts[2]) : 0
        guard let minor, let patch, minor >= 0, patch >= 0 else {
            return nil
        }
        self.init(major: major, minor: minor, patch: patch)
    }

    public var description: String {
        "\(major).\(minor).\(patch)"
    }

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

/// GitHub 上最新 Release 的信息。
public struct UpdateRelease: Equatable, Sendable {
    public let version: AppVersion
    public let tagName: String
    public let title: String
    public let notes: String
    public let htmlURL: URL
    public let publishedAt: Date?
    public let downloadURL: URL?
    public let downloadName: String?
    public let downloadSize: UInt64?
    /// 同 Release 里的 `SHA256SUMS.txt` 资源地址；自动更新必须校验它。
    public let checksumURL: URL?

    public init(
        version: AppVersion,
        tagName: String,
        title: String,
        notes: String,
        htmlURL: URL,
        publishedAt: Date?,
        downloadURL: URL?,
        downloadName: String?,
        downloadSize: UInt64?,
        checksumURL: URL? = nil
    ) {
        self.version = version
        self.tagName = tagName
        self.title = title
        self.notes = notes
        self.htmlURL = htmlURL
        self.publishedAt = publishedAt
        self.downloadURL = downloadURL
        self.downloadName = downloadName
        self.downloadSize = downloadSize
        self.checksumURL = checksumURL
    }
}

/// 检查更新的结果。
public enum UpdateCheckResult: Equatable, Sendable {
    /// 已是最新版本。
    case upToDate(current: AppVersion, latest: UpdateRelease?)
    /// 有新版本可用。
    case updateAvailable(current: AppVersion, release: UpdateRelease)
    /// 仓库还没有发布任何 Release。
    case noRelease(current: AppVersion)
    /// 检查失败（网络、解析等）。
    case failed(message: String)
}

public enum UpdateError: Error, LocalizedError, Equatable, Sendable {
    case invalidURL
    case httpStatus(Int)
    case badResponse
    case noUpdateAvailable
    case downloadMissing
    case checksumMissing
    case checksumMismatch
    case invalidMountPoint
    case ioFailure(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "更新地址无效"
        case .httpStatus(let code): return "服务器返回 HTTP \(code)"
        case .badResponse: return "服务器响应无法解析"
        case .noUpdateAvailable: return "当前已是最新版本"
        case .downloadMissing: return "该版本没有可下载的 DMG 安装包"
        case .checksumMissing: return "该版本没有提供校验文件（SHA256SUMS.txt），已停止自动下载"
        case .checksumMismatch: return "安装包校验失败（SHA-256 不匹配），已删除下载文件"
        case .invalidMountPoint: return "挂载安装包失败"
        case .ioFailure(let reason): return "操作失败：\(reason)"
        }
    }
}
