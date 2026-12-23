import Foundation
import XCTest
@testable import ReelLuckEngine

final class ReplayTests: XCTestCase {
    private struct Trace: Decodable {
        let code: String
        let steps: [Step]
    }
    private struct Step: Decodable {
        let action, phase: String
        let board, pond, basket, catchIDs, prices, eaten: [Int]
        let coins, score, bonus, net: Int
        let orders, upcoming: [String]
        let stock: [String:Int]

        func command() throws -> Action {
            let parts = action.split(separator: " ").map(String.init)
            let arg = parts.dropFirst().first ?? ""
            switch parts.first {
            case "draw": return .draw
            case "reroll": return .reroll(try XCTUnwrap(Int(arg)))
            case "collect": return .collect(line: try XCTUnwrap(Int(arg)))
            case "buy": return .buy(arg)
            case "close": return .close
            case "finish":
                var plan: Allocation = [:]
                for pair in parts.dropFirst() {
                    let split = pair.split(separator: "=")
                    guard split.count == 2 else { throw EngineError.invalidPlan }
                    let i = try XCTUnwrap(Int(split[0]))
                    plan[i] = try split[1].split(separator: ",").map { try XCTUnwrap(Int($0)) }
                }
                return .finish(plan)
            default: throw EngineError.illegalMove
            }
        }
    }

