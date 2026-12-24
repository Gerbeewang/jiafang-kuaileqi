import Foundation

/// 一段可随机读取、结果完全确定的填充字节流。
///
/// 各格式处理器只需描述“追加区的某个偏移上是什么字节”，
/// 写入、校验都通过这个统一接口按块读取，避免把整段填充物放进内存。
public struct PaddingStream: Sendable {
    public let byteCount: UInt64
    private let reader: @Sendable (_ offset: UInt64, _ length: Int) -> Data

    public init(byteCount: UInt64, reader: @escaping @Sendable (_ offset: UInt64, _ length: Int) -> Data) {
        precondition(byteCount > 0, "填充流不能为空")
        self.byteCount = byteCount
        self.reader = reader
    }

    /// 读取 `[offset, offset + length)`，自动截断到流末尾。
    public func read(offset: UInt64, length: Int) -> Data {
        guard offset < byteCount, length > 0 else { return Data() }
        let readable = Int(min(UInt64(length), byteCount - offset))
        let data = reader(offset, readable)
        precondition(data.count == readable, "填充流实现返回的字节数与请求不一致")
        return data
    }

    /// 读取完整填充流（仅用于小数据量的测试与展示）。
    public func readAll() -> Data {
        var result = Data()
        var offset: UInt64 = 0
        let step: UInt64 = 1 << 20
        while offset < byteCount {
            result.append(read(offset: offset, length: Int(min(step, byteCount - offset))))
            offset += step
        }
        return result
    }
}

/// 一次无损填充的“拼接方案”：输出文件 = 原文件 `[0, insertOffset)` + 填充流 + 原文件 `[insertOffset, 末尾)`。
///
/// - JPG：`insertOffset` 等于原文件大小，填充区直接位于文件末尾（EOI 之后）。
/// - PNG：`insertOffset` 指向 IEND 块起始处，填充块（私有扩展 chunk）插在 IEND 之前，
///   IEND 与其后原有字节整体后移——原文件所有字节按原顺序完整保留，同时输出仍是结构完全合规的 PNG。
public struct AppendPlan: Sendable {
    public let insertOffset: UInt64
    public let padding: PaddingStream

    public init(insertOffset: UInt64, padding: PaddingStream) {
        self.insertOffset = insertOffset
        self.padding = padding
    }
}
