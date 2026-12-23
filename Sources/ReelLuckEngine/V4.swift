import Foundation

public struct Ability: Decodable, Equatable {
    public let cond: [String]?
    public let per: String?
    public let to: Target?
    public let price, times, coins, points, grow: Int?
    public let spawn: Spawn?
    public let on: String?
}

public struct CharmRule: Decodable, Equatable, Identifiable {
    public let id, name: String
    public let rarity, cost: Int
    public let abilities: [Ability]?
    public let flags: [String: Int]?
}

public struct BossMod: Decodable, Equatable {
    public var casts, junk, drain, birds, need, noDraft, noRods, noTools, noCorners, noCenter, noCoins,
               penalty, capPrice, noGrow, loner, twoMost, rot, tax, noCharms: Int?
    public var lines, halve: String?
    public init() {}
}

extension BossMod {
    func overridden(by o: BossMod) -> BossMod {
        var m = self
        m.casts = o.casts ?? casts; m.junk = o.junk ?? junk; m.drain = o.drain ?? drain; m.birds = o.birds ?? birds
        m.need = o.need ?? need; m.noDraft = o.noDraft ?? noDraft; m.noRods = o.noRods ?? noRods
        m.noTools = o.noTools ?? noTools; m.noCorners = o.noCorners ?? noCorners; m.noCenter = o.noCenter ?? noCenter
        m.noCoins = o.noCoins ?? noCoins; m.penalty = o.penalty ?? penalty; m.capPrice = o.capPrice ?? capPrice
        m.noGrow = o.noGrow ?? noGrow; m.loner = o.loner ?? loner; m.twoMost = o.twoMost ?? twoMost
        m.rot = o.rot ?? rot; m.tax = o.tax ?? tax; m.noCharms = o.noCharms ?? noCharms
        m.lines = o.lines ?? lines; m.halve = o.halve ?? halve
        return m
    }
}

public struct Challenge: Decodable, Equatable {
    public let name: String
    public let spot, level, seed: Int
    public let mods: BossMod
}

public struct Sprout: Codable, Equatable {
    public let id: String
    public let percent: Int
}

struct Source {
    let cell: Int?
    let piece: Piece?
    let ability: Ability
}

extension Rules {
    public func charm(_ key: String) -> CharmRule? { charms?.first { $0.id == key } }
    public func cost(_ key: String) -> Int? {
        charm(key)?.cost ?? symbol(key)?.cost ?? rods.first { $0.id.rawValue == key }?.cost
    }

    private final class Store: @unchecked Sendable {
        let lock = NSLock()
        var base: [String: Any]?
        var cache: [Int: Rules] = [:]
    }
    private static let store = Store()

    private static func json() throws -> [String: Any] {
        store.lock.lock()
        defer { store.lock.unlock() }
        if let base = store.base { return base }
        guard let url = Bundle.module.url(forResource: "Rules_v4", withExtension: "json"),
              let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        else { throw EngineError.invalidRules }
        store.base = json
        return json
    }

    private static func cached(_ key: Int, _ build: () throws -> [String: Any]) throws -> Rules {
        store.lock.lock()
        let hit = store.cache[key]
        store.lock.unlock()
        if let hit { return hit }
        let rules = try JSONDecoder().decode(Rules.self, from: JSONSerialization.data(withJSONObject: build()))
        try rules.validateV4()
        store.lock.lock()
        store.cache[key] = rules
        store.lock.unlock()
        return rules
    }

