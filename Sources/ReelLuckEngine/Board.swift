public struct Odds: Equatable {
    public let atLeastOne: Double
    public let cells: [Double]
}

extension Game {
    public static let lines = [
        [0,1,2], [3,4,5], [6,7,8], [0,3,6], [1,4,7], [2,5,8], [0,4,8], [2,4,6]
    ]

    private var locked: Piece? {
        guard let cell = state.lockedCell else { return nil }
        let id = state.board[cell].id
        return state.pond.first { $0.id == id } ?? state.board[cell]
    }

    public func odds(of kind: String) throws -> Odds {
        guard state.phase == .ready, state.cast < castsAllowed,
              rules.symbol(kind) != nil else { throw EngineError.unavailable }
        let fixed = locked
        let slots = 9 - (mods.noCenter != nil ? 1 : 0) - (rules.water ?? 0) - (fixed == nil ? 0 : 1)
        let pool = state.pond.filter { $0.id != fixed?.id }
        let n = max(slots, pool.count)
        let hits = pool.filter { $0.kind == kind }.count
        var miss = 1.0
        for i in 0..<slots {
            miss *= Double(max(0, n - hits - i)) / Double(n - i)
        }
        var cells = Array(repeating: Double(hits) / Double(n) * Double(slots) / Double(fixed == nil ? 9 : 8), count: 9)
        if let cell = state.lockedCell {
            cells[cell] = fixed?.kind == kind ? 1 : 0
            if fixed?.kind == kind { miss = 0 }
        }
        return Odds(atLeastOne: 1 - miss, cells: cells)
    }

    mutating func draw() throws {
        guard state.phase == .ready, state.cast < castsAllowed else { throw EngineError.wrongPhase }
        state.cast += 1
        dealBoard()
    }

    private mutating func dealBoard() {
        let fixed = locked
        let blocked: [Int] = mods.noCenter != nil ? [4] : []
        let lock = fixed == nil ? nil : state.lockedCell
        var cells = (0..<9).filter { !blocked.contains($0) && $0 != lock }
        for _ in 0..<(rules.water ?? 0) { cells.remove(at: state.streams.board.index(cells.count)) }
        var pool = state.pond.filter { $0.id != fixed?.id }
        while pool.count < cells.count { pool.append(.grass) }
        state.streams.board.shuffle(&pool)
        var board = Array(repeating: Piece.grass, count: 9)
        for (cell, piece) in zip(cells, pool) { board[cell] = piece }
        if let cell = lock, let piece = fixed { board[cell] = piece }
        state.original = board
        state.board = board
        state.lockedCell = nil
        state.phase = .board
        for cell in board.indices { arm(cell) }
    }

    private mutating func arm(_ cell: Int) {
        let piece = state.board[cell]
        let rule = rules.symbol(piece.kind)
        if piece.effect == .dice || rule?.dice != nil {
            state.rolls[piece.id] = 1 + state.streams.board.index(rule?.dice ?? piece.power)
        }
        if piece.effect == .arrow {
            let others = (0..<9).filter { $0 != cell }
            state.arrows[piece.id] = others[state.streams.board.index(8)]
        }
        if piece.effect == .timer { state.timers[piece.id, default: 0] += 1 }
    }

    public func dicePrice(_ piece: Piece) -> Int {
        rules.symbol(piece.kind)?.dice == nil ? 0 : state.rolls[piece.id] ?? 0
    }

    public func canUse(_ rod: Rod) -> Bool {
        guard !state.used, state.rods.contains(rod), mods.noRods == nil else { return false }
        switch rod {
        case .hold: return !holdCandidates.isEmpty
        case .reroll: return !rerollCandidates.isEmpty
        case .grow:
            return mods.noGrow == nil && state.phase == .board
                && state.board.contains { $0.isFish && $0.size < rules.maxSize }
        case .double, .clone: return state.phase == .board && state.board.contains { $0.isFish }
        case .recast, .swap: return state.phase == .board
        case .sweep: return state.phase == .board && state.board.contains(where: sweepable)
        }
    }

