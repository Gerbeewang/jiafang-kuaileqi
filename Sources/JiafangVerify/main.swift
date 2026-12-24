import Foundation
import JiafangCore

// 开发验证工具：不开界面，直接用核心引擎跑一遍真实文件，供独立脚本做字节级/像素级验收。
// 用法：
//   swift run JiafangVerify <文件夹或单张图片> <增加 MB> [--overwrite]
//   swift run JiafangVerify --update [当前版本号]   （真实请求 GitHub 最新 Release，下载校验并挂载）
let args = CommandLine.arguments

if args.contains("--update") {
    let current = args.first(where: { $0 != "--update" && AppVersion($0) != nil }).flatMap { AppVersion($0) }
        ?? AppVersion("0.0.0")!
    let updates = Updates()
    let done = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var exitCode: Int32 = 1
    // 用 detached 任务避免阻塞主线程/协作线程池
    Task.detached {
        defer { done.signal() }
        let check = await updates.checkForUpdate(current: current)
        switch check {
        case .updateAvailable(_, let release):
            print("check: update available -> v\(release.version) (\(release.downloadName ?? "-"))")
            fflush(stdout)
            do {
                let prepared = try await updates.prepareUpdate(current: current)
                print("downloaded & verified:", prepared.release.downloadName ?? "-")
                print("mounted app:", prepared.appURL.path)
                fflush(stdout)
                guard FileManager.default.fileExists(atPath: prepared.appURL.path) else {
                    print("FAIL: mounted app missing")
                    return
                }
                let verify = Process()
                verify.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
                verify.arguments = ["--verify", prepared.appURL.path]
                try verify.run()
                verify.waitUntilExit()
                print("codesign verify exit:", verify.terminationStatus)
                let unmounted = try updates.unmount()
                print("unmounted:", unmounted)
                exitCode = verify.terminationStatus == 0 ? 0 : 1
            } catch {
                print("FAIL:", (error as? UpdateError)?.errorDescription ?? error.localizedDescription)
            }
        case .upToDate(let current, let latest):
            print("check: up to date (current v\(current), latest \(latest?.tagName ?? "unknown"))")
            exitCode = 0
        case .noRelease:
            print("check: no release published")
            exitCode = 0
        case .failed(let message):
            print("check: failed -", message)
        }
    }
    // 等待任务结束（带总超时）
    let waitResult = done.wait(timeout: .now() + 120)
    if waitResult == .timedOut {
        print("FAIL: timeout")
        exit(3)
    }
    exit(exitCode)
}

guard args.count >= 3, let megabytes = UInt64(args[2]) else {
    fputs("用法: JiafangVerify <文件夹或单张图片> <增加 MB> [--overwrite]  或  JiafangVerify --update [当前版本]\n", stderr)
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
