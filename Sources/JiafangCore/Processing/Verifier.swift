import Foundation

/// 导出后自检结果；任何一项为 false 都意味着导出文件不可信。
public struct VerificationReport: Equatable, Sendable {
    public let originalPrefixPreserved: Bool
    public let originalTailPreserved: Bool
    public let targetSizeReached: Bool
    public let paddingVerified: Bool
    public let imageInfoPreserved: Bool

    public var issues: [String] {
        var result: [String] = []
        if !originalPrefixPreserved { result.append("原图前半部分字节未完整保留") }
        if !originalTailPreserved { result.append("原图尾部字节未完整保留") }
        if !targetSizeReached { result.append("输出体积未达到目标大小") }
        if !paddingVerified { result.append("填充区字节与预期不一致") }
        if !imageInfoPreserved { result.append("输出图片的格式或像素尺寸发生变化") }
        return result
    }

    public var passed: Bool { issues.isEmpty }
}

/// 导出后的字节级自检：
/// 输出文件应当等于「原图 [0, insertOffset) + 填充流 + 原图 [insertOffset, 末尾)」，
/// 并确认体积精确达标、输出图片仍可被解析且格式/像素尺寸不变。
public enum Verifier {
    public static func verify(
        original: ImageInfo,
        outputURL: URL,
        insertOffset: UInt64,
        stream: PaddingStream,
        expectedTotalBytes: UInt64,
        handler: any ImageFormatHandler
    ) -> VerificationReport {
        let chunkSize = 1 << 20
        let outputSize = (try? FileReadHelper.fileSize(of: outputURL)) ?? 0
        let originalSize = original.fileSize
        let tailLength = originalSize >= insertOffset ? originalSize - insertOffset : 0

        var originalPrefixPreserved = false
        var originalTailPreserved = false
        var paddingVerified = false

        if let source = try? FileHandle(forReadingFrom: original.url),
           let target = try? FileHandle(forReadingFrom: outputURL) {
            defer {
                try? source.close()
                try? target.close()
            }

            // 1) 原图 [0, insertOffset) 与输出文件头部逐字节一致
            originalPrefixPreserved = true
            var offset: UInt64 = 0
            while offset < insertOffset {
                let want = Int(min(UInt64(chunkSize), insertOffset - offset))
                guard let left = try? source.read(upToCount: want),
                      let right = try? target.read(upToCount: want),
                      left.count == want, right.count == want, left == right else {
                    originalPrefixPreserved = false
                    break
                }
                offset += UInt64(want)
            }

            // 2) 填充区 [insertOffset, insertOffset + stream.byteCount) 与填充流一致
            let tailStart = insertOffset + stream.byteCount
            if originalPrefixPreserved, outputSize == expectedTotalBytes, outputSize == tailStart + tailLength {
                paddingVerified = true
                do {
                    try target.seek(toOffset: insertOffset)
                    var filled: UInt64 = 0
                    while filled < stream.byteCount {
                        let want = Int(min(UInt64(chunkSize), stream.byteCount - filled))
                        let expected = stream.read(offset: filled, length: want)
                        guard let actual = try target.read(upToCount: want),
                              actual.count == want, actual == expected else {
                            paddingVerified = false
                            break
                        }
                        filled += UInt64(want)
                    }

                    // 3) 原图 [insertOffset, 末尾) 必须原样出现在填充区之后
                    originalTailPreserved = true
                    if paddingVerified {
                        try source.seek(toOffset: insertOffset)
                        var moved: UInt64 = 0
                        while moved < tailLength {
                            let want = Int(min(UInt64(chunkSize), tailLength - moved))
                            guard let left = try? source.read(upToCount: want),
                                  let right = try? target.read(upToCount: want),
                                  left.count == want, right.count == want, left == right else {
                                originalTailPreserved = false
                                break
                            }
                            moved += UInt64(want)
                        }
                        if originalTailPreserved, (try? target.read(upToCount: 1))?.isEmpty == false {
                            originalTailPreserved = false
                        }
                    } else {
                        originalTailPreserved = false
                    }
                } catch {
                    paddingVerified = false
                    originalTailPreserved = false
                }
            }
        }

        // 4) 总大小精确等于目标字节数
        let targetSizeReached = outputSize == expectedTotalBytes

        // 5) 输出图片仍可被正常解析，且格式、像素尺寸与原图一致
        let imageInfoPreserved: Bool
        if let parsed = try? handler.inspect(url: outputURL) {
            imageInfoPreserved = parsed.format == original.format
                && parsed.pixelWidth == original.pixelWidth
                && parsed.pixelHeight == original.pixelHeight
                && parsed.fileSize == expectedTotalBytes
        } else {
            imageInfoPreserved = false
        }

        return VerificationReport(
            originalPrefixPreserved: originalPrefixPreserved,
            originalTailPreserved: originalTailPreserved,
            targetSizeReached: targetSizeReached,
            paddingVerified: paddingVerified,
            imageInfoPreserved: imageInfoPreserved
        )
    }
}
