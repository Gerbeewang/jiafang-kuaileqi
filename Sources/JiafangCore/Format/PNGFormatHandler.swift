import Foundation

/// PNG 处理器。
///
/// - 识别：8 字节 PNG 签名。
/// - 解析：读取 IHDR 块得到宽高。
/// - 填充：在 IEND 结束块之前插入一个私有辅助扩展块（类型 `jFkP`，符合 PNG 规范），
///   CRC-32 按规范计算，数据块总长严格等于目标体积与原图的差值。
///   IEND 及其后原有字节整体后移，原文件所有字节按原顺序完整保留；
///   输出文件从签名到 IEND 都是标准 PNG 结构，通用看图软件与上传校验均可正常识别。
public struct PNGFormatHandler: ImageFormatHandler {
    public let format: ImageFormat = .png
    public var fileExtensions: [String] { format.fileExtensions }

    public init() {}

    public func matches(header: Data) -> Bool {
        header.prefix(8) == Self.signature
    }

    public func inspect(url: URL) throws -> ImageInfo {
        let fileSize = try FileReadHelper.fileSize(of: url)
        let handle = try FileReadHelper.open(url)
        defer { try? handle.close() }

        let signature = try FileReadHelper.readExact(
            handle, 8,
            failure: .malformedImage("PNG 文件结构异常：文件头不完整")
        )
        guard signature == Self.signature else {
            throw FillError.malformedImage("PNG 文件结构异常：文件签名不正确")
        }

        let header = try FileReadHelper.readExact(
            handle, 8,
            failure: .malformedImage("PNG 文件结构异常：缺少 IHDR 数据块")
        )
        let length = header.readUInt32BE(at: 0)
        let type = String(data: header.subdata(in: 4..<8), encoding: .ascii) ?? ""
        guard type == "IHDR", length == 13 else {
            throw FillError.malformedImage("PNG 文件结构异常：第一个数据块不是合法的 IHDR")
        }
        let payload = try FileReadHelper.readExact(
            handle, 13,
            failure: .malformedImage("PNG 文件结构异常：IHDR 数据不完整")
        )
        let width = Int(payload.readUInt32BE(at: 0))
        let height = Int(payload.readUInt32BE(at: 4))
        guard width > 0, height > 0 else {
            throw FillError.malformedImage("PNG 文件结构异常：图像宽高为 0")
        }
        return ImageInfo(
            url: url,
            format: .png,
            fileSize: fileSize,
            pixelWidth: width,
            pixelHeight: height
        )
    }

    /// 顺序遍历数据块，定位 IEND 块起始偏移；新数据块插在它前面。
    public func makeAppendPlan(for url: URL, paddingBytes: UInt64) throws -> AppendPlan {
        let iendOffset = try iendChunkOffset(for: url)
        return AppendPlan(
            insertOffset: iendOffset,
            padding: try makePaddingStream(byteCount: paddingBytes)
        )
    }

    /// 找到 IEND 块的起始偏移（同时验证原文件块结构完整）。
    func iendChunkOffset(for url: URL) throws -> UInt64 {
        let fileSize = try FileReadHelper.fileSize(of: url)
        let handle = try FileReadHelper.open(url)
        defer { try? handle.close() }

        let signature = try FileReadHelper.readExact(
            handle, 8,
            failure: .malformedImage("PNG 文件结构异常：文件头不完整")
        )
        guard signature == Self.signature else {
            throw FillError.malformedImage("PNG 文件结构异常：文件签名不正确")
        }

        var offset: UInt64 = 8
        while true {
            guard let header = try? handle.read(upToCount: 8), header.count == 8 else {
                throw FillError.malformedImage("PNG 文件结构异常：缺少 IEND 结束块")
            }
            let chunkStart = offset
            offset += 8
            let length = UInt64(header.readUInt32BE(at: 0))
            let type = String(data: header.subdata(in: 4..<8), encoding: .ascii) ?? ""
            if type == "IEND" {
                guard chunkStart + 12 <= fileSize else {
                    throw FillError.malformedImage("PNG 文件结构异常：IEND 数据块不完整")
                }
                return chunkStart
            }
            let next = offset + length + 4
            guard next <= fileSize else {
                throw FillError.malformedImage("PNG 文件不完整：数据块 \(type) 超出文件末尾")
            }
            do {
                try handle.seek(toOffset: next)
            } catch {
                throw FillError.malformedImage("PNG 文件结构异常：无法定位到下一个数据块")
            }
            offset = next
        }
    }

    /// 合规私有数据块：`length(4) + "jFkP"(4) + 零字节负载(length) + CRC(4)`，总长恰为 `byteCount`。
    public func makePaddingStream(byteCount: UInt64) throws -> PaddingStream {
        let overhead: UInt64 = 12
        guard byteCount > overhead else {
            throw FillError.incrementTooSmallForFormat(format: .png, minimumBytes: overhead + 1)
        }
        let payloadCount = byteCount - overhead
        guard payloadCount <= UInt64(UInt32.max) else {
            throw FillError.targetExceedsLimit(maximumBytes: UInt64(UInt32.max) + overhead)
        }

        let lengthBytes = [UInt8]([
            UInt8((payloadCount >> 24) & 0xFF),
            UInt8((payloadCount >> 16) & 0xFF),
            UInt8((payloadCount >> 8) & 0xFF),
            UInt8(payloadCount & 0xFF),
        ])
        let typeBytes = Array(Self.chunkType.utf8)

        var running = CRC32.update(0xFFFF_FFFF, bytes: Data(typeBytes))
        running = CRC32.update(running, zeros: payloadCount)
        let crc = CRC32.finish(running)
        let crcBytes = [
            UInt8((crc >> 24) & 0xFF),
            UInt8((crc >> 16) & 0xFF),
            UInt8((crc >> 8) & 0xFF),
            UInt8(crc & 0xFF),
        ]

        let crcStart = UInt64(8) + payloadCount
        return PaddingStream(byteCount: byteCount) { offset, length in
            var output = Data(count: length)
            let requestEnd = offset + UInt64(length)

            // 长度字段 [0, 4)
            if offset < 4 {
                let start = Int(offset)
                let end = Int(min(requestEnd, 4))
                output.replaceSubrange(start..<end, with: lengthBytes[start..<end])
            }
            // 块类型 [4, 8)
            if requestEnd > 4, offset < 8 {
                let start = Int(max(offset, 4) - 4)
                let end = Int(min(requestEnd, 8) - 4)
                let targetStart = Int(max(offset, 4) - offset)
                output.replaceSubrange(targetStart..<(targetStart + (end - start)), with: typeBytes[start..<end])
            }
            // CRC [crcStart, crcStart + 4)
            if requestEnd > crcStart {
                let start = Int(max(offset, crcStart) - crcStart)
                let end = Int(min(requestEnd, crcStart + 4) - crcStart)
                let targetStart = Int(max(offset, crcStart) - offset)
                output.replaceSubrange(targetStart..<(targetStart + (end - start)), with: crcBytes[start..<end])
            }
            return output
        }
    }

    public static let signature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    /// 私有辅助块类型：首字母小写表示 ancillary，大小写组合保证私有性。
    public static let chunkType = "jFkP"
}
