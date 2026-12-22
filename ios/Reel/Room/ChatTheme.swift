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

    /// 보낸 말풍선의 윗색과 아랫색.
    /// 기본은 앱의 다른 화면과 같은 iOS 파랑 하나다(2026-12-22 사용자: "색은 ios 블루 컬러를 기본으로 사용해줘").
    /// 시스템 색이라 어두운 화면과 "대비 증가" 설정에 맞춰 스스로 바뀐다.
    /// 나머지 테마는 흰 글자가 애플 기준(작은 글자 4.5:1)을 넘게, 흰색과의 명암비가 4.6 이상인 색만 쓴다.
    /// 처음 고른 색은 가장 옅은 쪽이 3.5~4.3이라(독립 리뷰, 2026-12-22) 색조·채도는 두고 밝기만 조금 낮췄다.
    var colors: [Color] {
        switch self {
        case .reel: [ReelBrand.accent, ReelBrand.accent]
        case .dusk: [Self.rgb(0xDA3718), Self.rgb(0xD6336C)]
        case .ocean: [Self.rgb(0x0C7BB8), Self.rgb(0x1C4FD8)]
        case .forest: [Self.rgb(0x1C845D), Self.rgb(0x0E6B73)]
        case .berry: [Self.rgb(0xA543E7), Self.rgb(0xD52F81)]
        case .mono: [Self.dynamic(0x6B6B70, dark: 0x636366), Self.dynamic(0x1F1F22, dark: 0x3A3A3C)]
        }
    }

    var gradient: LinearGradient { LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom) }

    /// 강조 글자와 작은 표시(알림 점, 아이콘)의 색. 기본은 iOS 파랑이다. 나머지는 작은 글자에도 쓰여서, 이 테마의 바탕과 명암비가 4.5 이상이 되게
    /// 밝은 화면은 조금 짙은 색, 어두운 화면은 조금 밝은 색을 따로 둔다.
    var accent: Color {
        switch self {
        case .reel: ReelBrand.accent
        case .dusk: Self.dynamic(0xD23517, dark: 0xEA5A3F)
        case .ocean: Self.dynamic(0x0C76B1, dark: 0x0E8FD6)
        case .forest: Self.dynamic(0x1B7F5A, dark: 0x1F9468)
        case .berry: Self.dynamic(0x9F37E5, dark: 0xAE55E9)
        // `.primary`로 두면 유리 위의 작은 점이 흐린 회색으로 옅어진다(2026-12-22 시뮬레이터에서 확인).
        case .mono: Self.dynamic(0x1C1C1E, dark: 0xF2F2F7)
        }
    }

    /// 흰 글자를 얹는 색 유리 단추의 색. 흑백 테마는 어두운 화면에서도 흰 글자가 읽히게 짙은 회색이다.
    var tint: Color { self == .mono ? Self.dynamic(0x2C2C2E, dark: 0x48484A) : colors[0] }

    /// 대화 바탕. 기본은 앱 바탕 그대로이고, 나머지는 테마 색을 아주 옅게 깐다.
    var background: Color {
        switch self {
        case .reel: ReelBrand.background
        case .dusk: Self.dynamic(0xFFF6F2, dark: 0x1C1210)
        case .ocean: Self.dynamic(0xF2F8FD, dark: 0x0B1520)
        case .forest: Self.dynamic(0xF1F8F4, dark: 0x0B1712)
        case .berry: Self.dynamic(0xFBF3FA, dark: 0x1A101A)
        case .mono: Self.dynamic(0xF4F4F5, dark: 0x000000)
        }
    }

    /// 보낸 말풍선 그러데이션이 걸치는 좌표 공간(방 화면)의 이름
    static let space = "reel-chat-room"

    private static func rgb(_ hex: UInt32) -> Color { Color(uiColor: color(hex)) }

    private static func dynamic(_ light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? color(dark) : color(light) })
    }

    private static func color(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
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
        $0.userInterfaceStyle == .dark ? UIColor(red: 168 / 255, green: 171 / 255, blue: 176 / 255, alpha: 1) : UIColor(red: 105 / 255, green: 110 / 255, blue: 118 / 255, alpha: 1)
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
    @Environment(\.colorScheme) private var scheme

    /// 받은 말의 색. 흰 바탕에서 (239, 241, 245)가 되는 옅은 푸른 회색이다(사용자가 보낸 인스타그램 DM 화면에서 잰 색).
    /// 비치는 색이라 테마 바탕 위에서는 그 바탕에 맞게 물든다. 어두운 화면에서는 검은 바탕과 갈리게 조금 밝힌다(0.08이면 가장자리가 거의 안 보였다).
    static func received(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .white.opacity(0.15) : Color(red: 95 / 255, green: 115 / 255, blue: 155 / 255).opacity(0.1)
    }

    func body(content: Content) -> some View {
        content
            .foregroundStyle(isMine ? .white : Color.chatInk)
            .background(alignment: .topLeading) {
                if !isMine {
                    Self.received(scheme)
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

/// 채팅 테마 고르기 (방 정보 → 테마). 누르는 즉시 바뀌고, 위의 미리보기와 시트 뒤의 방이 함께 바뀐다.
struct ChatThemePicker: View {
    @Binding var theme: ChatTheme
    /// 스크롤하지 않고 다 보이는 데 필요한 높이(위의 제목 막대 포함). 시트가 높이를 맞추는 데 쓴다.
    var onHeight: (CGFloat) -> Void = { _ in }
    @State private var bar: CGFloat = 0
    @State private var content: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                ChatThemePreview(theme: theme)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 20) {
                    ForEach(ChatTheme.allCases) { item in swatch(item) }
                }
                Text(tr("테마는 이 휴대폰에서만 바뀌어요."))
                    .font(.footnote)
                    .foregroundStyle(Color.chatQuiet)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in
                content = new
                onHeight(bar + content)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { new in
            bar = new
            onHeight(bar + content)
        }
        .navigationTitle(tr("테마"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func swatch(_ item: ChatTheme) -> some View {
        let isOn = item == theme
        return Button {
            guard !isOn else { return }
            Haptic.select()
            withAnimation(.smooth(duration: 0.3)) { theme = item }
        } label: {
            VStack(spacing: 8) {
                Circle()
                    .fill(item.gradient)
                    .frame(width: 58, height: 58)
                    .padding(4)
                    .overlay {
                        Circle().strokeBorder(isOn ? AnyShapeStyle(item.gradient) : AnyShapeStyle(Color.primary.opacity(0.1)), lineWidth: isOn ? 3 : 1)
                    }
                // 시트의 유리 뒤로 말풍선 색이 비쳐도 이름이 물들지 않게 고정된 색을 쓴다.
                Text(item.name)
                    .font(.footnote.weight(isOn ? .semibold : .regular))
                    .foregroundStyle(isOn ? Color.chatInk : Color.chatQuiet)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(TapStyle(hasHaptic: false))
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// 테마 미리보기: 받은 말 하나와 보낸 말 둘을 테마 바탕 위에 보여 준다.
private struct ChatThemePreview: View {
    let theme: ChatTheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        VStack(spacing: 3) {
            ChatBubble(text: tr("이번 주 토요일 어때요?"), isMine: false, theme: theme)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 9)
            ChatBubble(text: tr("좋아요!"), isMine: true, joinsBelow: true, theme: theme)
                .frame(maxWidth: .infinity, alignment: .trailing)
            ChatBubble(text: tr("저녁에 만나요"), isMine: true, joinsAbove: true, theme: theme)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(18)
        .background(theme.background, in: shape)
        .overlay { shape.strokeBorder(Color.primary.opacity(0.08)) }
        .accessibilityHidden(true)
    }
}
