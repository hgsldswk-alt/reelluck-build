extension Game {
    public static let maxExtraCasts = 3
    public static let purseCoins = 10

    public var castsAllowed: Int {
        let final = rules.version == 4 && state.tide >= rules.tides
        let extra = final ? flag("finalCast") - (difficulty >= 6 ? 1 : 0) : 0
        return rules.casts + (mods.casts ?? 0) + extra + state.extraCasts
    }
    public var canExtraCast: Bool { state.phase == .ready && state.extraCasts < Self.maxExtraCasts }
    public var canRevive: Bool { state.phase == .lost && state.revivedTide != state.tide }

    mutating func extraCast() throws {
        guard canExtraCast else { throw EngineError.unavailable }
        state.extraCasts += 1
        state.itemsUsed += 1
    }

    mutating func redraft() throws {
        guard state.phase == .draft else { throw EngineError.wrongPhase }
        state.offer = makeOffer()
        state.itemsUsed += 1
    }

    mutating func coinPurse() throws {
        guard state.phase == .shop else { throw EngineError.wrongPhase }
        state.coins += Self.purseCoins
        state.itemsUsed += 1
    }

    mutating func revive() throws {
        guard canRevive else { throw EngineError.unavailable }
        _ = state.bills.popLast()
        state.coins = state.revivableCoins
        state.pond += state.revivable
        if state.revivable.contains(where: { $0.effect == .boss }) { state.boss = false }
        state.revivable = []
        state.basket = []
        state.board = []
        state.original = []
        state.lockedCell = nil
        state.cast = 0
        state.used = false
        state.extraCasts = 0
        state.revivedTide = state.tide
        state.phase = .ready
        state.itemsUsed += 1
    }
}
