import Foundation
import JiafangCore

// 开发验证工具：不开界面，直接用核心引擎跑一遍真实文件，供独立脚本做字节级/像素级验收。
// 用法：swift run JiafangVerify <文件夹或单张图片> <增加 MB> [--overwrite]
let args = CommandLine.arguments
guard args.count >= 3, let megabytes = UInt64(args[2]) else {
    fputs("用法: JiafangVerify <文件夹或单张图片> <目标 MB>\n", stderr)
    exit(2)
}

let inputPath = args[1]
let isDirectory = (try? FileManager.default.attributesOfItem(atPath: inputPath)[.type] as? FileAttributeType) == .typeDirectory
let urls: [URL]
if isDirectory {
    urls = ImageFileScanner().images(in: URL(fileURLWithPath: inputPath, isDirectory: true))
} else {
    urls = [URL(fileURLWithPath: inputPath)]
}

let engine = FillEngine()
let inspector = ImageInspector()
let planner = OutputPlanner()
let overwrite = args.contains("--overwrite")

var failures = 0
for url in urls {
    do {
        let info = try inspector.inspect(url: url)
        let output = planner.outputURL(for: url, format: info.format)
        let result = try engine.fill(
            info: info,
            target: TargetSpec(kind: .increase, bytes: megabytes * 1024 * 1024),
            outputURL: output,
            overwriteExisting: overwrite
        )
        print("OK  \(url.lastPathComponent)  \(info.pixelWidth)x\(info.pixelHeight)  \(info.fileSize) -> \(result.targetBytes)  pad=\(result.paddingBytes)")
    } catch {
        failures += 1
        print("ERR \(url.lastPathComponent): \((error as? FillError)?.errorDescription ?? error.localizedDescription)")
    }
}
exit(failures == 0 ? 0 : 1)