    private static func merged(spot: Int, level: Int, location: Int) throws -> [String: Any] {
        var merged = try json()
        guard let spots = merged["locations"] as? [[String: Any]], spot < spots.count, level < 8 else {
            throw EngineError.unsupportedCode
        }
        merged["locations"] = nil
        merged["challenges"] = nil
        for (key, value) in spots[spot] where key != "name" && key != "id" { merged[key] = value }
        merged["location"] = location
        merged["name"] = spots[spot]["name"]
        merged["boss"] = (spots[spot]["bosses"] as? [String])?.first
        merged["bossGoal"] = ""
        merged["spot"] = spot
        merged["level"] = level
        if level >= 3, let junk = merged["junk"] as? String, let start = merged["start"] as? [String] {
            merged["start"] = start + [junk, junk]
        }
        if level >= 4 {
            merged["initialCoins"] = 0
            merged["maxCarryCoins"] = ((merged["maxCarryCoins"] as? Int) ?? 10) - 3
        }
        if level >= 5 { merged["specialCount"] = ((merged["specialCount"] as? Int) ?? 3) - 1 }
        if level >= 7 { merged["draftOffer"] = ((merged["draftOffer"] as? Int) ?? 3) - 1 }
        return merged
    }

    public static func v4(location: UInt8) throws -> Rules {
        try cached(Int(location)) {
            try merged(spot: Int(location % 4), level: Int(location / 4), location: Int(location))
        }
    }

    public static func challenges() throws -> [Challenge] {
        let list = try json()["challenges"] ?? []
        return try JSONDecoder().decode([Challenge].self, from: JSONSerialization.data(withJSONObject: list))
    }

    public static func challenge(_ n: UInt8) throws -> Rules {
        try cached(100 + Int(n)) {
            let list = try challenges()
            guard Int(n) < list.count else { throw EngineError.unsupportedCode }
            let c = list[Int(n)]
            var m = try merged(spot: c.spot, level: c.level, location: Int(n))
            m["runMods"] = (try json()["challenges"] as? [[String: Any]])?[Int(n)]["mods"]
            m["seed"] = c.seed
            if c.mods.noRods != nil { m["rodCount"] = 0 }
            if c.mods.noCharms != nil { m["charmShop"] = 0; m["charmOffer"] = 0 }
            return m
        }
    }

    private func validateV4() throws {
        let ids = Set(symbols.map(\.id))
        var keys = start + specials + (draftPool ?? []) + [refund, exchange] + Array(guaranteed.keys)
        keys += (bosses ?? []) + [junk, bird, drain].compactMap { $0 }
        keys += orders.map(\.reward).filter { !$0.isEmpty }
        keys += symbols.flatMap { ($0.fry ?? []) + ($0.spawn.map { [$0.id] } ?? []) }
        let ordinary = symbols.filter { $0.effect == .fish }.map { $0.make(0) }
        guard version == 4, ids.count == symbols.count, keys.allSatisfy(ids.contains),
              (charms ?? []).count >= 200, Set(rods.map(\.id)) == Set(Rod.allCases), !(bosses ?? []).isEmpty,
              (bosses ?? []).allSatisfy({ symbol($0)?.effect == .boss && bossMods?[$0] != nil }),
              orders.allSatisfy({ o in ordinary.contains(where: o.matches) }),
              specials.allSatisfy({ symbol($0)?.cost != nil }) else {
            throw EngineError.invalidRules
        }
    }
}

extension Game {
    public var difficulty: Int { rules.level ?? 0 }
    public var spot: Int { rules.spot ?? 0 }
    public var endlessTide: Int { max(0, state.tide - rules.tides) }

    public func boss(forTide tide: Int) -> String {
        guard let bosses = rules.bosses, !bosses.isEmpty else { return rules.boss }
        return bosses[(Int(state.code.seed) + max(0, tide - rules.tides)) % bosses.count]
    }
    public var bossKey: String { boss(forTide: state.tide) }

    public var mods: BossMod {
        guard rules.version == 4 else { return BossMod() }
        let run = rules.runMods ?? BossMod()
        guard state.tide >= rules.tides, let boss = rules.bossMods?[bossKey] else { return run }
        return run.overridden(by: boss)
    }

    public func flag(_ name: String) -> Int {
        guard rules.version == 4, mods.noCharms == nil else { return 0 }
        return state.charms.reduce(0) { $0 + (rules.charm($1)?.flags?[name] ?? 0) }
    }

