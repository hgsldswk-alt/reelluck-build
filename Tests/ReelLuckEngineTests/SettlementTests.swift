import XCTest
@testable import ReelLuckEngine

final class SettlementTests: XCTestCase {
    private func board(_ keys: [String], cast: Int = 1, tide: Int = 1,
                       orders: [String] = []) throws -> Game {
        var game = try Game(seed: 0)
        game.state.tide = tide
        game.state.passed = tide - 1
        game.state.cast = cast
        game.state.phase = .board
        game.state.board = Array(repeating: .grass, count: 9)
        for (i, key) in keys.enumerated() where !key.isEmpty {
            let s = try XCTUnwrap(game.rules.symbol(key))
            game.state.board[i] = s.make(i + 1)
        }
        game.state.original = game.state.board
        game.state.pond = game.state.board.filter { $0.id > 0 }
        let rules = game.rules
        game.state.orders = try orders.map { id in
            try XCTUnwrap(rules.orders.first { $0.id == id })
        }
        return game
    }

    func testOpeningStockCoversEachOrderIndividually() throws {
        let g = try Game(seed: 0)
        XCTAssertEqual(g.state.pond.count, 15)
        for order in g.rules.orders {
            XCTAssertTrue(order.satisfied(by: g.state.pond), order.id)
        }
    }

    func testOneInstanceCannotBeDeliveredTwiceOrSold() throws {
        var g = try board(["koi","minnow","minnow","carp","perch"], orders: ["red","big"])
        try g.apply(.collect(line: 0))
        let carp = try XCTUnwrap(g.rules.symbol("carp")).make(4)
        let perch = try XCTUnwrap(g.rules.symbol("perch")).make(5)
        g.state.pond = []
        g.state.basket += [carp, perch]
        let before = g
        XCTAssertThrowsError(try g.apply(.finish([0:[1,2,3], 1:[1]])))
        XCTAssertThrowsError(try g.apply(.finish([0:[2,2,3]])))
        XCTAssertThrowsError(try g.apply(.finish([1:[999]])))
        let one = try g.bill([1:[1]])
        let both: Allocation = [0:[2,3,4], 1:[1]]
        let two = try g.bill(both)
        XCTAssertGreaterThan(one.sales, two.sales)
        XCTAssertEqual(g, before)
        XCTAssertEqual(two.sold.map { $0.id }, [5])
        try g.apply(.finish(both))
        XCTAssertEqual(g.state.coins, before.state.coins + perch.price)
        XCTAssertEqual(g.state.basket, [])
        XCTAssertEqual(g.state.pond.prefix(4).map { $0.kind }, Array(repeating: "minnow", count: 4))
        XCTAssertThrowsError(try g.apply(.finish(both)))
    }

    func testBirdPriorityAndLineScope() throws {
        var g = try board(["heron","minnow","heron","rain","worm"])
        let initial = g.state.coins
        try g.apply(.collect(line: 0))
        let haul = try XCTUnwrap(g.state.history.last?.haul)
        XCTAssertEqual(haul.bites.map { $0.birdID }, [1])
        XCTAssertEqual(haul.bites.map { $0.fish.id }, [2])
        XCTAssertEqual(haul.bites.first?.fish.price, 2)
        XCTAssertTrue(g.state.basket.isEmpty)
        XCTAssertEqual(g.state.coins, initial + 3)
        XCTAssertEqual(g.state.pond.map { $0.id }, [1,3,4,5])
        XCTAssertEqual(try g.bill([:]).sales, 0)
        let other = try board(["koi","heron","minnow"])
        XCTAssertEqual(try other.preview(line: 0).bites.first?.fish.id, 1)
        XCTAssertEqual(try other.preview(line: 0).fish.first?.id, 3)
        let sale = try board(["rain","carp","worm","heron"])
        let f = try XCTUnwrap(sale.preview(line: 0).fish.first)
        XCTAssertEqual(f.price, (4 + 2) * 2)
        XCTAssertEqual(f.size, 2)
    }

