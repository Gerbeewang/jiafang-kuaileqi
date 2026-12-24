import Foundation

/// JPG/JPEG 处理器。
///
/// - 识别：文件头 `FF D8 FF`。
/// - 解析：按段扫描到 SOF（帧起始）读取宽高，不加载像素数据。
/// - 填充：追加在文件最末尾（EOI `FF D9` 之后），原文件字节原样保留。
public struct JPEGFormatHandler: ImageFormatHandler {
    public let format: ImageFormat = .jpeg
    public var fileExtensions: [String] { format.fileExtensions }

    public init() {}

    public func matches(header: Data) -> Bool {
        let bytes = [UInt8](header.prefix(3))
        return bytes == [0xFF, 0xD8, 0xFF]
    }

    public func inspect(url: URL) throws -> ImageInfo {
        let fileSize = try FileReadHelper.fileSize(of: url)
        let handle = try FileReadHelper.open(url)
        defer { try? handle.close() }

        let signature = try FileReadHelper.readExact(
            handle, 2,
            failure: .malformedImage("JPG 文件结构异常：文件头不完整")
        )
        guard signature == Data([0xFF, 0xD8]) else {
            throw FillError.malformedImage("JPG 文件结构异常：缺少 SOI 起始标记")
        }

        while true {
            let prefix = try FileReadHelper.readExact(
                handle, 1,
                failure: .malformedImage("JPG 文件结构异常：未找到图像尺寸信息（SOF）")
            )
            guard prefix[prefix.startIndex] == 0xFF else {
                throw FillError.malformedImage("JPG 文件结构异常：标记字节不合法")
            }

            // 跳过标记前连续出现的 0xFF 填充字节。
            var marker = try FileReadHelper.readExact(
                handle, 1,
                failure: .malformedImage("JPG 文件结构异常：标记不完整")
            )[0]
            while marker == 0xFF {
                marker = try FileReadHelper.readExact(
                    handle, 1,
                    failure: .malformedImage("JPG 文件结构异常：标记不完整")
                )[0]
            }

            if Self.isStartOfFrame(marker) {
                let payload = try FileReadHelper.readExact(
                    handle, 7,
                    failure: .malformedImage("JPG 文件结构异常：SOF 段不完整")
                )
                let height = Int(payload.readUInt16BE(at: 3))
                let width = Int(payload.readUInt16BE(at: 5))
                guard width > 0, height > 0 else {
                    throw FillError.malformedImage("JPG 文件结构异常：图像宽高为 0")
                }
                return ImageInfo(
                    url: url,
                    format: .jpeg,
                    fileSize: fileSize,
                    pixelWidth: width,
                    pixelHeight: height
                )
            }

            if marker == 0xD9 || marker == 0xDA {
                throw FillError.malformedImage("JPG 文件结构异常：在图像尺寸信息（SOF）之前遇到结束标记")
            }

            // 无长度字段的独立标记：RSTn、TEM。
            if (0xD0...0xD8).contains(marker) || marker == 0x01 {
                continue
            }

            let lengthData = try FileReadHelper.readExact(
                handle, 2,
                failure: .malformedImage("JPG 文件结构异常：段长度缺失")
            )
            let length = Int(lengthData.readUInt16BE(at: 0))
            guard length >= 2 else {
                throw FillError.malformedImage("JPG 文件结构异常：段长度不合法")
            }
            let position = handle.offsetInFile
            do {
                try handle.seek(toOffset: position + UInt64(length - 2))
            } catch {
                throw FillError.malformedImage("JPG 文件结构异常：数据段超出文件末尾")
            }
        }
    }

    /// 在 EO I（文件末尾）之后追加：前缀为 UTF-8 BOM + 纯文本标记，其余用 0x00 补满。
    public func makeAppendPlan(for url: URL, paddingBytes: UInt64) throws -> AppendPlan {
        let fileSize = try FileReadHelper.fileSize(of: url)
        return AppendPlan(
            insertOffset: fileSize,
            padding: try makePaddingStream(byteCount: paddingBytes)
        )
    }

    /// 追加内容：“\n# 甲方快乐器\n” 前缀，其余用 0x00 补满。
    /// 追加区位于 EOI 之后，不参与图像解码；前缀为纯文本标记，便于识别这是无损填充出的文件。
    public func makePaddingStream(byteCount: UInt64) throws -> PaddingStream {
        let prefix = Self.prefixBytes
        return PaddingStream(byteCount: byteCount) { offset, length in
            var output = Data(count: length)
            let prefixEnd = UInt64(prefix.count)
            if offset < prefixEnd {
                let available = min(UInt64(length), prefixEnd - offset)
                let slice = prefix.subdata(in: Int(offset)..<(Int(offset) + Int(available)))
                output.replaceSubrange(0..<Int(available), with: slice)
            }
            return output
        }
    }

    static let isStartOfFrameMarkers: Set<UInt8> = [
        0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF,
    ]

    static func isStartOfFrame(_ marker: UInt8) -> Bool {
        isStartOfFrameMarkers.contains(marker)
    }

    /// UTF-8 BOM + "\n# 甲方快乐器\n"
    static let prefixBytes: Data = {
        var data = Data([0xEF, 0xBB, 0xBF, 0x0A])
        data.append(contentsOf: Array("# 甲方快乐器\n".utf8))
        return data
    }()
}
