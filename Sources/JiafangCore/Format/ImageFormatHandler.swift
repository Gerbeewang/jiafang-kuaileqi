import Foundation

/// 格式处理器：一期内置 JPG 与 PNG，后续扩展新格式只需实现本协议并注册。
public protocol ImageFormatHandler: Sendable {
    var format: ImageFormat { get }
    var fileExtensions: [String] { get }

    /// 根据文件头判断是否由本处理器负责。
    func matches(header: Data) -> Bool

    /// 仅读取文件头，解析格式、体积与像素尺寸（不加载整张图像）。
    func inspect(url: URL) throws -> ImageInfo

    /// 生成拼接方案：插入位置在哪里、填充流长什么样，由格式处理器决定。
    /// - Parameter paddingBytes: 需要增加的字节数；填充流长度必须恰好等于它。
    func makeAppendPlan(for url: URL, paddingBytes: UInt64) throws -> AppendPlan
}

/// 格式处理器注册表（扩展点：新格式在启动时 `register` 即可）。
public struct FormatRegistry: Sendable {
    public private(set) var handlers: [any ImageFormatHandler]

    public init(handlers: [any ImageFormatHandler] = []) {
        self.handlers = handlers
    }

    public mutating func register(_ handler: any ImageFormatHandler) {
        handlers.removeAll { $0.format == handler.format }
        handlers.append(handler)
    }

    /// 读取文件头并匹配处理器；无法识别时抛出 `unsupportedFormat`。
    public func handler(for url: URL) throws -> any ImageFormatHandler {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            throw FillError.unreadableFile(url.path)
        }
        defer { try? handle.close() }
        let header = (try? handle.read(upToCount: 8)) ?? Data()
        if let matched = handlers.first(where: { $0.matches(header: header) }) {
            return matched
        }
        throw FillError.unsupportedFormat(url.lastPathComponent)
    }

    /// 一期内置的标准注册表：JPG + PNG。
    public static let standard: FormatRegistry = {
        var registry = FormatRegistry()
        registry.register(JPEGFormatHandler())
        registry.register(PNGFormatHandler())
        return registry
    }()
}

/// 文件读写小工具。
enum FileReadHelper {
    static func readExact(_ handle: FileHandle, _ count: Int, failure: @autoclosure () -> FillError) throws -> Data {
        let data: Data?
        do {
            data = try handle.read(upToCount: count)
        } catch {
            throw failure()
        }
        guard let data, data.count == count else {
            throw failure()
        }
        return data
    }

    static func open(_ url: URL) throws -> FileHandle {
        do {
            return try FileHandle(forReadingFrom: url)
        } catch {
            throw FillError.unreadableFile(url.path)
        }
    }

    static func metadataSize(of url: URL) -> UInt64? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let number = attributes[.size] as? NSNumber else {
            return nil
        }
        return number.uint64Value
    }

    static func fileSize(of url: URL) throws -> UInt64 {
        guard let size = metadataSize(of: url) else {
            throw FillError.unreadableFile(url.path)
        }
        return size
    }
}
