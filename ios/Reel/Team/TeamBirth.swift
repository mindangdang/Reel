import SwiftUI

/// 팀이 생기는 순간. 내 이름이 화면을 가득 채우면 친구 이름이 아래에서 밀고 올라오고, 둘이 번갈아 크게 부풀었다가 같은 색 한 덩어리가 된다.
/// 팀 이름을 지을 사람에게는 그 글자들이 그대로 모여 팀 이름이 된다. 화면이 바뀌는 느낌 없이 "팀 이름, 이대로 갈까요?"로 이어진다.
/// (2027-01-01 사용자: "할때 더 모션이 있어야하고 뭔가 더 벅차게 해야함 기존처럼. 그리고 팀 이름으로 넘어가는 그 플로우도 좀 변경해야함 너무 어색함")
/// 내 얼굴은 두지 않는다 (2026-12-31 사용자: "여기에 이게 왜 있는지 모르겠음").
struct TeamBirth: View {
    let mine: String
    let mate: String
    let photo: UIImage?
    /// 이 칸보다 아래로 더 써도 되는 높이(아직 보이지 않는 단추 자리)
    var spare: CGFloat = 0
    /// 팀 이름이 될 글자들의 자리(띄어쓰기는 뺀 순서). 비어 있으면 글자들이 모이지 않고 물러난다.
    var target: (CGSize) -> [CGRect] = { _ in [] }
    /// 두 이름이 한 덩어리가 됐다. 이때 "우리 팀이 생겼어요!"가 나온다.
    let onTogether: () -> Void
    /// 다음으로 넘어가기 시작한다.
    let onLeave: () -> Void
    /// 글자들이 팀 이름 자리에 닿았다.
    var onLand: () -> Void = {}

