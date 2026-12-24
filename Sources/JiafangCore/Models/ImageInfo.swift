import Foundation

/// 从文件头解析出的图片基本信息（不加载整张图像）。
public struct ImageInfo: Equatable, Sendable {
    public let url: URL
    public let format: ImageFormat
    public let fileSize: UInt64
    public let pixelWidth: Int
    public let pixelHeight: Int

    public init(url: URL, format: ImageFormat, fileSize: UInt64, pixelWidth: Int, pixelHeight: Int) {
        self.url = url
        self.format = format
        self.fileSize = fileSize
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

/// 填充引擎的自我保护上限：目标文件最大 4 GB。
public struct FillerLimits: Sendable, Equatable {
    public let maximumTargetBytes: UInt64

    public init(maximumTargetBytes: UInt64 = 4 * 1024 * 1024 * 1024) {
        self.maximumTargetBytes = maximumTargetBytes
    }

    public static let standard = FillerLimits()
}
