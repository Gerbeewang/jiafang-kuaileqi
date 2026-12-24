import XCTest
@testable import JiafangCore

final class ByteSizeTests: XCTestCase {
    func testParseWholeNumbers() {
        XCTAssertEqual(ByteSizeParser.parse("5", unit: .mb), 5 * 1024 * 1024)
        XCTAssertEqual(ByteSizeParser.parse("512", unit: .kb), 512 * 1024)
        XCTAssertEqual(ByteSizeParser.parse("1", unit: .kb), 1024)
    }

    func testParseDecimalsRoundsDownToWholeByte() {
        XCTAssertEqual(ByteSizeParser.parse("2.5", unit: .mb), 2_621_440)
        XCTAssertEqual(ByteSizeParser.parse("0.5", unit: .kb), 512)
        XCTAssertEqual(ByteSizeParser.parse("1.25", unit: .mb), 1_310_720)
        XCTAssertEqual(ByteSizeParser.parse("0.001", unit: .kb), 1)
    }

    func testParseSubByteRoundsDownToZeroIsRejected() {
        XCTAssertNil(ByteSizeParser.parse("0.0001", unit: .kb))
        XCTAssertNil(ByteSizeParser.parse("0", unit: .mb))
        XCTAssertNil(ByteSizeParser.parse("0.0", unit: .kb))
    }

    func testParseAcceptsFullwidthAndSeparators() {
        XCTAssertEqual(ByteSizeParser.parse("１０．５", unit: .mb), 11_010_048)
        XCTAssertEqual(ByteSizeParser.parse("1,024", unit: .kb), 1_048_576)
        XCTAssertEqual(ByteSizeParser.parse(" 2 ", unit: .mb), 2_097_152)
    }

    func testParseRejectsInvalidInput() {
        XCTAssertNil(ByteSizeParser.parse("", unit: .mb))
        XCTAssertNil(ByteSizeParser.parse("abc", unit: .mb))
        XCTAssertNil(ByteSizeParser.parse("-5", unit: .mb))
        XCTAssertNil(ByteSizeParser.parse("1.2.3", unit: .mb))
        XCTAssertNil(ByteSizeParser.parse("1e3", unit: .mb))
        XCTAssertNil(ByteSizeParser.parse("5MB", unit: .mb))
        XCTAssertNil(ByteSizeParser.parse("5 MB", unit: .mb))
        XCTAssertNil(ByteSizeParser.parse(".", unit: .mb))
        XCTAssertNil(ByteSizeParser.parse("999999999999999999999999999", unit: .mb))
    }

    func testTargetSpecComputation() {
        let absolute = TargetSpec(kind: .absolute, bytes: 10 * 1024 * 1024)
        XCTAssertEqual(absolute.targetBytes(forOriginal: 1234), 10 * 1024 * 1024)
        let increase = TargetSpec(kind: .increase, bytes: 1024)
        XCTAssertEqual(increase.targetBytes(forOriginal: 1_000_000), 1_001_024)
        XCTAssertNil(TargetSpec(kind: .increase, bytes: UInt64.max).targetBytes(forOriginal: 1))
    }

    func testHumanFormattingUsesBinaryUnits() {
        XCTAssertEqual(ByteFormatter.human(512), "512 B")
        XCTAssertEqual(ByteFormatter.human(1024), "1.00 KB")
        XCTAssertEqual(ByteFormatter.human(5 * 1024 * 1024), "5.00 MB")
        XCTAssertEqual(ByteFormatter.human(1024 * 1024 * 1024), "1.00 GB")
        XCTAssertEqual(ByteFormatter.grouped(5_242_880), "5,242,880")
        XCTAssertEqual(ByteFormatter.detailed(5 * 1024 * 1024), "5.00 MB（5,242,880 字节）")
    }
}

final class CRC32Tests: XCTestCase {
    func testKnownVectors() {
        XCTAssertEqual(CRC32.checksum(Data()), 0)
        XCTAssertEqual(CRC32.checksum(Data("123456789".utf8)), UInt32(0xCBF4_3926))
        XCTAssertEqual(CRC32.checksum(Data([0])), UInt32(0xD202_EF8D))
    }

    func testZeroRunUpdateMatchesDirectComputation() {
        let zeros = Data(count: 5000)
        XCTAssertEqual(
            CRC32.finish(CRC32.update(0xFFFF_FFFF, zeros: UInt64(zeros.count))),
            CRC32.checksum(zeros)
        )
        var running: UInt32 = 0xFFFF_FFFF
        running = CRC32.update(running, bytes: Data("abc".utf8))
        running = CRC32.update(running, zeros: 37)
        running = CRC32.update(running, bytes: Data("def".utf8))
        var combined = Data("abc".utf8)
        combined.append(Data(count: 37))
        combined.append(Data("def".utf8))
        XCTAssertEqual(CRC32.finish(running), CRC32.checksum(combined))
    }
}
