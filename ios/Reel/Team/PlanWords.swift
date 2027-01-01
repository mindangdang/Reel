import SwiftUI

/// 약속의 답들을 큰 글자로 채운 포스터. 만나는 때와 같은 글자이고 같은 움직임으로 들어와서, 화면 전체가 한 장으로 읽힌다.
/// 낱말 사이에 작은 이름표를 끼우지 않는다 (2026-12-31 사용자: "중간에 껴있는거 뭔가 어색스러워 너무 폰트도 다르고 스타일도 다르니까").
/// 짧은 낱말끼리 한 줄에 서고, 줄마다 화면 너비를 채운다. 낱말을 누르면 바로 그 질문으로 간다.
/// (2026-12-31 사용자: "이런 정보들도 다 상단의 화요일 6시 저것처럼 표시하면 더 재밌을듯")
struct PlanWords: View {
    struct Item: Identifiable {
        let id: String
        /// 글씨를 아주 크게 쓰는 사람에게만 보이는 이름표. 같은 물음의 둘째 답부터는 비어 있다.
        var label = ""
        let word: String
        /// 읽어 주기에서 들리는 말
        let says: String
        var hint = ""
        /// 만나는 날짜와 끝나는 때. 맨 앞에서 저희끼리 한 줄에 선다.
        var isWhen = false
        /// 없으면 누를 수 없는 글자다.
        var action: (() -> Void)?
    }

    /// 때를 적은 낱말끼리 첫 줄에 두고 나머지를 나눈다.
    @MainActor static func lines(of items: [Item]) -> [[Item]] { rows(of: items).map { Array(items[$0]) } }
    @MainActor private static func rows(of items: [Item]) -> [Range<Int>] {
        let head = items.prefix { $0.isWhen }.count
        return (head > 0 ? [0..<head] : []) + rows(items.dropFirst(head).map { size($0.word) }).map { $0.lowerBound + head..<$0.upperBound + head }
    }

    let items: [Item]
    /// 위의 만나는 때와 함께 숨 쉬는 박자(0과 1을 오간다). 멈춰 있으면 nil이다.
    var wave: Int?
    /// 첫 글자가 들어오기 시작하는 때(Rise.at). 위에 먼저 올라오는 큰 글자가 있으면 그 뒤로 늦춘다.
    var from = 0.2
    /// 글자 하나가 들어오고 다음 글자가 들어오기까지(Rise.at). 줄이 바뀌어도 끊기지 않고 마지막 글자까지 한 줄기로 올라온다
    /// (2027-01-01 사용자: "처음에 금요일 8시 저거 올라오는 거 처럼 나머지도 이어서 쭉 올라오면 좋겠음").
    static let step = 0.42
    /// 들어오는 움직임 없이 처음부터 제자리에 있다.
    var isStill = false
    /// 큰 글자들이 아직 올리는 화면(PlanLaunchView)에 있다. 자리만 잡고 보이지 않는다.
    var isCarried = false
    /// 낱말마다 큰 글자가 놓인 자리(화면 전체 좌표)
    var onSpot: (String, CGRect) -> Void = { _, _ in }
    /// 모든 글자가 들어오기 시작한 때
    static func end(of items: [Item], from: Double) -> Double { from + step * Double(items.reduce(0) { $0 + $1.word.count }) }
    @Environment(\.vibe) private var vibe
    @Environment(\.dynamicTypeSize) private var typeSize

    /// 큰 글자로 쓸 수 있는 가장 긴 글자 수. 네모난 글자(한글)는 넓어서 더 짧다.
    private static func isBig(_ word: String) -> Bool { word.count <= (BlockWord.isSquare(word) ? 9 : 13) }
    /// 낱말이 차지할 너비. 한글 한 글자가 1이고 영문자는 제 너비대로라서, 섞여 서도 한쪽만 홀쭉해지지 않는다.
    @MainActor private static func size(_ word: String) -> CGFloat { isBig(word) ? max(2, word.reduce(0) { $0 + Glyph.width(String($1)) } / Glyph.square) : 7 }

