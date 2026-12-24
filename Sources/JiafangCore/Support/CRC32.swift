import Foundation

/// 标准 PNG CRC-32（多项式 0xEDB88320，反射实现）。
public enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = (value & 1) == 1 ? (0xEDB8_8320 ^ (value >> 1)) : (value >> 1)
        }
        return value
    }

    /// 更新运行中的 CRC（调用方负责初始值 0xFFFF_FFFF 与最终取反）。
    @inline(__always)
    public static func update(_ running: UInt32, bytes: Data) -> UInt32 {
        var crc = running
        for byte in bytes {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc
    }

    /// 连续 `count` 个 0x00 字节的增量更新。
    @inline(__always)
    public static func update(_ running: UInt32, zeros count: UInt64) -> UInt32 {
        var crc = running
        var remaining = count
        while remaining > 0 {
            crc = table[Int(crc & 0xFF)] ^ (crc >> 8)
            remaining -= 1
        }
        return crc
    }

    public static func checksum(_ data: Data) -> UInt32 {
        finish(update(0xFFFF_FFFF, bytes: data))
    }

    @inline(__always)
    public static func finish(_ running: UInt32) -> UInt32 {
        running ^ 0xFFFF_FFFF
    }
}