    public var need: Int { mods.need ?? 1 }

    public var linesAllowed: [Int] {
        switch mods.lines {
        case "straight": return [0, 1, 2, 3, 4, 5]
        case "slant": return [1, 4, 6, 7]
        case "rows": return [0, 1, 2]
        default: return Array(Self.lines.indices)
        }
    }

    public func price(of key: String) -> Int? {
        guard let base = rules.cost(key) else { return nil }
        guard rules.version == 4 else { return base }
        return max(1, base + (difficulty >= 1 ? 1 : 0) - flag("discount"))
    }


    func sources(cells: [Int], parts: [Piece]) -> [Source] {
        let mods = self.mods
        var out: [Source] = []
        for (cell, f) in zip(cells, parts) where f.id != 0 && !(mods.noTools != nil && !f.isFish) {
            for a in rules.symbol(f.kind)?.abilities ?? [] { out.append(Source(cell: cell, piece: f, ability: a)) }
        }
        if mods.noCharms == nil {
            for key in state.charms {
                for a in rules.charm(key)?.abilities ?? [] { out.append(Source(cell: nil, piece: nil, ability: a)) }
            }
        }
        return out
    }

    func holds(_ condition: String, _ source: Source, line: Int, parts: [Piece], fish: [Piece]) -> Bool {
        let split = condition.split(separator: ":", maxSplits: 1).map(String.init)
        let name = split.first ?? "", arg = split.count > 1 ? split[1] : ""
        let number = Int(arg) ?? 0
        switch name {
        case "row": return line < 3
        case "col": return line >= 3 && line < 6
        case "diag": return line >= 6
        case "top": return line == 0
        case "middle": return line == 1
        case "bottom": return line == 2
        case "first": return state.cast == 1
        case "last": return state.cast == castsAllowed
        case "odd": return state.cast % 2 == 1
        case "even": return state.cast % 2 == 0
        case "full": return fish.count == 3
        case "lone": return fish.count == 1
        case "trio":
            let colors = fish.map(\.color).filter { $0 != "wild" }
            return fish.count == 3 && Set(colors).count == colors.count
        case "mono": return fish.count == 3 && Set(fish.map(\.color).filter { $0 != "wild" }).count <= 1
        case "pair":
            let kinds = parts.filter { $0.id != 0 }.map(\.kind)
            return kinds.count != Set(kinds).count
        case "samesize": return fish.count == 3 && Set(fish.map(\.size)).count == 1
        case "water": return parts.contains { $0.id == 0 }
        case "tool": return parts.contains { $0.id != 0 && !$0.isFish && $0.id != source.piece?.id }
        case "junk": return parts.contains { $0.effect == .junk || $0.effect == .drain }
        case "red", "blue", "gold":
            return fish.filter { Target.matches(Target(kind: "color", value: name), $0) }.count >= 2
        case "has": return parts.contains { $0.kind == arg }
        case "center": return source.cell == 4
        case "corner": return source.cell.map { [0, 2, 6, 8].contains($0) } ?? false
        case "edge": return source.cell.map { [1, 3, 5, 7].contains($0) } ?? false
        case "pondMax": return state.pond.count <= number
        case "pondMin": return state.pond.count >= number
        case "coinsMax": return state.coins <= number
        case "coinsMin": return state.coins >= number
        case "basketMin": return state.basket.count >= number
        default: return false
        }
    }

