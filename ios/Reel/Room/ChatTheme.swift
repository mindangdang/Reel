import SwiftUI

// 채팅방 테마와 말풍선 (2026-12-22 사용자 요청: "인스타그램 DM형식으로", "채팅 테마 인스타 디엠처럼 바꿀 수 있게").
// 테마는 보낸 말풍선의 그러데이션, 대화 바탕, 강조색을 바꾼다. 인스타그램의 색·이름·그림은 쓰지 않고 Reel의 것으로 지었다.
// 보낸 말풍선의 그러데이션은 화면에 붙어 있다: 말풍선이 화면 위쪽에 있으면 윗색, 아래쪽이면 아랫색에 가깝고, 스크롤하면 색이 따라 바뀐다.
// 테마는 지금 이 기기에만 방마다 저장한다. 서버가 방의 테마를 들고 있으면 네 명이 같은 테마를 보게 할 수 있다(FLOW.md, 민준님께 넘길 약속 후보).

enum ChatTheme: String, CaseIterable, Identifiable {
    case reel, dusk, ocean, forest, berry, mono

    var id: String { rawValue }

    var name: String {
        switch self {
        case .reel: tr("기본")
        case .dusk: tr("노을")
        case .ocean: tr("바다")
        case .forest: tr("숲")
        case .berry: tr("베리")
        case .mono: tr("흑백")
        }
    }

    /// 테마 창의 칸을 채우는 큰 글자
    var word: String {
        switch self {
        case .reel: bigLabel("기본")
        case .dusk: bigLabel("노을")
        case .ocean: bigLabel("바다")
        case .forest: bigLabel("숲")
        case .berry: bigLabel("베리")
        case .mono: bigLabel("흑백")
        }
    }

    /// 방 전체가 물드는 색 한 벌 (2026-12-31 새 느낌). 바탕·받은 말풍선·떠 있는 단추·보낸 말풍선이 모두 여기서 나온다.
    /// 바탕은 모두 흰 글씨가 읽히는 밝기라, 테마를 바꿔도 글이 그대로 읽힌다.
    var tone: Tone {
        switch self {
        case .reel: .blue
        case .dusk: .orange
        case .ocean: .teal
        case .forest: .green
        case .berry: .violet
        case .mono: .gray
        }
    }

    /// 보낸 말풍선의 윗색과 아랫색
    var colors: [Color] { [tone.ink, tone.ink] }

    var gradient: LinearGradient { LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom) }

    /// 강조 글자와 작은 표시(알림 점, 아이콘)의 색
    var accent: Color { tone.ink }

    /// 색 단추의 색
    var tint: Color { tone.ink }

    /// 보낸 말풍선과 색 단추 위의 글자색
    var onColor: Color { tone.deep }

    /// 대화 바탕
    var background: Color { tone.ground }

    /// 보낸 말풍선 그러데이션이 걸치는 좌표 공간(방 화면)의 이름
    static let space = "reel-chat-room"
}

extension ChatTheme {
    /// 방마다 이 기기에 저장해 둔 테마. 없으면 기본.
    /// 확인용(개발 빌드): `-chattheme dusk`로 실행하면 저장한 것보다 먼저 쓴다.
    static func saved(for room: String) -> ChatTheme {
        #if DEBUG
        if let wanted = UserDefaults.standard.string(forKey: "chattheme").flatMap(ChatTheme.init(rawValue:)) { return wanted }
        #endif
        return UserDefaults.standard.string(forKey: key(room)).flatMap(ChatTheme.init(rawValue:)) ?? .reel
    }

    static func save(_ theme: ChatTheme, for room: String) {
        UserDefaults.standard.set(theme.rawValue, forKey: key(room))
    }

    private static func key(_ room: String) -> String { "reel.chatTheme." + room }
}

private struct ChatThemeKey: EnvironmentKey { static let defaultValue = ChatTheme.reel }

extension EnvironmentValues {
    /// 지금 방의 테마. 방에서 여는 약속 시트가 강조색을 맞춘다.
    var chatTheme: ChatTheme {
        get { self[ChatThemeKey.self] }
        set { self[ChatThemeKey.self] = newValue }
    }
}