    func testSameNetRewardAndEarlyStop() throws {
        var g = try board(["minnow","minnow"], orders: ["twinsRed"])
        XCTAssertFalse(g.canStopEarly)
        XCTAssertThrowsError(try g.apply(.finish([:])))
        try g.apply(.collect(line: 0))
        XCTAssertTrue(g.canStopEarly)
        g.state.basket[1].net = 2
        XCTAssertThrowsError(try g.bill([0:[1,2]]))
        g.state.basket[1].net = 1
        try g.apply(.finish([0:[1,2]]))
        XCTAssertEqual(g.state.pond.prefix(3).map { $0.kind }, ["minnow","minnow","carp"])
        XCTAssertEqual(g.state.phase, .shop)
    }

    func testLastCastCreditedBeforeOrdersAndShop() throws {
        var g = try board(["pike","minnow"], cast: 5, orders: ["big","red"])
        XCTAssertThrowsError(try g.apply(.finish([0:[1]])))
        XCTAssertThrowsError(try g.apply(.finish([:])))
        try g.apply(.collect(line: 0))
        XCTAssertEqual(g.state.phase, .ready)
        XCTAssertThrowsError(try g.apply(.draw))
        XCTAssertThrowsError(try g.apply(.buy("minnow")))
        try g.apply(.finish([0:[1]]))
        XCTAssertEqual(g.state.passed, 1)
        XCTAssertEqual(g.state.score, 8 - 3)
        XCTAssertEqual(g.state.coins, g.rules.initialCoins + 2)
        XCTAssertEqual(g.state.phase, .shop)
        XCTAssertFalse(g.state.stock.isEmpty)
        let announced = g.state.upcoming
        try g.apply(.close)
        XCTAssertEqual(g.state.orders, announced)
        XCTAssertEqual(g.state.cast, 0)

        var fail = try board(["minnow"], cast: 5, orders: ["big","red"])
        try fail.apply(.collect(line: 0))
        try fail.apply(.finish([:]))
        XCTAssertEqual(fail.state.phase, .lost)
        XCTAssertEqual(fail.state.score, 0)
        XCTAssertTrue(fail.state.stock.isEmpty)
    }

    func testBossNeedsBothConditionsAndFailureDoesNotScore() throws {
        for boss in [false, true] {
            for order in [false, true] {
                var g = try board(["pike", boss ? "king" : ""], cast: 5, tide: 5, orders: ["big"])
                g.state.score = 37
                try g.apply(.collect(line: 0))
                try g.apply(.finish(order ? [0:[1]] : [:]))
                let won = boss && order
                XCTAssertEqual(g.state.phase, won ? .won : .lost)
                XCTAssertEqual(g.state.score, won ? 45 : 37)
                XCTAssertEqual(g.state.passed, won ? 5 : 4)
                XCTAssertTrue(g.state.stock.isEmpty)
                XCTAssertThrowsError(try g.apply(.close))
            }
        }
        var eaten = try board(["heron","king","pike"], cast: 5, tide: 5, orders: ["big"])
        try eaten.apply(.collect(line: 0))
        try eaten.apply(.finish([0:[3]]))
        XCTAssertEqual(eaten.state.phase, .lost)
    }

    func testRerollZeroAndOnlyCandidate() throws {
        for n in 8...11 {
            var g = try Game(seed: 1)
            g.state.pond = Array(g.state.pond.prefix(n))
            try g.apply(.draw)
            let candidates = g.rerollCandidates
            XCTAssertEqual(candidates.count, max(0, n - 9))
            let before = g
            if candidates.isEmpty {
                XCTAssertThrowsError(try g.apply(.reroll(0)))
                XCTAssertEqual(g, before)
            } else {
                try g.apply(.reroll(0))
                XCTAssertTrue(candidates.contains(g.state.board[0]))
                XCTAssertEqual(Set(g.state.board.map { $0.id }).count, 9)
                XCTAssertTrue(g.state.pond.contains(before.state.board[0]))
                XCTAssertTrue(g.state.used)
            }
        }
    }

