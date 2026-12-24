import Foundation

/// 体积单位。采用与上传校验一致的二进制换算：1 MB = 1024 KB = 1,048,576 字节。
public enum SizeUnit: String, CaseIterable, Codable, Sendable, Identifiable {
    case mb = "MB"
    case kb = "KB"

    public var id: String { rawValue }

    public var bytesPerUnit: UInt64 {
        switch self {
        case .mb: return 1024 * 1024
        case .kb: return 1024
        }
    }
}

/// 目标大小语义：
/// - `absolute`：输出文件精确到指定字节数；
/// - `increase`：在每张图片各自原大小基础上增加指定字节数。
public enum TargetKind: String, CaseIterable, Codable, Sendable {
    case absolute
    case increase
}

public struct TargetSpec: Equatable, Sendable {
    public let kind: TargetKind
    public let bytes: UInt64

    public init(kind: TargetKind, bytes: UInt64) {
        self.kind = kind
        self.bytes = bytes
    }

    /// 针对某个原图大小计算输出目标字节数；溢出时返回 nil。
    public func targetBytes(forOriginal originalBytes: UInt64) -> UInt64? {
        switch kind {
        case .absolute:
            return bytes
        case .increase:
            let (sum, overflow) = originalBytes.addingReportingOverflow(bytes)
            return overflow ? nil : sum
        }
    }
}

/// 把用户输入的数字文本解析成字节数（严格校验，不接受字母、负数、多个小数点）。
public enum ByteSizeParser {
    /// 解析 `number + unit` 形式的输入；非法输入返回 nil。
    public static func parse(_ text: String, unit: SizeUnit) -> UInt64? {
        let normalized = text
            .applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text
        let cleaned = normalized
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "_", with: "")
            .filter { !$0.isWhitespace }

        guard !cleaned.isEmpty else { return nil }
        var sawDigit = false
        var sawDot = false
        for character in cleaned {
            if character.isASCII, character.isNumber {
                sawDigit = true
            } else if character == "." {
                if sawDot { return nil }
                sawDot = true
            } else {
                return nil
            }
        }
        guard sawDigit else { return nil }

        let posix = Locale(identifier: "en_US_POSIX")
        guard let decimal = Decimal(string: cleaned, locale: posix), !decimal.isNaN else {
            return nil
        }
        guard decimal > 0 else { return nil }

        var scaled = decimal * Decimal(unit.bytesPerUnit)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .down)
        guard rounded > 0 else { return nil }

        let number = NSDecimalNumber(decimal: rounded)
        guard number.compare(NSDecimalNumber(value: UInt64.max)) != .orderedDescending else {
            return nil
        }
        return number.uint64Value
    }
}

/// 体积文本格式化（统一使用二进制单位，并附带精确字节数）。
public enum ByteFormatter {
    public static func human(_ bytes: UInt64) -> String {
        let kb = 1024.0
        let mb = kb * 1024.0
        let gb = mb * 1024.0
        let value = Double(bytes)
        if value >= gb {
            return String(format: "%.2f GB", value / gb)
        }
        if value >= mb {
            return String(format: "%.2f MB", value / mb)
        }
        if value >= kb {
            return String(format: "%.2f KB", value / kb)
        }
        return "\(bytes) B"
    }

    public static func grouped(_ bytes: UInt64) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = ","
        formatter.usesGroupingSeparator = true
        return formatter.string(from: NSNumber(value: bytes)) ?? "\(bytes)"
    }

    /// 例如："5.00 MB（5,242,880 字节）"
    public static func detailed(_ bytes: UInt64) -> String {
        "\(human(bytes))（\(grouped(bytes)) 字节）"
    }
}
