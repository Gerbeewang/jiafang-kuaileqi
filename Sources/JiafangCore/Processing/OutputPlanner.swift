import Foundation

/// 输出文件命名策略：默认 `原文件名_快乐版.扩展名`。
public struct OutputPlanner: Sendable {
    public let suffix: String

    public init(suffix: String = "_快乐版") {
        self.suffix = suffix
    }

    /// 在同一目录下生成默认输出文件名；扩展名沿用原文件（大小写保留），
    /// 若原扩展名与真实格式不符则改用该格式的规范扩展名。
    public func outputURL(for source: URL, format: ImageFormat) -> URL {
        let directory = source.deletingLastPathComponent()
        let stem = source.deletingPathExtension().lastPathComponent
        let originalExtension = source.pathExtension
        let lowercased = originalExtension.lowercased()
        let ext = format.fileExtensions.contains(lowercased) ? originalExtension : format.canonicalExtension
        let filename = ext.isEmpty ? "\(stem)\(suffix)" : "\(stem)\(suffix).\(ext)"
        return directory.appendingPathComponent(filename)
    }
}
