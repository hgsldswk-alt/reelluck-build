import XCTest
@testable import ReelLuckEngine

final class ItemsTests: XCTestCase {
    private func fish(until casts: Int, _ game: inout Game) throws {
        while game.state.cast < casts {
            try game.apply(.draw)
            try game.apply(.collect(line: 0))
            if game.state.phase == .draft { try game.apply(.pick(nil)) }
        }
    }

    func testExtraCastAndRedraftReplay() throws {
        var game = try Game(seed: 7, version: 3)
        try fish(until: game.rules.casts, &game)
        XCTAssertThrowsError(try game.apply(.draw))
        try game.apply(.extraCast)
        try game.apply(.draw)
        try game.apply(.collect(line: 1))
        XCTAssertEqual(game.state.phase, .draft)
        try game.apply(.redraft)
        XCTAssertEqual(game.state.offer.count, 3)
        XCTAssertEqual(game.state.itemsUsed, 2)
        XCTAssertEqual(try Game(restoring: game.snapshot()), game)
    }

    func testReviveReturnsTheCatchOncePerTide() throws {
        var game = try Game(seed: 7, version: 3)
        try fish(until: game.rules.casts, &game)
        let pond = game.state.pond.count, caught = game.state.basket.count
        try game.apply(.finish([:]))
        XCTAssertEqual(game.state.phase, .lost)
        try game.apply(.revive)
        XCTAssertEqual(game.state.phase, .ready)
        XCTAssertEqual(game.state.cast, 0)
        XCTAssertEqual(game.state.pond.count, pond + caught)
        XCTAssertEqual(try Game(restoring: game.snapshot()), game)
        try fish(until: game.rules.casts, &game)
        try game.apply(.finish([:]))
        XCTAssertThrowsError(try game.apply(.revive))
    }

    func testCoinPurseInTheShop() throws {
        var game = try Game(seed: 7, version: 3)
        game.state.phase = .shop
        let coins = game.state.coins
        try game.apply(.coinPurse)
        XCTAssertEqual(game.state.coins, coins + Game.purseCoins)
    }
}