    public func sweepable(_ piece: Piece) -> Bool {
        piece.id != 0 && [.junk, .drain, .bird].contains(piece.effect)
    }

    mutating func recast() throws {
        guard canUse(.recast) else { throw EngineError.unavailable }
        state.used = true
        dealBoard()
    }

    mutating func swap(_ a: Int, _ b: Int) throws {
        guard canUse(.swap), state.board.indices.contains(a), state.board.indices.contains(b), a != b,
              !(mods.noCenter != nil && (a == 4 || b == 4)) else { throw EngineError.unavailable }
        state.board.swapAt(a, b)
        state.used = true
    }

    mutating func sweep(_ cell: Int) throws {
        guard canUse(.sweep), state.board.indices.contains(cell), sweepable(state.board[cell])
        else { throw EngineError.unavailable }
        let id = state.board[cell].id
        state.pond.removeAll { $0.id == id }
        state.board[cell] = .grass
        state.used = true
    }

    mutating func clone(_ cell: Int) throws {
        guard canUse(.clone), state.board.indices.contains(cell), state.board[cell].isFish,
              state.board[cell].effect == .fish else { throw EngineError.unavailable }
        try add(state.board[cell].kind)
        state.used = true
    }

    public var holdCandidates: [Int] {
        guard state.phase == .ready, state.cast > 0, state.cast < castsAllowed,
              !state.used, state.rods.contains(.hold), mods.noRods == nil else { return [] }
        let ids = Set(state.pond.map { $0.id })
        return state.board.indices.filter { ids.contains(state.board[$0].id) }
    }

    public var rerollCandidates: [Piece] {
        guard state.phase == .board, !state.used, state.rods.contains(.reroll), mods.noRods == nil else { return [] }
        let ids = Set(state.board.map { $0.id })
        return state.pond.filter { !ids.contains($0.id) }
    }

    mutating func reroll(_ cell: Int) throws {
        let outside = rerollCandidates
        guard !outside.isEmpty, state.board.indices.contains(cell),
              state.board[cell].id != 0 else { throw EngineError.unavailable }
        let i = state.streams.board.index(outside.count)
        state.board[cell] = outside[i]
        state.used = true
        arm(cell)
    }

    mutating func grow(_ cell: Int) throws {
        guard canUse(.grow), state.board.indices.contains(cell), state.board[cell].isFish,
              state.board[cell].size < rules.maxSize,
              let power = rules.rods.first(where: { $0.id == .grow })?.power
        else { throw EngineError.unavailable }
        let size = state.board[cell].size + power
        state.board[cell].size = min(rules.maxSize, size)
        state.used = true
    }

    public func extraCandidates(line: Int, second: Int) -> [Int] {
        guard canUse(.double), Self.lines.indices.contains(line), Self.lines.indices.contains(second),
              let haul = try? preview(line: line) else { return [] }
        let taken = Set(haul.fish.map { $0.id } + haul.bites.map { $0.fish.id })
        return Self.lines[second].filter {
            !Self.lines[line].contains($0) && state.board[$0].isFish && !taken.contains(state.board[$0].id)
        }
    }