    func count(_ source: Source, target: Piece?, parts: [Piece], fish: [Piece]) -> Int {
        guard let per = source.ability.per else { return 1 }
        let me = source.piece
        let others = fish.filter { $0.id != me?.id }
        switch per {
        case "water": return parts.filter { $0.id == 0 }.count
        case "tool": return parts.filter { $0.id != 0 && !$0.isFish && $0.id != me?.id }.count
        case "drain": return parts.filter { $0.effect == .junk || $0.effect == .drain }.count
        case "same":
            guard let kind = target?.kind ?? me?.kind else { return 0 }
            return max(0, parts.filter { $0.kind == kind }.count - 1)
        case "fish": return others.count
        case "red", "blue", "gold":
            return others.filter { Target.matches(Target(kind: "color", value: per), $0) }.count
        case "big": return others.filter { $0.size == 3 }.count
        default: break
        }
        let halves = per.split(separator: ":").map(String.init)
        guard halves.count == 2 else { return 0 }
        let rest = halves[1].split(separator: "/").map(String.init)
        guard rest.count == 2, let step = Int(rest[1]), step > 0 else { return 0 }
        let pool = halves[0] == "basket" ? state.basket : state.pond
        let what = rest[0]
        let n: Int
        switch what {
        case "species": n = Set(pool.map(\.kind)).count
        case "all": n = pool.count
        case "fish": n = pool.filter(\.isFish).count
        case "junk": n = pool.filter { $0.effect == .junk || $0.effect == .drain }.count
        case "size1", "size2", "size3": n = pool.filter { $0.size == Int(String(what.dropFirst(4))) }.count
        default: n = pool.filter { Target.matches(Target(kind: "color", value: what), $0) }.count
        }
        return n / step
    }


    mutating func weightedCharms(_ count: Int, excluding: [String]) -> [String] {
        let weight = [1: 6, 2: 3, 3: 1]
        var pool: [(String, Int)] = (rules.charms ?? [])
            .filter { !state.charms.contains($0.id) && !excluding.contains($0.id) }
            .map { ($0.id, weight[$0.rarity] ?? 1) }
        var out: [String] = []
        while !pool.isEmpty && out.count < count {
            var r = state.streams.shop.index(pool.reduce(0) { $0 + $1.1 })
            for (n, entry) in pool.enumerated() {
                if r < entry.1 {
                    out.append(entry.0)
                    pool.remove(at: n)
                    break
                }
                r -= entry.1
            }
        }
        return out
    }

    mutating func pickCharm(_ key: String?) throws {
        guard state.phase == .charm, key.map({ state.charmOffer.contains($0) }) ?? true else {
            throw EngineError.unavailable
        }
        if let key { state.charms.append(key) }
        state.charmOffer = []
        state.phase = .shop
    }

    mutating func buyCharm(_ key: String) throws {
        guard state.phase == .shop, state.charmStock.contains(key), let cost = price(of: key),
              state.coins >= cost else { throw EngineError.unavailable }
        state.coins -= cost
        state.charms.append(key)
        state.charmStock.removeAll { $0 == key }
    }

    mutating func redraw() throws {
        guard state.phase == .draft, state.redraws < flag("redraw") else { throw EngineError.unavailable }
        state.redraws += 1
        state.offer = makeOffer()
    }

    func tideBonus(orders: Int) -> (coins: Int, points: Int) {
        guard mods.noCharms == nil else { return (0, 0) }
        var coins = 0, points = 0
        for key in state.charms {
            for a in rules.charm(key)?.abilities ?? [] where a.on == "tide" {
                let n = a.per == "order" ? orders : 1
                coins += (a.coins ?? 0) * n
                points += (a.points ?? 0) * n
            }
        }
        return (coins, points)
    }

    func orderPoints(_ order: Order) -> Int {
        switch order.kind {
        case .color: return flag(["red": "orderRed", "blue": "orderBlue", "gold": "orderGold"][order.target] ?? "")
        case .size: return flag("orderSize")
        case .pair: return flag("orderPair")
        }
    }

    func penalty(_ order: Order) -> Int {
        guard rules.version == 4 else { return order.penalty }
        let base = order.penalty + (difficulty >= 2 ? 2 : 0) + endlessTide
        return max(0, base * (mods.penalty ?? 1) - flag("penalty"))
    }
}
