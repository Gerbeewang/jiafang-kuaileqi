import Foundation

/// 图片检测入口：只读文件头，拿到格式、像素宽高与字节大小。
public struct ImageInspector: Sendable {
    public let registry: FormatRegistry

    public init(registry: FormatRegistry = .standard) {
        self.registry = registry
    }

    public func inspect(url: URL) throws -> ImageInfo {
        let handler = try registry.handler(for: url)
        return try handler.inspect(url: url)
    }
}