    enum Beat { case alone, pushed, mineSwells, mateSwells, together, sided, named }
    @State private var beat = Beat.alone
    /// 지금 넓어진 글자. 한 덩어리가 된 뒤 앞 글자부터 차례로 물결이 지나간다.
    @State private var swell: Int?
    @State private var isSkipped = false
    @Environment(\.vibe) private var vibe
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.accessibilityVoiceOverEnabled) private var isRead
    @Environment(\.dynamicTypeSize) private var typeSize

    private var letters: [String] { (mine + mate).map(String.init) }
    private var isOne: Bool { [.together, .sided, .named].contains(beat) }

    var body: some View {
        let tone = vibe ?? .pink
        GeometryReader { proxy in
            let spots = frames(in: proxy.size)
            ZStack(alignment: .topLeading) {
                if let photo {
                    let room = middle(in: proxy.size)
                    VibePhoto(image: photo)
                        .opacity(beat == .together ? 1 : 0)
                        .frame(width: room.width, height: room.height)
                        .offset(x: room.minX, y: room.minY)
                }
                ForEach(letters.indices, id: \.self) { index in
                    let isMine = index < mine.count
                    BigLetter(text: letters[index], fills: true)
                        // 만나기 전에는 두 사람의 색이 다르고, 하나가 되면 같은 색이다.
                        .foregroundStyle(isMine || isOne ? tone.ink : .white)
                        .opacity(isMine || beat != .alone ? 1 : 0)
                        .opacity([.sided, .named].contains(beat) && target(proxy.size).isEmpty ? 0 : 1)
                        .frame(width: spots[index].width, height: spots[index].height)
                        .modifier(Rise(at: isMine ? 0.3 * Double(index) : 0, distance: isMine ? 120 : 0))
                        .offset(x: spots[index].minX, y: spots[index].minY)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if beat == .together { isSkipped = true } }
        .accessibilityHidden(true)
        .task { await play() }
    }

    // MARK: 자리

    /// 윗줄은 나, 아랫줄은 친구. 친구 사진이 있으면 마지막에 두 이름 사이가 열리며 들어온다.
    private func rows(in size: CGSize) -> (mine: CGRect, photo: CGRect, mate: CGRect) {
        let gap: CGFloat = 12, height = size.height + spare
        let weights: (CGFloat, CGFloat, CGFloat) = switch beat {
        case .alone: (1, 0, 0)
        case .pushed: (1, 0, 1)
        case .mineSwells: (1.9, 0, 1)
        case .mateSwells: (1, 0, 1.9)
        case .together, .sided, .named: photo == nil ? (1, 0, 1) : (1, 1.7, 1)
        }
        let gaps = gap * (beat == .alone ? 0 : weights.1 > 0 ? 2 : 1), room = max(0, height - gaps), sum = weights.0 + weights.1 + weights.2
        let first = room * weights.0 / sum, second = room * weights.1 / sum, third = room * weights.2 / sum
        let top = CGRect(x: 0, y: 0, width: size.width, height: first)
        let between = CGRect(x: 0, y: first + gap, width: size.width, height: second)
        return (top, between, CGRect(x: 0, y: height - third, width: size.width, height: third))
    }

    private func middle(in size: CGSize) -> CGRect { rows(in: size).photo }

    private func frames(in size: CGSize) -> [CGRect] {
        let ends = target(size)
        if beat == .named, ends.count == letters.count { return ends }
        let rows = rows(in: size)
        func line(_ word: String, _ row: CGRect, from first: Int) -> [CGRect] {
            // 자모 하나뿐인 이름("ㅇ")을 줄 가득 넓히면 글자로 보이지 않는다. 키에 맞는 너비로 가운데에 둔다.
            var row = row
            if word.unicodeScalars.count == 1, let only = word.unicodeScalars.first, (0x3131...0x318E).contains(only.value) {
                row = row.insetBy(dx: max(0, (row.width - row.height * 0.8) / 2), dy: 0)
            }
            let weights = word.enumerated().map { Glyph.width(String($1)) * (swell == first + $0 ? 1.5 : 1) }
            return Letters.frames(count: word.count, weights: weights, axis: .horizontal, size: row.size, gap: 9).map { $0.offsetBy(dx: row.minX, dy: row.minY) }
        }
        let now = line(mine, rows.mine, from: 0) + line(mate, rows.mate, from: mine.count)
        // 한 줄로 모이기 전에, 저마다의 줄에서 팀 이름의 제 자리만큼 옆으로 먼저 좁아진다. 그래야 모이는 길에 서로 덮지 않는다.
        guard beat == .sided, ends.count == now.count else { return now }
        return zip(now, ends).map { CGRect(x: $1.minX, y: $0.minY, width: $1.width, height: $0.height) }
    }

    // MARK: 차례

    private func wait(_ seconds: Double) async -> Bool { (try? await Task.sleep(for: .seconds(seconds))) != nil }

    private func move(to next: Beat, _ seconds: Double) {
        withAnimation(calm ? .easeInOut(duration: 0.3) : .timingCurve(0.45, 0, 0.15, 1, duration: seconds)) { beat = next }
    }

    private func thump(_ strength: CGFloat) { UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: strength) }

    @MainActor
    private func play() async {
        await Glyph.prepare([mine, mate])
        if beat == .alone, !calm, !isRead {
            guard await wait(0.95) else { return }
            // 친구가 밀고 올라온다. 부딪히는 자리에서 한 번, 그다음 둘이 한 번씩 크게 뛴다.
            move(to: .pushed, 0.85)
            guard await wait(0.34) else { return }
            thump(0.55)
            guard await wait(0.4) else { return }
            move(to: .mineSwells, 0.6)
            thump(0.75)
            guard await wait(0.46) else { return }
            move(to: .mateSwells, 0.6)
            thump(0.9)
            guard await wait(0.46) else { return }
        }
        move(to: .together, 0.95)
        withAnimation(.easeInOut(duration: 0.7)) { onTogether() }
        Haptic.success()
        // 하나가 된 글자들 사이로 물결이 한 번 지나간다.
        if !calm, !isRead {
            guard await wait(0.55) else { return }
            for index in letters.indices where !isSkipped {
                withAnimation(.timingCurve(0.45, 0, 0.35, 1, duration: 0.62)) { swell = index }
                guard await wait(0.2) else { return }
            }
            withAnimation(.timingCurve(0.45, 0, 0.35, 1, duration: 0.8)) { swell = nil }
        }
        // 글을 읽을 만큼 머문다. 큰 글씨로 읽거나 소리로 듣는 사람에게는 시간을 더 준다. 톡 누르면 바로 넘어간다.
        for _ in 0..<(typeSize.isAccessibilitySize || isRead ? 40 : calm ? 24 : 14) where !isSkipped {
            guard await wait(0.1) else { return }
        }
        onLeave()
        guard await wait(0.05) else { return }
        // 모일 자리가 없으면 물러나는 대로 바로 넘긴다. 빈 화면이 남지 않게 한다.
        let gathers = !target(CGSize(width: 340, height: 420)).isEmpty
        if !calm, gathers {
            move(to: .sided, 0.75)
            guard await wait(0.42) else { return }
        }
        move(to: .named, gathers ? 0.95 : 0.35)
        guard await wait(calm || !gathers ? 0.3 : 1) else { return }
        onLand()
    }
}