    func testPythonTraceAndSameCodeEveryStep() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Trace", withExtension: "json"))
        let trace = try JSONDecoder().decode(Trace.self, from: Data(contentsOf: url))
        let code = try ChallengeCode(trace.code)
        var a = try Game(code: code)
        var b = try Game(seed: code.seed)
        for (index, row) in trace.steps.enumerated() {
            let action = try row.command()
            if a.state.phase == .board {
                for line in Game.lines.indices { _ = try a.preview(line: line) }
            }
            try a.apply(action, sequence: index + 1)
            try b.apply(action)
            let s = a.state
            let label = "step \(index + 1) \(row.action)"
            XCTAssertEqual(a, b, label)
            XCTAssertEqual(s.phase.rawValue, row.phase, label)
            XCTAssertEqual(s.board.map { $0.id }, row.board, label)
            XCTAssertEqual(s.basket.map { $0.id }, row.basket, label)
            XCTAssertEqual(s.pond.map { $0.id }, row.pond, label)
            XCTAssertEqual(s.orders.map { $0.id }, row.orders, label)
            XCTAssertEqual(s.upcoming.map { $0.id }, row.upcoming, label)
            XCTAssertEqual(s.stock, row.stock, label)
            XCTAssertEqual(s.coins, row.coins, label)
            XCTAssertEqual(s.score, row.score, label)
            if case .collect = action {
                let haul = try XCTUnwrap(s.history.last?.haul)
                XCTAssertEqual(haul.fish.map { $0.id }, row.catchIDs, label)
                XCTAssertEqual(haul.fish.map { $0.price }, row.prices, label)
                XCTAssertEqual(haul.bites.map { $0.fish.id }, row.eaten, label)
                XCTAssertEqual(haul.bonus, row.bonus, label)
            }
            if case .finish = action { XCTAssertEqual(s.bills.last?.net, row.net, label) }
            b = try Game(restoring: b.snapshot())
        }
        XCTAssertEqual(a.state.phase, .won)
        XCTAssertEqual(a.state.code.text, trace.code)
        XCTAssertEqual(a.state.compare(to: b.state), .orderedSame)
    }

    private struct TraceFile: Decodable {
        let traces: [TraceV3]
    }
    private struct TraceV3: Decodable {
        let code: String
        let steps: [StepV3]
    }
    private struct StepV3: Decodable {
        let action, phase: String
        let board, pond, basket, caught, orders, upcoming, offer, rods: [String]
        let stock: [String:Int]
        let eaten: [Int]
        let coins, score, passed, bonus, net: Int

        func command() throws -> Action {
            let parts = action.split(separator: " ").map(String.init)
            let args = Array(parts.dropFirst())
            let numbers = args.map { Int($0) }
            func int(_ i: Int) throws -> Int { try XCTUnwrap(i < numbers.count ? numbers[i] : nil) }
            switch parts.first {
            case "draw": return .draw
            case "close": return .close
            case "reroll": return .reroll(try int(0))
            case "grow": return .grow(try int(0))
            case "hold": return .hold(try int(0))
            case "exchange": return .exchange(try int(0))
            case "release": return .release(try int(0))
            case "collect":
                return .collect(line: try int(0), second: args.count > 1 ? numbers[1] : nil,
                                extra: args.count > 2 ? numbers[2] : nil)
            case "pick": return .pick(args.first == "-" ? nil : args.first)
            case "buy":
                return .buy(try XCTUnwrap(args.first), replacing: args.count > 1 ? Rod(rawValue: args[1]) : nil)
            case "finish":
                var plan: Allocation = [:]
                for pair in args {
                    let split = pair.split(separator: "=")
                    guard split.count == 2, let i = Int(split[0]) else { throw EngineError.invalidPlan }
                    plan[i] = split[1].split(separator: ",").compactMap { Int($0) }
                }
                return .finish(plan)
            default: throw EngineError.illegalMove
            }
        }
    }

    func testPythonTracesV3() throws {
        continueAfterFailure = false
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Trace_v3", withExtension: "json"))
        let file = try JSONDecoder().decode(TraceFile.self, from: Data(contentsOf: url))
        XCTAssertGreaterThanOrEqual(file.traces.count, 4)
        func text(_ p: Piece) -> String { "\(p.id):\(p.kind):\(p.size):\(p.price)" }
        for trace in file.traces {
            var game = try Game(code: ChallengeCode(trace.code))
            for (index, row) in trace.steps.enumerated() {
                let label = "\(trace.code) step \(index + 1) \(row.action)"
                if game.state.phase == .board {
                    for line in Game.lines.indices { _ = try game.preview(line: line) }
                }
                let action = try row.command()
                try game.apply(action)
                let s = game.state
                XCTAssertEqual(s.phase.rawValue, row.phase, label)
                XCTAssertEqual(s.board.map(text), row.board, label)
                XCTAssertEqual(s.pond.map(text), row.pond, label)
                XCTAssertEqual(s.basket.map(text), row.basket, label)
                XCTAssertEqual(s.orders.map { $0.id }, row.orders, label)
                XCTAssertEqual(s.upcoming.map { $0.id }, row.upcoming, label)
                XCTAssertEqual(s.stock, row.stock, label)
                XCTAssertEqual(s.offer, row.offer, label)
                XCTAssertEqual(s.rods.map { $0.rawValue }, row.rods, label)
                XCTAssertEqual(s.coins, row.coins, label)
                XCTAssertEqual(s.score, row.score, label)
                XCTAssertEqual(s.passed, row.passed, label)
                if case .collect = action {
                    let haul = try XCTUnwrap(s.history.last?.haul)
                    XCTAssertEqual(haul.fish.map(text), row.caught, label)
                    XCTAssertEqual(haul.bites.map { $0.fish.id }, row.eaten, label)
                    XCTAssertEqual(haul.bonus, row.bonus, label)
                }
                if case .finish = action { XCTAssertEqual(s.bills.last?.net, row.net, label) }
                if index % 20 == 0 {
                    XCTAssertEqual(try Game(restoring: game.snapshot()), game, label)
                }
            }
        }
    }

    private struct TraceFileV4: Decodable {
        let traces: [TraceV4]
    }
    private struct TraceV4: Decodable {
        let code: String
        let steps: [StepV4]
    }
    private struct StepV4: Decodable {
        let action, phase: String
        let board, pond, basket, caught, orders, upcoming, offer, rods, charms, charmOffer, charmStock: [String]
        let stock: [String:Int]
        let eaten: [Int]
        let coins, score, passed, bonus, points, net: Int

        func command() throws -> Action {
            let parts = action.split(separator: " ").map(String.init)
            let args = Array(parts.dropFirst())
            func int(_ i: Int) throws -> Int { try XCTUnwrap(i < args.count ? Int(args[i]) : nil) }
            let key = args.first == "-" ? nil : args.first
            switch parts.first {
            case "draw": return .draw
            case "close": return .close
            case "recast": return .recast
            case "redraw": return .redraw
            case "endless": return .endless
            case "reroll": return .reroll(try int(0))
            case "grow": return .grow(try int(0))
            case "hold": return .hold(try int(0))
            case "swap": return .swap(try int(0), try int(1))
            case "sweep": return .sweep(try int(0))
            case "clone": return .clone(try int(0))
            case "exchange": return .exchange(try int(0))
            case "release": return .release(try int(0))
            case "collect":
                return .collect(line: try int(0), second: args.count > 1 ? Int(args[1]) : nil,
                                extra: args.count > 2 ? Int(args[2]) : nil)
            case "pick": return .pick(key)
            case "charm": return .pickCharm(key)
            case "buycharm": return .buyCharm(try XCTUnwrap(args.first))
            case "buy":
                return .buy(try XCTUnwrap(args.first), replacing: args.count > 1 ? Rod(rawValue: args[1]) : nil)
            case "finish":
                var plan: Allocation = [:]
                for pair in args {
                    let split = pair.split(separator: "=")
                    guard split.count == 2, let i = Int(split[0]) else { throw EngineError.invalidPlan }
                    plan[i] = split[1].split(separator: ",").compactMap { Int($0) }
                }
                return .finish(plan)
            default: throw EngineError.illegalMove
            }
        }
    }

    func testPythonTracesV4() throws {
        continueAfterFailure = false
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Trace_v4", withExtension: "json"))
        let file = try JSONDecoder().decode(TraceFileV4.self, from: Data(contentsOf: url))
        XCTAssertGreaterThanOrEqual(file.traces.count, 12)
        func text(_ p: Piece) -> String { "\(p.id):\(p.kind):\(p.size):\(p.price)" }
        for trace in file.traces {
            var game = try Game(code: ChallengeCode(trace.code))
            for (index, row) in trace.steps.enumerated() {
                let label = "\(trace.code) step \(index + 1) \(row.action)"
                if game.state.phase == .board {
                    for line in game.linesAllowed { _ = try game.preview(line: line) }
                }
                let action = try row.command()
                try game.apply(action)
                let s = game.state
                XCTAssertEqual(s.phase.rawValue, row.phase, label)
                XCTAssertEqual(s.board.map(text), row.board, label)
                XCTAssertEqual(s.pond.map(text), row.pond, label)
                XCTAssertEqual(s.basket.map(text), row.basket, label)
                XCTAssertEqual(s.orders.map { $0.id }, row.orders, label)
                XCTAssertEqual(s.upcoming.map { $0.id }, row.upcoming, label)
                XCTAssertEqual(s.stock, row.stock, label)
                XCTAssertEqual(s.offer, row.offer, label)
                XCTAssertEqual(s.rods.map { $0.rawValue }, row.rods, label)
                XCTAssertEqual(s.charms, row.charms, label)
                XCTAssertEqual(s.charmOffer, row.charmOffer, label)
                XCTAssertEqual(s.charmStock, row.charmStock, label)
                XCTAssertEqual(s.coins, row.coins, label)
                XCTAssertEqual(s.score, row.score, label)
                XCTAssertEqual(s.passed, row.passed, label)
                if case .collect = action {
                    let haul = try XCTUnwrap(s.history.last?.haul)
                    XCTAssertEqual(haul.fish.map(text), row.caught, label)
                    XCTAssertEqual(haul.bites.map { $0.fish.id }, row.eaten, label)
                    XCTAssertEqual(haul.bonus, row.bonus, label)
                    XCTAssertEqual(haul.points, row.points, label)
                }
                if case .finish = action { XCTAssertEqual(s.bills.last?.net, row.net, label) }
                if index % 25 == 0 {
                    XCTAssertEqual(try Game(restoring: game.snapshot()), game, label)
                }
            }
        }
    }

    func testEveryChallengeLoadsWithItsOwnSeedOnly() throws {
        let challenges = try Rules.challenges()
        XCTAssertEqual(challenges.count, 20)
        for (n, c) in challenges.enumerated() {
            let code = try ChallengeCode(seed: UInt16(c.seed), version: 5, location: UInt8(n))
            let game = try Game(code: ChallengeCode(code.text))
            XCTAssertEqual(game.spot, c.spot, c.name)
            XCTAssertEqual(game.difficulty, c.level, c.name)
            XCTAssertEqual(game.mods, c.mods, c.name)
            XCTAssertThrowsError(try Game(code: ChallengeCode(seed: UInt16(c.seed) &+ 1, version: 5, location: UInt8(n))))
        }
        XCTAssertThrowsError(try Game(code: ChallengeCode(seed: 0, version: 5, location: 20)))
    }

    func testTwoIdenticalBuysRetryAndResume() throws {
        var a = try Game(seed: 0)
        var b = try Game(code: ChallengeCode("40000B"))
        for i in 0..<5 {
            try a.apply(.draw)
            try b.apply(.draw)
            if i == 0 {
                try a.apply(.reroll(0))
                try b.apply(.reroll(0))
            }
            try a.apply(.collect(line: i))
            try b.apply(.collect(line: i))
            XCTAssertEqual(a, b)
        }
        try a.apply(.finish([1:[11,10]]))
        XCTAssertEqual(a.state.coins, 10)
        let first = a.state.nextSequence
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try a.apply(.buy("minnow"), sequence: first, savingTo: url)
        try a.apply(.buy("minnow"), sequence: first + 1, savingTo: url)
        b = try Game(restoring: Data(contentsOf: url))
        XCTAssertEqual(b, a)
        XCTAssertFalse(try b.apply(.buy("minnow"), sequence: first + 1))
        XCTAssertThrowsError(try b.apply(.close, sequence: first))
        XCTAssertThrowsError(try b.apply(.close, sequence: first + 3))
        XCTAssertThrowsError(try b.apply(.close, savingTo: url.appendingPathComponent("bad")))
        XCTAssertEqual(b, a)
        XCTAssertEqual(b.state.coins, 6)
        XCTAssertEqual(b.state.stock["minnow"], 1)
        try b.apply(.close)
        XCTAssertFalse(b.state.used)
        var invalid = b.state
        invalid.coins += 1
        XCTAssertThrowsError(try Game(restoring: JSONEncoder().encode(invalid)))
    }

    func testCompareOnlyWithinSupportedCode() throws {
        XCTAssertThrowsError(try Game(code: ChallengeCode(seed: 0, version: 1)))
        XCTAssertThrowsError(try Game(code: ChallengeCode(seed: 0, location: 1)))
        let game = try Game(seed: 0)
        let other = try Game(seed: 1)
        XCTAssertNil(game.state.compare(to: other.state))
        var better = game.state
        better.score = 10
        XCTAssertEqual(better.compare(to: game.state), .orderedDescending)
        var further = game.state
        further.passed = 1
        XCTAssertEqual(further.compare(to: better), .orderedDescending)
    }
}
