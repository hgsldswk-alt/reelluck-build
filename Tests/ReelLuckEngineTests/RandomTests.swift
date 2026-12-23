import Foundation
import XCTest
import ReelLuckEngine

final class RandomTests: XCTestCase {
    func testChallengeCodeRoundTrip() throws {
        let vectors: [(UInt16, String)] = [
            (0, "40000B"), (1, "40001E"), (42, "4001AX"), (65535, "41ZZZ0")
        ]
        for (seed, text) in vectors {
            let code = try ChallengeCode(seed: seed)
            XCTAssertEqual(code.text, text)
            XCTAssertEqual(try ChallengeCode(text), code)
            let saved = try JSONEncoder().encode(code)
            XCTAssertEqual(try JSONDecoder().decode(ChallengeCode.self, from: saved), code)
        }
        let maximum = try ChallengeCode(seed: 65535, version: 15, location: 31)
        XCTAssertEqual(maximum.text, "ZZZZZD")
        XCTAssertEqual(try ChallengeCode("ZZZZZD"), maximum)
    }

    func testChallengeCodeRejectsInvalidInput() {
        for input in ["", "20000", "20000Q ", "2O000Q", "20000q", "2-000Q", "鱼000"] {
            XCTAssertThrowsError(try ChallengeCode(input)) { error in
                XCTAssertEqual(error as? ChallengeCode.CodeError, .format)
            }
        }
        for input in ["20000R", "20001Q"] {
            XCTAssertThrowsError(try ChallengeCode(input)) { error in
                XCTAssertEqual(error as? ChallengeCode.CodeError, .checksum)
            }
        }
        XCTAssertThrowsError(try ChallengeCode(seed: 0, version: 16))
        XCTAssertThrowsError(try ChallengeCode(seed: 0, location: 32))
    }

    func testStreamVectorsAndIndependence() throws {
        var streams = Streams(seed: 0)
        let before = streams
        XCTAssertEqual(streams.board.next(), 0xA706DD2F4D197E6F)
        XCTAssertEqual(streams.orders, before.orders)
        XCTAssertEqual(streams.shop, before.shop)
        XCTAssertEqual(streams.orders.next(), 0x46B73E79F0C37C00)
        XCTAssertEqual(streams.shop.next(), 0xEE2751B92135351C)
        let saved = try JSONEncoder().encode(streams)
        var restored = try JSONDecoder().decode(Streams.self, from: saved)
        XCTAssertEqual(restored, streams)
        XCTAssertEqual(restored.board.next(), streams.board.next())
    }

    func testShuffleAndRejection() {
        var streams = Streams(seed: 0)
        var empty: [Int] = []
        var one = [1]
        streams.board.shuffle(&empty)
        streams.board.shuffle(&one)
        XCTAssertEqual(streams, Streams(seed: 0))
        var pond = Array(1...15)
        streams.board.shuffle(&pond)
        XCTAssertEqual(pond, [2, 11, 15, 5, 13, 6, 9, 12, 14, 4, 8, 7, 10, 3, 1])

        var rng = SplitMix64(seed: 0x61C8864680B583EB)
        XCTAssertEqual(rng.index(3), 1)
        XCTAssertEqual(rng.next(), 0x6E789E6AA1B965F4)
    }
}
