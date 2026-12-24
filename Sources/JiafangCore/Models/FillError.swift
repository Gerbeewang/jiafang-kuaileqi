import Foundation

/// 填充引擎的全部可预期错误，均带中文说明，可直接展示给用户。
public enum FillError: Error, LocalizedError, Equatable, Sendable {
    case unsupportedFormat(String)
    case unreadableFile(String)
    case malformedImage(String)
    case targetNotPositive
    case targetNotLarger(originalBytes: UInt64, targetBytes: UInt64)
    case targetExceedsLimit(maximumBytes: UInt64)
    case incrementTooSmallForFormat(format: ImageFormat, minimumBytes: UInt64)
    case insufficientDiskSpace(requiredBytes: UInt64, availableBytes: UInt64)
    case outputAlreadyExists(String)
    case writeFailed(String)
    case verificationFailed([String])
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let name):
            return "不支持的文件格式：\(name)（仅支持 JPG / JPEG / PNG 图片）"
        case .unreadableFile(let path):
            return "无法读取文件：\(path)"
        case .malformedImage(let reason):
            return reason
        case .targetNotPositive:
            return "目标大小必须大于 0"
        case .targetNotLarger(let originalBytes, let targetBytes):
            return "目标大小 \(ByteFormatter.human(targetBytes)) 不大于原图大小 \(ByteFormatter.human(originalBytes))，已禁止操作：不会截断或压缩原图"
        case .targetExceedsLimit(let maximumBytes):
            return "目标大小超出上限：最大支持 \(ByteFormatter.human(maximumBytes))"
        case .incrementTooSmallForFormat(let format, let minimumBytes):
            return "增量过小：\(format.displayName) 至少需要增加 \(minimumBytes) 字节，才能写入合规的填充数据块"
        case .insufficientDiskSpace(let requiredBytes, let availableBytes):
            return "磁盘空间不足：需要约 \(ByteFormatter.human(requiredBytes))，当前可用 \(ByteFormatter.human(availableBytes))"
        case .outputAlreadyExists(let path):
            return "输出位置已存在同名文件：\(path)"
        case .writeFailed(let reason):
            return "写入失败：\(reason)"
        case .verificationFailed(let issues):
            return "导出后校验未通过：\(issues.joined(separator: "；"))"
        case .cancelled:
            return "已取消导出"
        }
    }
}