    /// 줄 나누기. 차례는 지키고, 줄마다 글자 수가 여섯 안팎으로 고르게 한다.
    static func rows(_ sizes: [CGFloat], target: CGFloat = 5.6) -> [Range<Int>] {
        guard sizes.count > 1 else { return sizes.isEmpty ? [] : [0..<1] }
        var best: (cost: CGFloat, rows: [Range<Int>]) = (.infinity, [])
        for cuts in 0..<(1 << (sizes.count - 1)) {
            var rows: [Range<Int>] = [], from = 0
            for index in 1...sizes.count where index == sizes.count || cuts & (1 << (index - 1)) != 0 {
                rows.append(from..<index)
                from = index
            }
            let cost: CGFloat = rows.reduce(0) { sum, row in
                let total: CGFloat = sizes[row].reduce(0, +), off = total - target
                // 넘치는 줄은 글자가 가늘어져서 모자라는 줄보다 나쁘다. 세 낱말이 한 줄에 서면 어수선하다.
                return sum + off * off * (off > 0 ? 1.8 : 1) + (row.count > 2 ? 6 : 0)
            }
            if cost < best.cost { best = (cost, rows) }
        }
        return best.rows
    }

    /// 자리가 정해지지 않은 화면에서 이 낱말들이 차지할 높이
    @MainActor static func height(of items: [Item]) -> CGFloat {
        let count = CGFloat(rows(of: items).count)
        return max(0, count * 86 - 11)
    }

    /// 낱말이 적을 때 글자가 세로로 길쭉해지지 않게, 줄 수에 맞춰 높이의 끝을 정한다.
    struct Fit: ViewModifier {
        let items: [Item]
        @Environment(\.dynamicTypeSize) private var typeSize

        func body(content: Content) -> some View {
            let height = PlanWords.height(of: items)
            content.frame(minHeight: typeSize.isAccessibilitySize ? nil : height * 0.86, maxHeight: typeSize.isAccessibilitySize ? nil : height * 1.85)
        }
    }

    var body: some View {
        if typeSize.isAccessibilitySize { plain.opacity(isCarried ? 0 : 1) } else { poster }
    }

    private var poster: some View {
        GeometryReader { proxy in
            // 줄마다 넓어지는 낱말이 번갈아 바뀐다 (2027-01-01 사용자: "이거도 월요일 6시 저거처럼 약간 모션 넣어줘").
            // 줄 나누기는 늘 원래 크기로 한다. 숨 쉬는 동안 낱말이 다른 줄로 넘어가지 않는다.
            let sizes = items.map { Self.size($0.word) }, rows = Self.rows(of: items)
            // 날짜와 끝나는 때는 글자가 많다. 줄을 낮춰서 획의 굵기를 나머지와 맞춘다.
            let frames = Letters.frames(count: rows.count, weights: rows.map { items[$0.lowerBound].isWhen ? 0.6 : 1 }, axis: .vertical, size: proxy.size, gap: 11)
            ZStack(alignment: .topLeading) {
                ForEach(rows.indices, id: \.self) { index in
                    let row = rows[index], places = Letters.frames(count: row.count, weights: row.map { sizes[$0] * swell(index + $0 - row.lowerBound) }, axis: .horizontal, size: frames[index].size, gap: 26)
                    ForEach(Array(row.enumerated()), id: \.element) { place, item in
                        cell(items[item], isAlone: row.count == 1, line: index, from: Self.end(of: Array(items[..<item]), from: from))
                            .frame(width: places[place].width, height: frames[index].height)
                            .offset(x: places[place].minX, y: frames[index].minY)
                            // 위에서 아래로 물결치듯 조금씩 늦게 따라온다.
                            .animation(.timingCurve(0.45, 0, 0.35, 1, duration: 2.8).delay(0.24 * Double(index + 1)), value: wave)
                    }
                }
            }
        }
    }

    private func swell(_ turn: Int) -> CGFloat { wave.map { ($0 + turn) % 2 == 0 ? 1.22 : 1 } ?? 1 }

    /// 홀로 한 줄에 선 낱말은 앞쪽과 뒤쪽 글자가 번갈아 넓어진다.
    private func weights(_ word: String, line: Int) -> [CGFloat] { word.indices.enumerated().map { swell(line + ($0.offset * 2 < word.count ? 0 : 1)) } }

