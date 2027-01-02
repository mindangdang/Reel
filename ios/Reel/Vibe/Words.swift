import SwiftUI

// 큰 낱말로 채운 칸들. 고르는 칸, 사람 한 명의 칸, 화면 위쪽의 큰 낱말이 모두 여기 있다.

/// 칸을 꽉 채우는 낱말. 길어서 큰 글자로는 읽기 어려우면 굵은 보통 글자로 쓴다(다른 나라 말, 긴 팀 이름).
struct FitWord: View {
    let word: String
    var limit = 5
    /// 치거나 고를 때마다 바뀌는 낱말인지
    var isLive = false
    /// 글자 하나가 차지할 수 있는 가장 넓은 자리. 두 글자가 옆으로 퍼져 보이지 않게 한다.
    var widest: CGFloat = 130
    @Environment(\.vibe) private var vibe

    static func fits(_ word: String, limit: Int = 5) -> Bool { word.count <= limit && !word.contains(" ") }

    var body: some View {
        if Self.fits(word, limit: limit) {
            Letters(word: word, axis: .horizontal, gap: 5, isLive: isLive)
                .frame(maxWidth: CGFloat(word.count) * widest)
        } else {
            Text(word)
                .font(.system(size: 34, weight: .bold))
                .minimumScaleFactor(0.45)
                .lineLimit(2)
                .foregroundStyle(vibe?.ink ?? .primary)
                .frame(maxHeight: .infinity)
        }
    }
}

/// 큰 칸을 채우는 낱말. 한글처럼 한 글자가 네모난 말은 네 글자를 두 줄로 쌓고, 다른 나라 말은 한 줄로 둔다.
struct BlockWord: View {
    let word: String

    /// 한글·한자·가나처럼 한 글자가 네모난 말인지
    static func isSquare(_ word: String) -> Bool {
        word.unicodeScalars.allSatisfy { (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) || (0xAC00...0xD7A3).contains($0.value) }
    }

    private var rows: [String] {
        Self.isSquare(word) && word.count == 4 ? [String(word.prefix(2)), String(word.suffix(2))] : [word]
    }

    var body: some View {
        VStack(spacing: 10) {
            ForEach(rows, id: \.self) { row in
                Letters(word: row, axis: .horizontal, gap: 7).frame(maxHeight: rows.count == 1 ? 190 : .infinity)
            }
        }
    }
}

/// 고르는 칸 하나. 고르면 밝은 색이 차오르고 낱말이 짙어진다.
struct WordChoice: View {
    let word: String
    /// 읽어 주기에서 들리는 이름
    var label: String?
    let isOn: Bool
    var inset: CGFloat = 16
    /// 글자 하나가 차지할 수 있는 가장 넓은 자리
    var widest: CGFloat = 130
    /// 고르지 않은 칸은 바탕 없이 글자만 둘지
    var isBare = false
    /// 큰 글자로 쓸 수 있는 가장 긴 글자 수. 한 묶음의 칸들이 같은 모양이 되게 부르는 쪽이 정한다.
    var limit = 5
    var at = 0.4
    let action: () -> Void
    @Environment(\.vibe) private var vibe

    var body: some View {
        let tone = vibe ?? .blue
        Button(action: action) {
            VibeTile(fill: isOn ? tone.ink : isBare ? .clear : tone.well) {
                FitWord(word: word, limit: limit, widest: widest)
                    .environment(\.vibe, isOn ? tone.flipped : tone)
                    .padding(inset)
            }
        }
        .buttonStyle(TapStyle(scale: 0.98, bounce: 0))
        .accessibilityLabel(label ?? word)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .rise(at, distance: 84)
    }
}

/// 사람 한 명의 칸. 사진이 있으면 사진, 없으면 이름이 칸을 채운다. note는 칸 아래쪽의 짧은 말이다.
struct PersonTile: View {
    let name: String
    let photo: UIImage?
    var note = ""
    /// 밝게 찬 칸인지(수락함, 고름)
    var isLit = false
    /// 폭이 좁고 긴 칸인지. 짧은 이름을 위아래로 쌓아서 글자가 가늘게 늘어나지 않게 한다.
    var isTall = false
    /// 칸 없이 이름만 바탕 위에 둘지. 밝게 차면 그때 칸이 생긴다.
    var isBare = false
    @Environment(\.vibe) private var vibe

