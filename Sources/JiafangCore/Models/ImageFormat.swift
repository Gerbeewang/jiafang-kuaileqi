import Foundation

/// 图片格式标识。
///
/// 故意做成可扩展的字符串包装类型（而不是封闭 enum）：
/// 后续新增格式时只需实现 `ImageFormatHandler` 并注册一个新值，
/// 核心填充引擎与界面层不需要改动。
public struct ImageFormat: RawRepresentable, Hashable, Sendable, Codable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let jpeg = ImageFormat(rawValue: "JPEG")
    public static let png = ImageFormat(rawValue: "PNG")

    /// 展示名称，例如 "JPG" 更贴近用户日常叫法。
    public var displayName: String {
        switch self {
        case .jpeg: return "JPG"
        case .png: return "PNG"
        default: return rawValue
        }
    }

    /// 该格式允许的原生扩展名（小写）。
    public var fileExtensions: [String] {
        switch self {
        case .jpeg: return ["jpg", "jpeg"]
        case .png: return ["png"]
        default: return [rawValue.lowercased()]
        }
    }

    /// 无法沿用原扩展名时使用的规范扩展名。
    public var canonicalExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .png: return "png"
        default: return rawValue.lowercased()
        }
    }

    /// 一期支持的扩展名集合。
    public static let supportedExtensions: Set<String> = ["jpg", "jpeg", "png"]
}