/// 채팅방의 글과 그림 색. 사용자가 보낸 인스타그램 DM 화면에서 잰 색이다.
/// 유리와 재질 위에서는 `.primary`·`.secondary`가 흐린 회색으로 옅어져서(2026-12-22 시뮬레이터에서 확인) 색을 직접 정한다.
extension Color {
    /// 이름, 받은 말, 단추의 그림
    static let chatInk = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .white : UIColor(red: 12 / 255, green: 15 / 255, blue: 20 / 255, alpha: 1) })
    /// 시각, 이름 아래의 작은 글, 입력칸의 안내 글
    static let chatQuiet = Color(uiColor: UIColor {
        $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.78) : UIColor(red: 105 / 255, green: 110 / 255, blue: 118 / 255, alpha: 1)
    })
}

// MARK: - 말풍선

/// 말풍선 모양. 같은 사람이 잇달아 보낸 말은 서로 붙은 쪽 모서리를 작게 해서 한 묶음으로 보인다(인스타그램 DM처럼).
/// 보낸 말은 오른쪽, 받은 말은 왼쪽 모서리가 붙는다.
func chatBubbleShape(isMine: Bool, joinsAbove: Bool, joinsBelow: Bool) -> UnevenRoundedRectangle {
    let round: CGFloat = 20
    let joined: CGFloat = 5
    if isMine {
        return UnevenRoundedRectangle(topLeadingRadius: round, bottomLeadingRadius: round,
                                      bottomTrailingRadius: joinsBelow ? joined : round, topTrailingRadius: joinsAbove ? joined : round,
                                      style: .continuous)
    }
    return UnevenRoundedRectangle(topLeadingRadius: joinsAbove ? joined : round, bottomLeadingRadius: joinsBelow ? joined : round,
                                  bottomTrailingRadius: round, topTrailingRadius: round, style: .continuous)
}

/// 글로 된 말풍선 하나
struct ChatBubble: View {
    let text: String
    let isMine: Bool
    var joinsAbove = false
    var joinsBelow = false
    let theme: ChatTheme
    /// 방 화면의 크기. 주면 그러데이션이 화면에 붙고, 없으면 말풍선 안에서만 진다(테마 미리보기).
    var area: CGSize?

    var body: some View {
        Text(text)
            .font(.subheadline)
            .padding(.horizontal, 13)
            .padding(.vertical, 10.5)
            .modifier(BubbleSkin(isMine: isMine, shape: chatBubbleShape(isMine: isMine, joinsAbove: joinsAbove, joinsBelow: joinsBelow), theme: theme, area: area))
    }
}

/// 말풍선의 색과 모양: 보낸 말은 테마 그러데이션 위에 흰 글자, 받은 말은 옅은 회색 위에 글자. 글과 음성이 함께 쓴다.
struct BubbleSkin: ViewModifier {
    let isMine: Bool
    let shape: UnevenRoundedRectangle
    let theme: ChatTheme
    /// 방 화면의 크기. 없으면 그러데이션이 말풍선 안에서만 진다.
    var area: CGSize?
    func body(content: Content) -> some View {
        content
            .foregroundStyle(isMine ? theme.onColor : Color.chatInk)
            .background(alignment: .topLeading) {
                if !isMine {
                    theme.tone.well
                } else if theme.colors[0] == theme.colors[1] {
                    theme.colors[0]
                } else if let area {
                    ScreenGradient(theme: theme, height: area.height)
                } else {
                    theme.gradient
                }
            }
            .clipShape(shape)
            // 자르기(clipShape)는 그림만 자르고 눌리는 곳은 줄이지 않는다. 눌리는 곳도 말풍선 모양으로 한정한다.
            .contentShape(shape)
            .contentShape(.contextMenuPreview, shape)
    }
}