    private func cell(_ item: Item, isAlone: Bool, line: Int, from: Double) -> some View {
        Button { item.action?() } label: {
            Group {
                if Self.isBig(item.word) {
                    Letters(word: item.word, axis: .horizontal, weights: isAlone ? weights(item.word, line: line) : [], gap: 5, isStill: isStill, from: from, step: Self.step)
                        // 두 글자가 홀로 한 줄에 서면 옆으로 퍼져 보인다.
                        .frame(maxWidth: isAlone ? CGFloat(item.word.count) * 128 : .infinity)
                        .opacity(isCarried ? 0 : 1)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onSpot(item.id, $0) }
                } else {
                    Text(item.word).font(.system(size: 36, weight: .bold)).foregroundStyle((vibe ?? .blue).ink).lineLimit(2).minimumScaleFactor(0.5).multilineTextAlignment(.leading)
                        .rise(from)
                        .opacity(isCarried ? 0 : 1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(TapStyle(scale: 0.97, bounce: 0))
        .allowsHitTesting(item.action != nil)
        .accessibilityLabel(item.says)
        .accessibilityHint(item.hint)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// 글씨를 아주 크게 쓰는 사람에게는 큰 글자 대신 이름표와 답을 차례로 적는다.
    private var plain: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(items) { item in
                Button { item.action?() } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        if !item.label.isEmpty { Text(item.label).font(.footnote.weight(.bold)) }
                        Text(item.word).font(.title2.weight(.bold)).foregroundStyle((vibe ?? .blue).ink).multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TapStyle(bounce: 0))
                .accessibilityLabel(item.says)
                .accessibilityHint(item.hint)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

extension TeamPlan {
    /// 요일과 시각("월요일6시") 아래에 이어지는 날짜와 끝나는 때: "1월4일", "9시까지". 날짜를 맡겼으면 정해 둔 시간대다.
    func whenWords(pick: @escaping (PlanQuestion) -> Void) -> [PlanWords.Item] {
        let sample = asksDay ? openDays.min().map { on($0) } : self
        guard let start = sample?.startsAt, let end = sample?.endsAt else { return [] }
        let says = (asksDay ? timeText : whenText) ?? "", change = tr("눌러서 바꿔요")
        return [.init(id: "when-from", label: tr("언제"), word: asksDay ? start.bigParts().last ?? "" : start.bigDay, says: says, hint: change, isWhen: true) { pick(.day) },
                .init(id: "when-to", word: bigLabel("\(end.bigParts().last ?? "")까지"), says: says, hint: change, isWhen: true) { pick(.day) }]
    }

    /// 만나는 때 아래에 이어지는 모든 낱말. 누를 수 없는 글자다.
    @MainActor var allWords: [PlanWords.Item] { whenWords { _ in } + words { _ in } }

    /// 약속의 답들을 한 문장처럼 읽히는 차례로: 어디서, 할 것, 만날 팀.
    /// 만날 팀은 조건을 따로 골랐을 때만 적는다("누구나"는 알려 줄 것이 없다). 고치는 화면처럼 모두 눌러야 하는 곳에서는 showsAll로 다 적는다.
    func words(showsAll: Bool = false, pick: @escaping (PlanQuestion) -> Void) -> [PlanWords.Item] {
        let change = tr("눌러서 바꿔요")
        let spot = if case .area(let name, _, _) = place { Districts.short(name) } else { bigLabel("어디든") }
        var all = [PlanWords.Item(id: "place", label: tr("어디서"), word: spot, says: tr("어디서") + ", " + (place?.title ?? ""), hint: change) { pick(.place) }]
        for (index, item) in activities.enumerated() {
            all.append(PlanWords.Item(id: "activity-" + item.id, label: index == 0 ? tr("할 것") : "", word: item.bigWord, says: tr("할 것") + ", " + item.title, hint: change) { pick(.activity) })
        }
        guard showsAll || !mixes.isEmpty else { return all }
        let wanted = mixes.isEmpty ? [TeamMix?.none] : TeamMix.allCases.filter(mixes.contains).map(Optional.init)
        for (index, mix) in wanted.enumerated() {
            all.append(PlanWords.Item(id: "mix-\(index)", label: index == 0 ? tr("만날 팀") : "", word: mix.poster, says: tr("만날 팀") + ", " + mixText, hint: change) { pick(.people) })
        }
        return all
    }
}
