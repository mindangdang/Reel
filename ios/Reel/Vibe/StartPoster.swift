import SwiftUI

/// 첫 화면의 포스터. 가운데에서 로고가 한 줄로 그려진 뒤 위로 올라가고, 사진 네 장과 큰 글자가 아래에서 한 줄기로 들어온다.
/// 그다음에는 한 사람씩 천천히 앞으로 나온다: 그 사람의 사진과 옆 글자가 함께 늘어나고 화면이 그 사람의 색으로 물든다.
/// 사진을 누르거나 쓸면 손끝의 사람이 바로 나온다. 옆 글자는 로고(Reel)와 이어 읽는 짧은 문구다.
struct StartPoster: View {
    @Binding var tone: Tone
    /// 위에 다른 창이 떠 있으면 잠시 멈춘다.
    var isQuiet = false
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var isOpen = false
    @State private var isDrawn = false
    @State private var person: Int?
    @State private var phrase = 0
    /// 손으로 고르면 이때까지 저절로 넘어가지 않는다.
    @State private var heldUntil = Date.distantPast

    /// 견본 사진은 시연 빌드에서만 읽는다. 출시본에는 따로 정한 사진이 들어갈 때까지 선으로 그린 얼굴이 보인다.
    private struct Face { let photo: UIImage?; let at: CGPoint; let tone: Tone }
    private static let faces: [Face] = [("sodam", 0.52, 0.37, Tone.rose), ("hangyeol", 0.66, 0.5, .violet), ("jiwoo", 0.68, 0.53, .teal), ("haneul", 0.46, 0.47, .green)].map {
        #if DEBUG || REEL_DEMO
        let photo = UIImage(named: "sample-\($0.0).jpg")
        #else
        let photo: UIImage? = nil
        #endif
        return Face(photo: photo?.preparingForDisplay() ?? photo, at: CGPoint(x: $0.1, y: $0.2), tone: $0.3)
    }
    private static var phrases: [(String, String)] {
        [(poster("둘이오면"), poster("넷이놀아")), (poster("소개팅은"), poster("이제그만")), (poster("내친구랑"), poster("네친구랑")), (poster("이번주말"), poster("둘대둘로"))]
    }

    private var weights: [CGFloat] { (0..<4).map { $0 == person ? 2.5 : 1 } }

    var body: some View {
        GeometryReader { proxy in
            let logo: CGFloat = 96, whole: CGFloat = 236
            ZStack(alignment: .top) {
                VStack(spacing: 12) {
                    Color.clear.frame(height: 54)
                    if isOpen {
                        let words = Self.phrases[phrase % Self.phrases.count]
                        HStack(spacing: 12) {
                            Letters(word: words.0, weights: weights).frame(width: VibePageMetrics.side)
                            pictures
                            Letters(word: words.1, weights: weights).frame(width: VibePageMetrics.side)
                        }
                        .padding(.horizontal, VibePageMetrics.edge)
                    } else {
                        Color.clear
                    }
                }
                ReelLogoWriting(width: whole, onDrawn: { isDrawn = true })
                    .scaleEffect(isOpen ? logo / whole : 1, anchor: .top)
                    .offset(y: isOpen ? 4 : proxy.size.height * 0.46)
            }
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reel")
        .task(id: isDrawn) {
            guard isDrawn else { return }
            try? await Task.sleep(for: .seconds(calm ? 0 : 0.35))
            withAnimation(calm ? .easeInOut(duration: 0.3) : .smooth(duration: 1.0)) { isOpen = true }
        }
        .task(id: isOpen && !isQuiet && !calm) {
            guard isOpen, !isQuiet, !calm else { return }
            await play()
        }
    }

    private var pictures: some View {
        GeometryReader { proxy in
            let frames = Letters.frames(count: 4, weights: weights, axis: .vertical, size: proxy.size, gap: VibePageMetrics.gap)
            ZStack(alignment: .topLeading) {
                ForEach(0..<4, id: \.self) { i in
                    VibePhoto(image: Self.faces[i].photo, face: Self.faces[i].at, zoom: 1.24)
                        .overlay {
                            // 뒤로 물러난 사람은 바탕색에 살짝 잠긴다.
                            RoundedRectangle(cornerRadius: VibePageMetrics.corner, style: .continuous).fill(tone.ground).opacity(person == nil || person == i ? 0 : 0.3)
                        }
                        .frame(width: frames[i].width, height: frames[i].height)
                        .rise(Double(frames[i].midY / max(proxy.size.height, 1)), distance: 92)
                        .offset(y: frames[i].minY)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        heldUntil = .now + 5
                        // 고르게 나눈 네 자리로 정한다. 늘어난 칸을 기준으로 하면 손끝 밑에서 칸이 도망간다.
                        let next = min(3, max(0, Int(value.location.y / max(proxy.size.height, 1) * 4)))
                        if next != person { Haptic.select(); show(next) }
                    }
            )
        }
    }

    private func show(_ next: Int?) {
        withAnimation(.smooth(duration: calm ? 0.3 : 0.95)) {
            person = next
            tone = next.map { Self.faces[$0].tone } ?? .blue
        }
    }

    /// 두 사람을 보여 준 뒤 네 장이 고르게 돌아오면서 문구가 바뀐다.
    private func play() async {
        func rest(_ seconds: Double) async -> Bool {
            try? await Task.sleep(for: .seconds(seconds))
            while !Task.isCancelled, heldUntil > .now { try? await Task.sleep(for: .seconds(0.4)) }
            return !Task.isCancelled
        }
        guard await rest(1.9) else { return }
        while !Task.isCancelled {
            let first = phrase % 2 * 2
            for i in [first, first + 1] {
                show(i)
                guard await rest(2.7) else { return }
            }
            show(nil)
            phrase += 1
            guard await rest(2.3) else { return }
        }
    }
}