    private var stacks: Bool { isTall && name.posterName.count <= 3 && BlockWord.isSquare(name.posterName) }

    var body: some View {
        let tone = vibe ?? .blue
        if let photo {
            VibePhoto(image: photo)
                .overlay(alignment: .bottom) { PhotoLabel(name: name, line: note, height: 36) }
                .clipShape(RoundedRectangle(cornerRadius: VibePageMetrics.corner, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: VibePageMetrics.corner, style: .continuous).strokeBorder(tone.ink, lineWidth: isLit ? 5 : 0) }
        } else {
            VibeTile(fill: isLit ? tone.ink : isBare ? .clear : nil) {
                GeometryReader { proxy in
                    // 사람이 많아 칸이 낮으면 이름 옆에 짧은 말을 둔다. 아래에 두면 이름이 납작하게 눌린다.
                    let isLow = proxy.size.height < 150
                    let layout = isLow ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 9))
                    layout {
                        Group {
                            if stacks {
                                Letters(word: name.posterName, axis: .vertical, gap: 8)
                            } else {
                                NameWidth(count: name.posterName.count) { FitWord(word: name.posterName, limit: 6, widest: 400) }.frame(maxHeight: isTall ? 110 : 210)
                            }
                        }
                        .environment(\.vibe, isLit ? tone.flipped : tone)
                        if isLow, !note.isEmpty { Spacer(minLength: 0) }
                        if !note.isEmpty {
                            Text(isLow ? note : note.replacingOccurrences(of: "\n", with: " · ")).font(.subheadline.weight(.semibold)).foregroundStyle(isLit ? tone.deep : .white).lineLimit(isLow ? 2 : 1).minimumScaleFactor(0.7)
                                .multilineTextAlignment(isLow ? .trailing : .leading)
                                .frame(maxWidth: isLow ? proxy.size.width * 0.36 : nil, alignment: .trailing)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, isLow ? 13 : 16)
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: note.isEmpty ? .center : .leading)
                }
            }
        }
    }

    /// 이름의 너비는 칸의 높이를 따른다. 높은 칸에서는 두 글자 이름도 칸을 채우고, 낮은 칸에서는 옆으로 퍼지지 않는다.
    private struct NameWidth: Layout {
        let count: Int

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let height = proposal.height ?? 120, full = proposal.width ?? 300
            return CGSize(width: min(full, CGFloat(count) * min(max(height * 1.15, 40), 190)), height: height)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}

/// 화면 너비를 채운 큰 낱말 한 줄. 기다리는 화면에서는 글자들이 번갈아 천천히 넓어진다.
struct WordBanner: View {
    let word: String
    var height: CGFloat = 122
    /// 또렷한지. 아니면 바탕에 스민 옅은 색이다.
    var isClear = true
    /// 기다리는 중인지
    var isWaiting = false
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var front: Int?

    var body: some View {
        let cells = Array(word)
        Group {
            if FitWord.fits(word, limit: 8) {
                Letters(word: word, axis: .horizontal, weights: isWaiting ? cells.indices.map { front != nil && $0 % 2 == front ? 1.34 : 1 } : [],
                        isClear: cells.map { _ in isClear })
            } else {
                FitWord(word: word)
            }
        }
        .frame(height: height)
        .task(id: isWaiting) {
            guard isWaiting, !calm else { return }
            // 숨 쉬듯 천천히. 끝에서 멈칫하지 않게 처음과 끝이 모두 완만한 곡선이다.
            while (try? await Task.sleep(for: .seconds(front == nil ? 1.6 : 3.4))) != nil {
                withAnimation(.timingCurve(0.45, 0, 0.35, 1, duration: 2.6)) { front = front == 0 ? 1 : 0 }
            }
        }
    }
}

/// 화면 한가운데의 이름 하나. 칸도 다른 낱말도 없이 이름만 크게 둔다. 사진이 있으면 사진이다.
/// (2027-01-01 사용자: "화면들 다 너무 복잡하고" → 한 화면에 큰 것은 하나만)
struct SoloName: View {
    let name: String
    let photo: UIImage?
    /// 답을 기다리는 동안 글자들이 번갈아 천천히 넓어진다.
    var isWaiting = false