/// 방 화면 높이에 걸친 그러데이션에서 이 말풍선이 있는 높이만큼을 칠한다. 그래서 같은 높이에 있는 말풍선은 같은 색이고, 스크롤하면 색이 따라 바뀐다.
/// 칠하는 시작점과 끝점만 말풍선 자리에 맞춰 옮긴다. 예전에는 화면 크기의 판을 옮겨 놓고 잘랐는데, 자판이 올라오는 동안 바탕이 글자보다
/// 먼저 제자리로 가 버렸고(2026-12-22 시뮬레이터에서 확인), 잘린 바깥이 위아래 단추의 눌림을 가로챘다.
private struct ScreenGradient: View {
    let theme: ChatTheme
    /// 방 화면의 높이
    let height: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .named(ChatTheme.space))
            let own = max(frame.height, 1)
            LinearGradient(colors: theme.colors, startPoint: UnitPoint(x: 0.5, y: -frame.minY / own), endPoint: UnitPoint(x: 0.5, y: (height - frame.minY) / own))
        }
    }
}

// MARK: - 테마 고르기

/// 채팅 테마 고르기. 색마다 칸 하나이고 이름이 칸을 채운다. 고른 칸은 밝아지면서 고무판처럼 넓어지고 나머지가 자리를 내준다.
/// 누르는 즉시 시트 뒤의 방이 바뀌어서 미리보기는 따로 두지 않는다
/// (2027-01-01 사용자: 말풍선 미리보기와 동그라미 여섯 개를 두고 "테마 고르는 창이 너무 못생김").
struct ChatThemePicker: View {
    @Binding var theme: ChatTheme
    /// 스크롤하지 않고 다 보이는 데 필요한 높이(위의 제목 막대 포함). 시트가 높이를 맞추는 데 쓴다.
    var onHeight: (CGFloat) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var bar: CGFloat = 0
    @State private var content: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                tiles.frame(height: 350)
                Text(tr("테마는 이 휴대폰에서만 바뀌어요."))
                    .font(.footnote)
                    .foregroundStyle(Color.chatQuiet)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, VibePageMetrics.edge)
            .padding(.vertical, 10)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in
                content = new
                onHeight(bar + content)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { new in
            bar = new
            onHeight(bar + content)
        }
        .modifier(VibeList())
        .navigationTitle(tr("테마"))
        .navigationBarTitleDisplayMode(.inline)
    }

    /// 두 칸씩 세 줄
    private var tiles: some View {
        GeometryReader { proxy in
            let all = ChatTheme.allCases, chosen = all.firstIndex(of: theme) ?? 0, gap = VibePageMetrics.gap
            let rows = Letters.frames(count: (all.count + 1) / 2, weights: (0..<(all.count + 1) / 2).map { $0 == chosen / 2 ? 1.45 : 1 }, axis: .vertical, size: proxy.size, gap: gap)
            ZStack(alignment: .topLeading) {
                ForEach(Array(all.enumerated()), id: \.element) { index, item in
                    let row = rows[index / 2]
                    let places = Letters.frames(count: 2, weights: (0..<2).map { index / 2 == chosen / 2 && $0 == chosen % 2 ? 1.6 : 1 }, axis: .horizontal, size: row.size, gap: gap)
                    tile(item)
                        .frame(width: places[index % 2].width, height: row.height)
                        .offset(x: places[index % 2].minX, y: row.minY)
                }
            }
        }
    }

    private func tile(_ item: ChatTheme) -> some View {
        let isOn = item == theme, shape = RoundedRectangle(cornerRadius: VibePageMetrics.corner, style: .continuous)
        return Button {
            guard !isOn else { return }
            Haptic.select()
            withAnimation(calm ? .easeOut(duration: 0.25) : .timingCurve(0.45, 0, 0.15, 1, duration: 0.75)) { theme = item }
        } label: {
            shape.fill(isOn ? item.tone.ink : item.tone.ground)
                .overlay {
                    FitWord(word: item.word, limit: 9, widest: 92)
                        .environment(\.vibe, isOn ? item.tone.flipped : item.tone)
                        .frame(maxHeight: 92)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 16)
                }
                .contentShape(shape)
        }
        .buttonStyle(TapStyle(scale: 0.98, hasHaptic: false, bounce: 0))
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
