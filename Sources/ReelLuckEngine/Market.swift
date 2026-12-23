extension Game {
    public func bill(_ plan: Allocation) throws -> Bill {
        guard state.phase == .ready || state.phase == .board else { throw EngineError.wrongPhase }
        guard plan.keys.allSatisfy({ state.orders.indices.contains($0) }) else {
            throw EngineError.invalidPlan
        }
        var used = Set<Int>()
        var points = 0
        var rewards: [String] = []
        let fish = Dictionary(uniqueKeysWithValues: state.basket.map { ($0.id, $0) })
        for (index, order) in state.orders.enumerated() {
            guard let ids = plan[index] else {
                points -= penalty(order)
                continue
            }
            guard ids.count == order.count, ids.allSatisfy({ used.insert($0).inserted }),
                  order.satisfied(by: ids.compactMap({ fish[$0] })) else {
                throw EngineError.invalidPlan
            }
            points += order.points + orderPoints(order)
            if !order.reward.isEmpty { rewards.append(order.reward) }
        }
        if plan.count >= 2 { points += flag("expressBonus") }
        if !plan.isEmpty && plan.count == state.orders.count { points += flag("perfectBonus") }
        return Bill(orders: state.orders, plan: plan, sold: state.basket.filter { !used.contains($0.id) },
                    net: points, rewards: rewards)
    }

    public var canStopEarly: Bool {
        (state.phase == .ready || state.phase == .board) &&
        state.orders.filter { $0.satisfied(by: state.basket) }.count >= need
    }

    mutating func finish(_ plan: Allocation) throws {
        let receipt = try bill(plan)
        let catchBasket = state.basket
        guard plan.count >= need || (state.phase == .ready && state.cast >= castsAllowed)
        else { throw EngineError.invalidPlan }
        let tide = tideBonus(orders: plan.count)
        state.revivableCoins = state.coins
        state.coins += receipt.sales + flag("sale") * (state.basket.count - receipt.delivered)
            + flag("orderCoins") * plan.count + tide.coins
        state.bills.append(receipt)
        state.basket = []
        state.original = []
        state.board = []
        state.lockedCell = nil
        guard plan.count >= need, state.tide < rules.tides || state.boss else {
            state.revivable = catchBasket
            state.phase = .lost
            return
        }
        state.score += receipt.net + tide.points + flag("tidePoints")
        state.passed += 1
        if state.tide == rules.tides {
            state.phase = .won
            return
        }
        try openShop(receipt)
    }

    mutating func goEndless() throws {
        guard rules.version == 4, state.phase == .won, let receipt = state.bills.last else {
            throw EngineError.unavailable
        }
        state.endless = true
        try openShop(receipt)
    }

    private mutating func openShop(_ receipt: Bill) throws {
        for _ in 0..<receipt.delivered { try add(rules.refund) }
        for key in receipt.rewards { try add(key) }
        state.phase = .shop
        state.coins = min(state.coins, rules.maxCarryCoins + flag("carry"))
        let next = deal(tide: state.tide + 1)
        state.upcoming = next
        state.stock = rules.guaranteed
        var specials = rules.specials
        state.streams.shop.shuffle(&specials)
        for key in specials.prefix(rules.specialCount + flag("shopStock")) { state.stock[key] = rules.specialStock }
        var rods = rules.rods.map { $0.id }.filter { !state.rods.contains($0) }
        state.streams.shop.shuffle(&rods)
        for rod in rods.prefix(rules.rodCount) { state.stock[rod.rawValue] = 1 }
        try ensureReachable()
        if rules.version == 4 {
            state.charmStock = weightedCharms(rules.charmShop ?? 0, excluding: [])
            state.charmOffer = weightedCharms((rules.charmOffer ?? 0) + flag("charmOffer"), excluding: state.charmStock)
            if !state.charmOffer.isEmpty { state.phase = .charm }
        }
    }

    mutating func ensureReachable() throws {
        var pool = state.pond
        if state.tide + 1 >= rules.tides, let boss = rules.symbol(boss(forTide: state.tide + 1)) {
            pool.append(boss.make(0))
        }
        for order in state.upcoming {
            let missing = order.count - pool.filter(order.matches).count
            if missing <= 0 { return }
            var costs: [Int] = []
            for (key, n) in state.stock {
                guard let s = rules.symbol(key), s.cost != nil, let price = price(of: key), order.matches(s.make(0))
                else { continue }
                costs += Array(repeating: price, count: n)
            }
            if costs.count >= missing, costs.sorted().prefix(missing).reduce(0, +) <= state.coins {
                return
            }
        }
        let local = rules.version == 4 ? Set(rules.specials + Array(rules.guaranteed.keys)) : nil
        guard let first = state.upcoming.first,
              let target = rules.symbols.first(where: {
                  $0.effect == .fish && first.matches($0.make(0)) && local?.contains($0.id) != false
              })
        else { throw EngineError.invalidRules }
        let missing = first.count - pool.filter(first.matches).count
        for _ in 0..<missing { try add(target.id) }
    }

    mutating func buy(_ key: String, replacing: Rod?) throws {
        guard state.phase == .shop, let n = state.stock[key], n > 0,
              let cost = price(of: key), state.coins >= cost else { throw EngineError.unavailable }
        if let rod = Rod(rawValue: key) {
            guard !state.rods.contains(rod) else { throw EngineError.unavailable }
            if state.rods.count >= rules.maxRods {
                guard let old = replacing, let i = state.rods.firstIndex(of: old)
                else { throw EngineError.illegalMove }
                state.rods[i] = rod
            } else {
                guard replacing == nil else { throw EngineError.illegalMove }
                state.rods.append(rod)
            }
        } else {
            guard replacing == nil else { throw EngineError.illegalMove }
            try add(key)
        }
        state.coins -= cost
        state.stock[key] = n - 1
    }

    mutating func release(_ id: Int) throws {
        let fee = flag("releaseFree") > 0 ? 0 : rules.releaseCost
        guard state.phase == .shop, state.coins >= fee,
              let i = state.pond.firstIndex(where: { $0.id == id })
        else { throw EngineError.unavailable }
        state.pond.remove(at: i)
        state.coins -= fee
    }

    public var exchangeCandidates: [Piece] {
        guard state.phase == .shop, state.tide + 1 == rules.tides, !state.exchanged else { return [] }
        return state.pond.filter { [.add, .multiply, .tool].contains($0.effect) }
    }

    mutating func exchange(_ id: Int) throws {
        guard exchangeCandidates.contains(where: { $0.id == id }),
              let i = state.pond.firstIndex(where: { $0.id == id }),
              let symbol = rules.symbol(rules.exchange) else { throw EngineError.unavailable }
        state.pond[i] = symbol.make(id)
        state.exchanged = true
    }

    mutating func close() throws {
        guard state.phase == .shop else { throw EngineError.wrongPhase }
        state.tide += 1
        state.cast = 0
        state.extraCasts = 0
        state.used = false
        state.redraws = 0
        state.phase = .ready
        state.orders = state.upcoming
        state.upcoming = []
        state.stock = [:]
        state.charmStock = []
        if state.tide >= rules.tides {
            state.boss = false
            try add(bossKey)
            let mods = self.mods
            for (key, count) in [(rules.junk, mods.junk), (rules.drain, mods.drain), (rules.bird, mods.birds)] {
                if let key { for _ in 0..<(count ?? 0) { try add(key) } }
            }
        }
    }
}