    public func preview(line: Int, second: Int? = nil, extra: Int? = nil) throws -> Haul {
        guard state.phase == .board, linesAllowed.contains(line) else { throw EngineError.illegalMove }
        let mods = self.mods
        let noTools = mods.noTools != nil
        let cells = Self.lines[line]
        let parts = cells.map { state.board[$0] }
        var order: [Int] = []
        var fish: [Int: Piece] = [:]
        var cellOf: [Int: Int] = [:]
        var price: [Int: Int] = [:]
        for (cell, f) in zip(cells, parts) where f.isFish {
            order.append(f.id)
            fish[f.id] = f
            cellOf[f.id] = cell
            price[f.id] = f.price + dicePrice(f)
        }
        for (cell, f) in zip(cells, parts) where f.isFish {
            guard let s = rules.symbol(f.kind) else { continue }
            var bonus = 0
            if let n = s.school { bonus += n * (parts.filter { $0.kind == f.kind }.count - 1) }
            if let set = s.set {
                let color = Target(kind: "color", value: set.color)
                if parts.filter({ Target.matches(color, $0) }).count >= set.count { bonus += set.bonus }
            }
            if let n = s.lone, parts.filter({ $0.isFish }).count == 1 { bonus += n }
            if let spot = s.spot, spot.corner ? [0, 2, 6, 8].contains(cell) : cell == 4 { bonus += spot.bonus }
            price[f.id, default: 0] += bonus
        }
        for (cell, f) in zip(cells, parts) where f.effect == .arrow && !noTools {
            let target = state.arrows[f.id] ?? cell
            let t = state.board[target]
            if t.isFish && fish[t.id] == nil {
                order.append(t.id)
                fish[t.id] = t
                cellOf[t.id] = target
                price[t.id] = t.price + dicePrice(t)
            }
            if let current = price[t.id] { price[t.id] = current * f.power }
        }

        let lineFish = parts.filter(\.isFish)
        let active = sources(cells: cells, parts: parts).filter { source in
            source.ability.on != "tide" && (source.ability.cond ?? []).allSatisfy {
                holds($0, source, line: line, parts: parts, fish: lineFish)
            }
        }
        func targets(_ source: Source) -> [Int] {
            guard let to = source.ability.to else {
                if let piece = source.piece, piece.isFish { return fish[piece.id] == nil ? [] : [piece.id] }
                return order
            }
            switch to.kind {
            case "pos":
                let spots = to.value == "corner" ? [0, 2, 6, 8] : to.value == "center" ? [4] : [1, 3, 5, 7]
                return order.filter { spots.contains(cellOf[$0] ?? -1) }
            case "other": return order.filter { $0 != source.piece?.id }
            default: return order.filter { Target.matches(to, fish[$0]!) }
            }
        }

        let tools = parts.filter { !$0.isFish }
        for m in tools {
            let target = rules.symbol(m.kind)?.target
            if m.effect == .add && !noTools {
                for id in order where Target.matches(target, fish[id]!) { price[id, default: 0] += m.power }
            } else if m.effect == .drain && flag("noDrain") == 0 {
                for id in order { price[id] = max(0, (price[id] ?? 0) - m.power) }
            }
        }
        for source in active {
            guard let value = source.ability.price else { continue }
            for id in targets(source) {
                let n = count(source, target: fish[id], parts: parts, fish: lineFish)
                price[id] = max(0, (price[id] ?? 0) + value * n)
            }
        }
        for m in tools where m.effect == .multiply && !noTools {
            let target = rules.symbol(m.kind)?.target
            for id in order where Target.matches(target, fish[id]!) { price[id] = (price[id] ?? 0) * m.power }
        }
        for source in active {
            guard let times = source.ability.times,
                  count(source, target: nil, parts: parts, fish: lineFish) > 0 else { continue }
            for id in targets(source) { price[id] = (price[id] ?? 0) * times }
        }

        var size = fish.mapValues { $0.size }
        let noGrow = mods.noGrow != nil
        var coins = 0, points = 0
        var spawns: [Sprout] = []
        for m in tools where !noTools {
            let s = rules.symbol(m.kind)
            switch m.effect {
            case .grow where !noGrow:
                for id in order { size[id] = min(rules.maxSize, (size[id] ?? 0) + m.power) }
            case .chest:
                coins += m.power + flag("chestCoins")
            case .timer:
                let ticks = state.timers[m.id] ?? 0
                if ticks > 0, let every = s?.every, ticks % every == 0 { coins += m.power }
            case .dice:
                coins += state.rolls[m.id] ?? 0
            default:
                break
            }
        }
        for source in active {
            let a = source.ability
            if let grow = a.grow, !noGrow {
                for id in targets(source) {
                    let n = count(source, target: fish[id], parts: parts, fish: lineFish)
                    size[id] = min(rules.maxSize, (size[id] ?? 0) + grow * n)
                }
            }
            let n = count(source, target: nil, parts: parts, fish: lineFish)
            coins += (a.coins ?? 0) * n
            points += (a.points ?? 0) * n
            if let spawn = a.spawn { spawns.append(Sprout(id: spawn.id, percent: spawn.percent)) }
        }

        for id in order {
            let f = fish[id]!
            var p = price[id] ?? f.price
            if let halve = mods.halve, halve == "big" ? f.size == 3 : halve == "small" ? f.size == 1 : f.color == halve {
                p /= 2
            }
            if let cap = mods.capPrice { p = min(p, cap) }
            if mods.noCorners != nil && [0, 2, 6, 8].contains(cellOf[id] ?? -1) { p = 0 }
            price[id] = p
        }
        var caught: [Piece] = order.compactMap { id in
            guard var f = fish[id] else { return nil }
            f.price = price[id] ?? f.price
            f.size = size[id] ?? f.size
            f.net = state.cast
            return f
        }
        var bites: [Bite] = []
        let hungry = flag("birdShy") == 0 || lineFish.count >= 3
        for b in flag("noBirds") > 0 ? [] : parts {
            let s = rules.symbol(b.kind)
            let predator = b.isFish && s?.eats != nil
            let bird = b.effect == .bird
            guard predator || bird, !(bird && !hungry) else { continue }
            if b.isFish && !caught.contains(where: { $0.id == b.id }) { continue }
            let target = s?.target ?? s?.eats
            for _ in 0..<(bird && flag("birdTwice") > 0 ? 2 : 1) {
                guard let i = caught.firstIndex(where: { $0.id != b.id && Target.matches(target, $0) })
                else { break }
                let prey = caught.remove(at: i)
                var bonus = 0
                if bird {
                    bonus = b.power + (state.grown[b.id] ?? 0) + flag("birdCoins")
                    points += flag("birdPoints")
                } else {
                    if let j = caught.firstIndex(where: { $0.id == b.id }) {
                        caught[j].price += (2 + flag("predator")) * prey.price
                    }
                    coins += flag("predatorCoins")
                }
                bites.append(Bite(birdID: b.id, fish: prey, bonus: bonus))
            }
        }
        if mods.loner != nil && caught.count == 1 { caught = [] }
        if mods.twoMost != nil && caught.count > 2 {
            let keep = caught.indices.sorted { (-caught[$0].price, $0) < (-caught[$1].price, $1) }.prefix(2)
            caught = caught.indices.filter { keep.contains($0) }.map { caught[$0] }
        }
        if second != nil || extra != nil {
            guard let second = second, let extra = extra, linesAllowed.contains(second),
                  extraCandidates(line: line, second: second).contains(extra)
            else { throw EngineError.unavailable }
            var f = state.board[extra]
            f.price += dicePrice(f)
            f.net = state.cast
            caught.append(f)
        }
        if mods.noCoins != nil {
            coins = 0
            bites = bites.map { Bite(birdID: $0.birdID, fish: $0.fish, bonus: 0) }
        }
        return Haul(fish: caught, bites: bites,
                    add: tools.filter { $0.effect == .add }.reduce(0) { $0 + $1.power },
                    multiplier: tools.filter { $0.effect == .multiply }.reduce(1) { $0 * $1.power },
                    growth: tools.filter { $0.effect == .grow }.reduce(0) { $0 + $1.power },
                    coins: coins, points: points, spawns: spawns)
    }