    func testHoldNoCandidateAndFinalCast() throws {
        let cases: [([String], Int)] = [(["minnow"], 1), (["boot"], 5), ([], 1)]
        for (keys, cast) in cases {
            var g = try board(keys, cast: cast)
            g.state.rods.append(.hold)
            try g.apply(.collect(line: 0))
            let before = g
            XCTAssertTrue(g.holdCandidates.isEmpty)
            XCTAssertThrowsError(try g.apply(.hold(0)))
            XCTAssertEqual(g, before)
        }
        var g = try board(["heron","perch"])
        g.state.rods.append(.hold)
        try g.apply(.collect(line: 0))
        XCTAssertThrowsError(try g.apply(.hold(1)))
        XCTAssertFalse(g.state.used)
    }

    func testHoldKeepsInstanceAndProbability() throws {
        for cell in [0, 1] {
            var g = try board(["koi"] + Array(repeating: "boot", count: 8))
            try g.add("boot")
            g.state.rods.append(.hold)
            try g.apply(.collect(line: 2))
            XCTAssertEqual(try g.odds(of: "koi").atLeastOne, 0.9, accuracy: 1e-12)
            try g.apply(.hold(cell))
            let odds = try g.odds(of: "koi")
            XCTAssertEqual(odds.atLeastOne, cell == 0 ? 1.0 : 8.0 / 9.0, accuracy: 1e-12)
            let locked = g.state.board[cell]
            try g.apply(.draw)
            XCTAssertEqual(g.state.board[cell], locked)
            XCTAssertEqual(Set(g.state.board.map { $0.id }).count, 9)
            XCTAssertThrowsError(try g.apply(.reroll(0)))
        }
    }

    func testExtraFishNoIntersectionOrSecondaryEffectsAndSharedCharge() throws {
        var g = try board(["koi","worm","","","minnow","rain"])
        g.state.rods += [.double, .grow]
        let before = g
        XCTAssertThrowsError(try g.apply(.collect(line: 0, second: 3, extra: 0)))
        XCTAssertEqual(g, before)
        let preview = try g.preview(line: 0, second: 1, extra: 4)
        XCTAssertEqual(preview.fish.map { $0.price }, [10,2])
        XCTAssertEqual(g, before)
        try g.apply(.collect(line: 0, second: 1, extra: 4))
        XCTAssertEqual(g.state.basket.map { $0.id }, [1,5])
        XCTAssertTrue(g.state.used)
        var cross = try board(["koi","","","carp"])
        cross.state.rods += [.grow, .double]
        let extra = try cross.preview(line: 0, second: 3, extra: 3)
        XCTAssertEqual(extra.fish.map { $0.id }, [1,4])
        XCTAssertThrowsError(try cross.apply(.grow(0)))
        try cross.apply(.grow(3))
        XCTAssertThrowsError(try cross.apply(.collect(line: 0, second: 3, extra: 3)))
        try cross.apply(.collect(line: 1))
        XCTAssertEqual(cross.state.basket.first?.size, 3)
        XCTAssertEqual(cross.state.basket.first?.price, 4)
    }

    func testSafetyAtZeroCoinsExchangeAndReplacement() throws {
        var g = try Game(seed: 0)
        g.state.phase = .shop
        g.state.tide = 4
        g.state.coins = 0
        g.state.pond = []
        g.state.upcoming = g.rules.orders.filter { $0.id == "twinsBlue" }
        try g.ensureReachable()
        XCTAssertEqual(g.state.pond.map { $0.kind }, ["perch","perch"])
        try g.add("worm")
        try g.add("rain")
        let targets = g.exchangeCandidates
        XCTAssertEqual(targets.count, 2)
        try g.apply(.exchange(targets[0].id))
        XCTAssertThrowsError(try g.apply(.exchange(targets[1].id)))
        g.state.rods = [.hold, .double, .reroll]
        g.state.coins = 10
        g.state.stock = ["grow":1]
        let before = g
        XCTAssertThrowsError(try g.apply(.buy("grow")))
        XCTAssertEqual(g, before)
        try g.apply(.buy("grow", replacing: .hold))
        XCTAssertEqual(g.state.coins, 4)
        try g.apply(.release(targets[1].id))
        XCTAssertEqual(g.state.coins, 2)
        try g.apply(.close)
        XCTAssertEqual(g.state.pond.filter { $0.effect == .boss }.count, 1)
    }
}
