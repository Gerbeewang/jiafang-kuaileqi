import XCTest
@testable import JiafangCore

final class FormatHandlerTests: XCTestCase {
    var fixtures: URL {
        guard let url = Bundle.module.url(forResource: "Fixtures", withExtension: nil) else {
            fatalError("Fixtures 资源缺失")
        }
        return url
    }

    func fixture(_ name: String) -> URL {
        fixtures.appendingPathComponent(name)
    }

    func testJPEGInspectReadsDimensions() throws {
        let info = try ImageInspector().inspect(url: fixture("sample_exif_icc.jpg"))
        XCTAssertEqual(info.format, .jpeg)
        XCTAssertEqual(info.pixelWidth, 640)
        XCTAssertEqual(info.pixelHeight, 480)
        XCTAssertEqual(info.fileSize, 15138)
    }

    func testProgressiveAndTinyJPEGInspect() throws {
        let progressive = try ImageInspector().inspect(url: fixture("sample_progressive_small.jpg"))
        XCTAssertEqual(progressive.pixelWidth, 160)
        XCTAssertEqual(progressive.pixelHeight, 120)
        let tiny = try ImageInspector().inspect(url: fixture("sample_tiny_1x1.jpg"))
        XCTAssertEqual(tiny.pixelWidth, 1)
        XCTAssertEqual(tiny.pixelHeight, 1)
    }

    func testPNGInspectReadsDimensions() throws {
        let alpha = try ImageInspector().inspect(url: fixture("sample_alpha_text.png"))
        XCTAssertEqual(alpha.format, .png)
        XCTAssertEqual(alpha.pixelWidth, 320)
        XCTAssertEqual(alpha.pixelHeight, 200)
        let gray = try ImageInspector().inspect(url: fixture("sample_gray.png"))
        XCTAssertEqual(gray.pixelWidth, 64)
        XCTAssertEqual(gray.pixelHeight, 48)
    }

    func testUnsupportedAndMalformedFilesAreRejected() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("jiafang-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let textURL = directory.appendingPathComponent("note.txt")
        try Data("hello".utf8).write(to: textURL)
        XCTAssertThrowsError(try ImageInspector().inspect(url: textURL)) { error in
            XCTAssertEqual(error as? FillError, .unsupportedFormat("note.txt"))
        }

        let emptyURL = directory.appendingPathComponent("empty.jpg")
        try Data().write(to: emptyURL)
        XCTAssertThrowsError(try ImageInspector().inspect(url: emptyURL))

        let truncatedJPEG = directory.appendingPathComponent("broken.jpeg")
        try Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]).write(to: truncatedJPEG)
        XCTAssertThrowsError(try ImageInspector().inspect(url: truncatedJPEG)) { error in
            guard case .malformedImage = error as? FillError else {
                return XCTFail("应抛出 malformedImage，实际：\(error)")
            }
        }

        let brokenPNG = directory.appendingPathComponent("broken.png")
        var png = PNGFormatHandler.signature
        png.appendUInt32BE(13)
        png.append(Data("IHDR".utf8))
        png.append(contentsOf: [UInt8](repeating: 0, count: 13))
        png.appendUInt32BE(0)
        try png.write(to: brokenPNG)
        XCTAssertThrowsError(try ImageInspector().inspect(url: brokenPNG))

        let missingURL = directory.appendingPathComponent("not-there.jpg")
        XCTAssertThrowsError(try ImageInspector().inspect(url: missingURL))
    }

    func testJPEGPaddingPrefixIsPlainTextMarkerAndRestIsZero() throws {
        let handler = JPEGFormatHandler()
        let stream = try handler.makePaddingStream(byteCount: 128)
        let all = stream.readAll()
        XCTAssertEqual(all.count, 128)
        let prefix = Data([0xEF, 0xBB, 0xBF, 0x0A]) + Data("# 甲方快乐器\n".utf8)
        XCTAssertEqual(all.prefix(prefix.count), prefix)
        XCTAssertEqual(all.dropFirst(prefix.count), Data(count: 128 - prefix.count))
        XCTAssertEqual(stream.read(offset: 2, length: 5), all.subdata(in: 2..<7))
    }

    func testJPEGAppendPlanInsertsAtEnd() throws {
        let url = fixture("sample_small.jpg")
        let size = try FileReadHelper.fileSize(of: url)
        let plan = try JPEGFormatHandler().makeAppendPlan(for: url, paddingBytes: 100)
        XCTAssertEqual(plan.insertOffset, size)
        XCTAssertEqual(plan.padding.byteCount, 100)
    }

    func testPNGPaddingChunkLayoutAndCRC() throws {
        let handler = PNGFormatHandler()
        for total in [13, 14, 100, 65_535, 1_000_000] {
            let stream = try handler.makePaddingStream(byteCount: UInt64(total))
            let all = stream.readAll()
            XCTAssertEqual(all.count, total)
            let payload = total - 12
            XCTAssertEqual(Int(all.readUInt32BE(at: 0)), payload)
            XCTAssertEqual(String(data: all.subdata(in: 4..<8), encoding: .ascii), "jFkP")
            XCTAssertEqual(all.subdata(in: 8..<(8 + payload)), Data(count: payload))
            var crcInput = Data("jFkP".utf8)
            crcInput.append(Data(count: payload))
            XCTAssertEqual(all.readUInt32BE(at: 8 + payload), CRC32.checksum(crcInput))
        }
        XCTAssertThrowsError(try handler.makePaddingStream(byteCount: 12))
    }

    func testPNGAppendPlanInsertsBeforeIEND() throws {
        let url = fixture("sample_gray.png")
        let size = try FileReadHelper.fileSize(of: url)
        let plan = try PNGFormatHandler().makeAppendPlan(for: url, paddingBytes: 100)
        XCTAssertEqual(plan.insertOffset, size - 12)
        XCTAssertEqual(plan.padding.byteCount, 100)
    }

    func testOutputPlannerNaming() {
        let planner = OutputPlanner()
        XCTAssertEqual(
            planner.outputURL(for: URL(fileURLWithPath: "/tmp/a/photo.JPG"), format: .jpeg).path,
            "/tmp/a/photo_快乐版.JPG"
        )
        XCTAssertEqual(
            planner.outputURL(for: URL(fileURLWithPath: "/tmp/a/my.image.jpeg"), format: .jpeg).path,
            "/tmp/a/my.image_快乐版.jpeg"
        )
        XCTAssertEqual(
            planner.outputURL(for: URL(fileURLWithPath: "/tmp/a/pic.png"), format: .png).path,
            "/tmp/a/pic_快乐版.png"
        )
        // 扩展名与真实格式不符时使用规范扩展名
        XCTAssertEqual(
            planner.outputURL(for: URL(fileURLWithPath: "/tmp/a/pic.gif"), format: .png).path,
            "/tmp/a/pic_快乐版.png"
        )
    }
}
