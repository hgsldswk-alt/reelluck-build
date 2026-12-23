import Foundation

public enum EngineError: Error, Equatable {
    case invalidRules, unsupportedCode, wrongPhase, illegalMove, invalidPlan
    case unavailable, outOfSequence, inconsistentSave
}

public enum Effect: String, Codable {
    case fish, boss, add, multiply, bird, junk, grow, grass
    case chest, timer, dice, arrow, drain, tool
}

public struct ColorSet: Decodable, Equatable {
    public let color: String
    public let count, bonus: Int

    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        color = try c.decode(String.self)
        count = try c.decode(Int.self)
        bonus = try c.decode(Int.self)
    }
}

public struct Spot: Decodable, Equatable {
    public let corner: Bool
    public let bonus: Int

    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        corner = try c.decode(String.self) == "corner"
        bonus = try c.decode(Int.self)
    }
}

public struct Spawn: Decodable, Equatable {
    public let id: String
    public let percent: Int

    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        id = try c.decode(String.self)
        percent = Int((try c.decode(Double.self) * 100).rounded())
    }
}

public struct Target: Decodable, Equatable {
    public let kind, value: String

    public init(kind: String, value: String) {
        self.kind = kind
        self.value = value
    }

    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        kind = try c.decode(String.self)
        if let number = try? c.decode(Int.self) { value = String(number) } else { value = try c.decode(String.self) }
    }

    public static func matches(_ target: Target?, _ f: Piece) -> Bool {
        guard f.isFish else { return false }
        guard let t = target else { return true }
        switch t.kind {
        case "color": return f.color == t.value || f.color == "wild"
        case "size": return f.size == Int(t.value)
        case "any": return true
        default: return f.kind == t.value
        }
    }
}

public struct SymbolRule: Decodable, Equatable {
    public let id, name: String
    public let effect: Effect
    public let size, price, power, cost: Int?
    public let color: String?
    public let school, lone, ripen, dice, every, pack, growSelf: Int?
    public let unique: Bool?
    public let set: ColorSet?
    public let spot: Spot?
    public let spawn: Spawn?
    public let target, eats: Target?
    public let fry: [String]?
    public let abilities: [Ability]?

    func make(_ id: Int) -> Piece {
        Piece(id: id, kind: self.id, size: size ?? 0, color: color ?? "",
              price: price ?? 0, effect: effect, net: 0, power: power ?? 0)
    }
}

public enum Rod: String, Codable, CaseIterable {
    case reroll, hold, double, grow, recast, swap, sweep, clone
}

public struct RodRule: Decodable, Equatable {
    public let id: Rod
    public let name: String
    public let cost: Int
    public let power: Int?
}

public struct Piece: Codable, Equatable, Identifiable {
    public let id: Int
    public let kind: String
    public internal(set) var size: Int
    public let color: String
    public internal(set) var price: Int
    public let effect: Effect
    public internal(set) var net: Int
    public let power: Int
    public var isFish: Bool { size > 0 }
    static let grass = Piece(id: 0, kind: "", size: 0, color: "", price: 0,
                             effect: .grass, net: 0, power: 0)
}

public struct Order: Codable, Equatable, Identifiable {
    public enum Kind: String, Codable { case color, size, pair }
    public let id: String
    public let kind: Kind
    public let target: String
    public let count, points, penalty: Int
    public let reward: String

    public func matches(_ f: Piece) -> Bool {
        guard f.isFish else { return false }
        switch kind {
        case .size: return f.size >= (Int(target) ?? Int.max)
        case .color: return f.color == target || f.color == "wild"
        case .pair: return f.kind == target
        }
    }

    public func satisfied(by fish: [Piece]) -> Bool {
        let hits = fish.filter(matches)
        if kind != .pair { return hits.count >= count }
        return Dictionary(grouping: hits, by: { $0.net }).values.contains { $0.count >= count }
    }
}

public struct Rules: Decodable, Equatable {
    public static let latestVersion: UInt8 = 4

    public let version, location: UInt8
    public let name, boss, bossGoal, refund, exchange: String
    public let initialRod: Rod
    public let casts, initialCoins, maxSize, maxRods, releaseCost, maxCarryCoins: Int
    public let orderCounts: [Int]
    public let start: [String]
    public let symbols: [SymbolRule]
    public let rods: [RodRule]
    public let orders: [Order]
    public let guaranteed: [String: Int]
    public let specials: [String]
    public let specialCount, specialStock, rodCount: Int
    public let draftOffer: Int?
    public let draftPool: [String]?
    public let charms: [CharmRule]?
    public let bossMods: [String: BossMod]?
    public let bosses: [String]?
    public let junk, bird, drain: String?
    public let water, charmOffer, charmShop: Int?
    public let spot, level, seed: Int?
    public let runMods: BossMod?
    public var tides: Int { orderCounts.count }

    public func symbol(_ key: String) -> SymbolRule? {
        symbols.first { $0.id == key }
    }

    public static func lake(version: UInt8 = 2) throws -> Rules {
        let resource: String
        switch version {
        case 2: resource = "Rules"
        case 3: resource = "Rules_v3"
        case 4: return try v4(location: 0)
        default: throw EngineError.unsupportedCode
        }
        guard let url = Bundle.module.url(forResource: resource, withExtension: "json") else {
            throw EngineError.invalidRules
        }
        let rules = try JSONDecoder().decode(Rules.self, from: Data(contentsOf: url))
        try rules.validate(expecting: version)
        return rules
    }

    private func validate(expecting wanted: UInt8) throws {
        let ids = Set(symbols.map { $0.id })
        let ordinary = symbols.filter { $0.effect == .fish }.map { $0.make(0) }
        let refs: [String] = symbols.flatMap { symbol -> [String] in
            var keys = symbol.fry ?? []
            if let spawn = symbol.spawn { keys.append(spawn.id) }
            return keys
        }
        var keys = start + [refund, boss, exchange] + refs
        keys += orders.map { $0.reward }.filter { !$0.isEmpty }
        let products = Array(guaranteed.keys) + specials + (draftPool ?? [])
        let v3 = version == 3
        guard version == wanted, location == 0, maxCarryCoins > 0, tides == 5, start.count == 15 else {
            throw EngineError.invalidRules
        }
        guard casts == (v3 ? 4 : 5), (draftOffer ?? 0) == (v3 ? 3 : 0), (draftPool ?? []).isEmpty != v3 else {
            throw EngineError.invalidRules
        }
        guard (0...specials.count).contains(specialCount), specialStock >= 0,
              (0...rods.count).contains(rodCount), guaranteed.values.allSatisfy({ $0 >= 0 }) else {
            throw EngineError.invalidRules
        }
        guard ids.count == (v3 ? 40 : 15), ids.count == symbols.count, keys.allSatisfy({ ids.contains($0) }),
              products.allSatisfy({ symbol($0)?.cost != nil }) else {
            throw EngineError.invalidRules
        }
        guard symbol(boss)?.effect == .boss, symbol(exchange)?.effect == .grow,
              rods.count == 4, Set(rods.map { $0.id }) == Set([Rod.reroll, .hold, .double, .grow]) else {
            throw EngineError.invalidRules
        }
        guard orderCounts.allSatisfy({ (2...3).contains($0) && $0 <= orders.count }),
              Set(orders.map { $0.id }).count == orders.count,
              orders.allSatisfy({ $0.count > 0 && ordinary.contains(where: $0.matches) }) else {
            throw EngineError.invalidRules
        }
    }
}
