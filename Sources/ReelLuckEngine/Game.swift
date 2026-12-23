import Foundation

public enum Phase: String, Codable {
    case ready, board, draft, charm, shop, won, lost
}

public typealias Allocation = [Int: [Int]]

public enum Action: Codable, Equatable {
    case draw
    case reroll(Int)
    case grow(Int)
    case collect(line: Int, second: Int? = nil, extra: Int? = nil)
    case hold(Int)
    case finish(Allocation)
    case buy(String, replacing: Rod? = nil)
    case release(Int)
    case exchange(Int)
    case close
    case pick(String?)
    case extraCast, redraft, coinPurse, revive
    case recast, swap(Int, Int), sweep(Int), clone(Int), pickCharm(String?), buyCharm(String), redraw
    case endless
}

public struct Bite: Codable, Equatable {
    public let birdID: Int
    public let fish: Piece
    public let bonus: Int
}

public struct Haul: Codable, Equatable {
    public let fish: [Piece]
    public let bites: [Bite]
    public let add, multiplier, growth: Int
    public let coins: Int
    public let points: Int
    public let spawns: [Sprout]
    public var bonus: Int { coins + bites.reduce(0) { $0 + $1.bonus } }
}

public struct CastRecord: Codable, Equatable {
    public let tide, number: Int
    public let original, board: [Piece]
    public let line: Int
    public let second, extra: Int?
    public let haul: Haul
}

public struct Bill: Codable, Equatable {
    public let orders: [Order]
    public let plan: Allocation
    public let sold: [Piece]
    public let net: Int
    public let rewards: [String]
    public var sales: Int { sold.reduce(0) { $0 + $1.price } }
    public var delivered: Int { plan.values.reduce(0) { $0 + $1.count } }
}

public struct GameState: Codable, Equatable {
    public let code: ChallengeCode
    public var phase = Phase.ready
    public var tide = 1
    public var cast = 0
    public var passed = 0
    public var score = 0
    public var coins: Int
    public var rods: [Rod]
    public var used = false
    public var boss = false
    public var exchanged = false
    public var pond: [Piece] = []
    public var basket: [Piece] = []
    public var board: [Piece] = []
    public var original: [Piece] = []
    public var lockedCell: Int?
    public var orders: [Order] = []
    public var upcoming: [Order] = []
    public var stock: [String: Int] = [:]
    public var history: [CastRecord] = []
    public var bills: [Bill] = []
    public var actions: [Action] = []
    public var offer: [String] = []
    public var rolls: [Int: Int] = [:]
    public var arrows: [Int: Int] = [:]
    public var timers: [Int: Int] = [:]
    public var grown: [Int: Int] = [:]
    public var itemsUsed = 0
    public var extraCasts = 0
    public var revivedTide = 0
    var revivable: [Piece] = []
    var revivableCoins = 0
    public var charms: [String] = []
    public var charmOffer: [String] = []
    public var charmStock: [String] = []
    public var redraws = 0
    public var endless = false
    public var nextSequence: Int { actions.count + 1 }
    var streams: Streams
    var serial = 0

    init(code: ChallengeCode, rules: Rules) {
        self.code = code
        coins = rules.initialCoins
        rods = [rules.initialRod]
        streams = Streams(seed: code.seed)
    }

    public func compare(to other: GameState) -> ComparisonResult? {
        guard code == other.code else { return nil }
        if passed != other.passed { return passed > other.passed ? .orderedDescending : .orderedAscending }
        if score == other.score { return .orderedSame }
        return score > other.score ? .orderedDescending : .orderedAscending
    }
}

public struct Game: Equatable {
    public let rules: Rules
    public internal(set) var state: GameState

    public init(seed: UInt16, version: UInt8 = 2) throws {
        try self.init(code: ChallengeCode(seed: seed, version: version))
    }

    public init(code: ChallengeCode) throws {
        switch code.version {
        case 4: rules = try Rules.v4(location: code.location)
        case 5: rules = try Rules.challenge(code.location)
        default: rules = try Rules.lake(version: code.version)
        }
        guard rules.location == code.location, rules.seed.map({ $0 == Int(code.seed) }) ?? true else {
            throw EngineError.unsupportedCode
        }
        state = GameState(code: code, rules: rules)
        for key in rules.start { try add(key) }
        let first = deal(tide: 1)
        state.orders = first
    }

    public init(restoring data: Data) throws {
        let saved = try JSONDecoder().decode(GameState.self, from: data)
        try self.init(code: saved.code)
        for action in saved.actions { try apply(action) }
        guard saved == state else { throw EngineError.inconsistentSave }
    }

    public func snapshot() throws -> Data { try JSONEncoder().encode(state) }

    @discardableResult
    public mutating func apply(_ action: Action, sequence: Int? = nil, savingTo url: URL? = nil) throws -> Bool {
        let number = sequence ?? state.nextSequence
        guard number == state.nextSequence else {
            if number > 0, number < state.nextSequence, state.actions[number - 1] == action {
                return false
            }
            throw EngineError.outOfSequence
        }
        var next = self
        try next.execute(action)
        next.state.actions.append(action)
        if let url = url { try next.snapshot().write(to: url, options: .atomic) }
        self = next
        return true
    }

    private mutating func execute(_ action: Action) throws {
        switch action {
        case .draw: try draw()
        case .reroll(let cell): try reroll(cell)
        case .grow(let cell): try grow(cell)
        case .collect(let line, let second, let extra):
            try collect(line, second: second, extra: extra)
        case .hold(let cell):
            guard holdCandidates.contains(cell) else { throw EngineError.unavailable }
            state.lockedCell = cell
            state.used = true
        case .finish(let plan): try finish(plan)
        case .buy(let key, let rod): try buy(key, replacing: rod)
        case .release(let id): try release(id)
        case .exchange(let id): try exchange(id)
        case .close: try close()
        case .pick(let key): try pick(key)
        case .extraCast: try extraCast()
        case .redraft: try redraft()
        case .coinPurse: try coinPurse()
        case .revive: try revive()
        case .recast: try recast()
        case .swap(let a, let b): try swap(a, b)
        case .sweep(let cell): try sweep(cell)
        case .clone(let cell): try clone(cell)
        case .pickCharm(let key): try pickCharm(key)
        case .buyCharm(let key): try buyCharm(key)
        case .redraw: try redraw()
        case .endless: try goEndless()
        }
    }

    mutating func add(_ key: String) throws {
        guard let symbol = rules.symbol(key) else { throw EngineError.invalidRules }
        state.serial += 1
        let piece = symbol.make(state.serial)
        state.pond.append(piece)
    }

    mutating func deal(tide: Int) -> [Order] {
        var pool = rules.orders
        state.streams.orders.shuffle(&pool)
        return Array(pool.prefix(rules.orderCounts[min(tide, rules.tides) - 1]))
    }
}
