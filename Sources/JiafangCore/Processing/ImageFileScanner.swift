import Foundation

/// 扫描文件夹里的可处理图片（JPG/JPEG/PNG）。
///
/// 规则：
/// - 递归遍历子文件夹，跳过隐藏文件/隐藏目录；
/// - 跳过本工具导出的「_快乐版」文件与临时文件，避免重复处理；
/// - 结果按路径排序，保证每次顺序一致。
public struct ImageFileScanner: Sendable {
    public let skipSuffix: String

    public init(skipSuffix: String = "_快乐版") {
        self.skipSuffix = skipSuffix
    }

    public func images(in directory: URL) -> [URL] {
        let fileManager = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isHiddenKey, .nameKey]
        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return []
        }

        var found: [URL] = []
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isHidden == true { continue }
            guard values.isRegularFile == true else { continue }
            let extensionName = url.pathExtension.lowercased()
            guard ImageFormat.supportedExtensions.contains(extensionName) else { continue }
            if url.pathExtension.lowercased() == "tmp" { continue }
            let stem = url.deletingPathExtension().lastPathComponent
            if !skipSuffix.isEmpty && stem.hasSuffix(skipSuffix) { continue }
            found.append(url.standardizedFileURL)
        }
        // 先按目录分组排序，再按文件名排序：结果稳定且符合“先所在目录、再文件名”的直觉。
        return found.sorted { left, right in
            let leftDir = left.deletingLastPathComponent().path
            let rightDir = right.deletingLastPathComponent().path
            if leftDir != rightDir {
                return leftDir.localizedStandardCompare(rightDir) == .orderedAscending
            }
            return left.lastPathComponent.localizedStandardCompare(right.lastPathComponent) == .orderedAscending
        }
    }
}
