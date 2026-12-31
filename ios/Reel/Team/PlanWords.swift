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
        let action: () -> Void
    }

    let items: [Item]
    @Environment(\.vibe) private var vibe
    @Environment(\.dynamicTypeSize) private var typeSize

    /// 큰 글자로 쓸 수 있는 가장 긴 글자 수. 네모난 글자(한글)는 넓어서 더 짧다.
    private static func isBig(_ word: String) -> Bool { word.count <= (BlockWord.isSquare(word) ? 9 : 13) }
    private static func size(_ word: String) -> CGFloat { isBig(word) ? max(2, CGFloat(word.count) * (BlockWord.isSquare(word) ? 1 : 0.68)) : 7 }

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

    var body: some View {
        if typeSize.isAccessibilitySize { plain } else { poster }
    }

    private var poster: some View {
        GeometryReader { proxy in
            let sizes = items.map { Self.size($0.word) }, rows = Self.rows(sizes)
            let frames = Letters.frames(count: rows.count, weights: [], axis: .vertical, size: proxy.size, gap: 11)
            ZStack(alignment: .topLeading) {
                ForEach(rows.indices, id: \.self) { index in
                    let row = rows[index], places = Letters.frames(count: row.count, weights: row.map { sizes[$0] }, axis: .horizontal, size: frames[index].size, gap: 26)
                    ForEach(Array(row.enumerated()), id: \.element) { place, item in
                        // 위의 "토요일6시"에 이어 줄마다 왼쪽 글자부터 한 자씩 들어온다.
                        let before = row[..<item].reduce(0) { $0 + items[$1].word.count }
                        cell(items[item], isAlone: row.count == 1, from: 0.9 + 0.75 * Double(index) + 0.3 * Double(before))
                            .frame(width: places[place].width, height: frames[index].height)
                            .offset(x: places[place].minX, y: frames[index].minY)
                    }
                }
            }
        }
    }

    private func cell(_ item: Item, isAlone: Bool, from: Double) -> some View {
        Button(action: item.action) {
            Group {
                if Self.isBig(item.word) {
                    Letters(word: item.word, axis: .horizontal, gap: 5, from: from)
                        // 두 글자가 홀로 한 줄에 서면 옆으로 퍼져 보인다.
                        .frame(maxWidth: isAlone ? CGFloat(item.word.count) * 128 : .infinity)
                } else {
                    Text(item.word).font(.system(size: 36, weight: .bold)).foregroundStyle((vibe ?? .blue).ink).lineLimit(2).minimumScaleFactor(0.5).multilineTextAlignment(.leading)
                        .rise(from)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(TapStyle(scale: 0.97, bounce: 0))
        .accessibilityLabel(item.says)
        .accessibilityHint(item.hint)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// 글씨를 아주 크게 쓰는 사람에게는 큰 글자 대신 이름표와 답을 차례로 적는다.
    private var plain: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(items) { item in
                Button(action: item.action) {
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