    mutating func collect(_ line: Int, second: Int?, extra: Int?) throws {
        let haul = try preview(line: line, second: second, extra: extra)
        let board = state.board
        let removed = Set(haul.fish.map { $0.id } + haul.bites.map { $0.fish.id })
        state.pond.removeAll { removed.contains($0.id) }
        state.basket += haul.fish
        if haul.fish.contains(where: { $0.effect == .boss }) { state.boss = true }
        state.coins += haul.bonus
        state.score += haul.points
        if second != nil { state.used = true }
        let record = CastRecord(tide: state.tide, number: state.cast, original: state.original,
                                board: state.board, line: line, second: second, extra: extra, haul: haul)
        state.history.append(record)
        state.phase = .ready
        try settle(line: line, board: board, haul: haul)
    }

    private mutating func settle(line: Int, board: [Piece], haul: Haul) throws {
        for bite in haul.bites {
            if let bird = board.first(where: { $0.id == bite.birdID }), let step = rules.symbol(bird.kind)?.growSelf {
                state.grown[bird.id, default: 0] += step
            }
        }
        let cells = Self.lines[line]
        let mods = self.mods
        if mods.noTools == nil {
            let chests = cells.map { board[$0] }.filter { $0.effect == .chest }
            state.pond.removeAll { p in chests.contains { $0.id == p.id } }
            for chest in chests {
                for key in rules.symbol(chest.kind)?.fry ?? [] { try add(key) }
            }
        }
        for f in haul.fish {
            if let spawn = rules.symbol(f.kind)?.spawn, state.streams.board.index(100) < spawn.percent {
                try add(spawn.id)
            }
        }
        for sprout in haul.spawns where state.streams.board.index(100) < sprout.percent { try add(sprout.id) }
        if flag("birdFry") > 0 {
            for bite in haul.bites where board.first(where: { $0.id == bite.birdID })?.effect == .bird {
                try add(rules.refund)
            }
        }
        let onBoard = Set(board.map { $0.id }.filter { $0 > 0 })
        let inLine = Set(cells.map { board[$0].id })
        for i in state.pond.indices {
            let p = state.pond[i]
            if rules.symbol(p.kind)?.ripen != nil && onBoard.contains(p.id) && !inLine.contains(p.id) {
                state.pond[i].size = min(rules.maxSize, p.size + 1)
                state.pond[i].price += 1
            }
        }
        state.coins = max(0, state.coins - (mods.tax ?? 0))
        if mods.rot != nil {
            for i in state.pond.indices {
                let p = state.pond[i]
                if p.isFish && onBoard.contains(p.id) && !inLine.contains(p.id) { state.pond[i].price = max(0, p.price - 1) }
            }
        }
        if rules.draftOffer != nil && mods.noDraft == nil
            && (state.endless || state.tide < rules.tides || state.cast < castsAllowed) {
            state.offer = makeOffer()
            state.phase = .draft
        }
    }

    mutating func makeOffer() -> [String] {
        let pool = rules.draftPool ?? []
        let owned = Set((state.pond + state.basket).map { $0.kind })
        let allowed = Set(pool.filter { rules.symbol($0)?.unique != true || !owned.contains($0) })
        var offer: [String] = []
        let size = max(1, (rules.draftOffer ?? 0) + flag("offer"))
        while offer.count < min(size, allowed.count) {
            let key = pool[state.streams.shop.index(pool.count)]
            if allowed.contains(key) && !offer.contains(key) { offer.append(key) }
        }
        return offer
    }

    mutating func pick(_ key: String?) throws {
        guard state.phase == .draft, key.map({ state.offer.contains($0) }) ?? true else {
            throw EngineError.unavailable
        }
        if let key = key {
            var n = rules.symbol(key)?.pack ?? 1
            if n > 1 { n += flag("pack") }
            if flag("copy") > 0 && state.streams.shop.index(100) < flag("copy") { n += 1 }
            for _ in 0..<n { try add(key) }
        } else {
            state.coins += flag("skip")
        }
        state.offer = []
        state.phase = .ready
    }
}