    var body: some View {
        let word = name.posterName, isSquare = BlockWord.isSquare(word)
        Group {
            if let photo {
                VibePhoto(image: photo).rise(0.3, distance: 84)
            } else {
                WordBanner(word: word, height: min(270, (isSquare ? 560 : 760) / CGFloat(max(1, word.count))), isWaiting: isWaiting)
            }
        }
        .frame(minHeight: 300, maxHeight: .infinity)
        .accessibilityHidden(true)
    }
}

/// 아직 친구를 고르지 않은 화면. 초대를 보내면 벌어질 일을 먼저 보여 준다: 내가 "같이놀래?" 하고 물으면 친구들이 하나씩 답한다.
/// 말풍선이 하나씩 올라온 다음에는 한 번에 하나만 천천히 커졌다가 돌아온다. 눌러도 아래 단추와 같은 일을 한다.
/// (2027-01-01 사용자: "나/친구" 두 칸에 "뭘 해야하는지도 모르겠고", 큰 글자로만 물은 "누구랑 같이 놀까"에 "재미가 없고 왜 이게 있는지 모르겠음")
struct AskTalk: View {
    let action: () -> Void
    @Environment(\.vibe) private var vibe
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var front: Int?

    private struct Line {
        let word: String
        let isMine: Bool
        /// 화면에서 차지하는 너비와, 다른 말풍선과 견준 높이
        let wide: CGFloat, tall: CGFloat
    }
    private var lines: [Line] {
        [Line(word: bigLabel("같이놀래?"), isMine: true, wide: 0.9, tall: 1.35), Line(word: bigLabel("좋아!"), isMine: false, wide: 0.6, tall: 1),
         Line(word: bigLabel("언제볼까?"), isMine: false, wide: 0.8, tall: 1), Line(word: bigLabel("콜!"), isMine: false, wide: 0.46, tall: 1)]
    }

    var body: some View {
        let lines = lines, tone = vibe ?? .red
        GeometryReader { proxy in
            let frames = Letters.frames(count: lines.count, weights: lines.indices.map { lines[$0].tall * ($0 == front ? 1.32 : 1) }, axis: .vertical, size: proxy.size, gap: VibePageMetrics.gap)
            ZStack(alignment: .topLeading) {
                ForEach(lines.indices, id: \.self) { index in
                    let line = lines[index], width = proxy.size.width * (line.wide + (index == front ? 0.1 : 0))
                    Letters(word: line.word, axis: .horizontal, gap: 6, isStill: true)
                        .environment(\.vibe, line.isMine ? tone.flipped : tone)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 18)
                        .frame(width: width, height: frames[index].height)
                        .background(line.isMine ? tone.ink : tone.well, in: Self.bubble(line.isMine))
                        .rise(0.2 + 2.5 * Double(index), distance: 56)
                        .offset(x: line.isMine ? proxy.size.width - width : 0, y: frames[index].minY)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { Haptic.light(); action() }
        .accessibilityHidden(true)
        .task {
            guard !calm else { return }
            while (try? await Task.sleep(for: .seconds(front == nil ? 3.4 : 3))) != nil {
                withAnimation(.timingCurve(0.45, 0, 0.35, 1, duration: 2.6)) { front = ((front ?? -1) + 1) % lines.count }
            }
        }
    }

    /// 말한 사람 쪽의 아래 모서리만 뾰족하다.
    private static func bubble(_ isMine: Bool) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 30, bottomLeadingRadius: isMine ? 30 : 8, bottomTrailingRadius: isMine ? 8 : 30, topTrailingRadius: 30, style: .continuous)
    }
}

/// 글이 든 칸: 굵은 한 줄과 그 아래 작은 줄, 오른쪽에 은은한 표시.
struct TextTile: View {
    let title: String
    var detail = ""
    var symbol = "chevron.right"
    var isLit = false
    var minHeight: CGFloat = 68
    @Environment(\.vibe) private var vibe

    var body: some View {
        let tone = vibe ?? .blue, shape = RoundedRectangle(cornerRadius: VibePageMetrics.corner, style: .continuous)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title3.weight(.bold)).lineLimit(2).minimumScaleFactor(0.75)
                if !detail.isEmpty { Text(detail).font(.subheadline.weight(.semibold)).lineLimit(3) }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if !symbol.isEmpty { TileMark(symbol: symbol, isLit: isLit) }
        }
        .foregroundStyle(isLit ? tone.deep : .white)
        .padding(.leading, 20)
        .padding(.trailing, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: minHeight)
        .background(isLit ? tone.ink : tone.well, in: shape)
        .contentShape(shape)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}
