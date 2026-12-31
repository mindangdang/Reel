import SwiftUI

// 서버와 이어진 화면들의 새 느낌. 화면의 짜임과 기능(저장 도구, 이름표, 되묻기)은 그대로 두고 색, 칸, 큰 글자만 시연 화면과 같은 것을 쓴다.
// 쓰는 법: 화면은 FormationScreen(tone:)으로 감싸고, 칸은 formationCard, 화면 맨 위의 큰 낱말은 ServerHead로 그린다.

/// 화면의 색을 따라가는 색. 뷰마다 환경값을 읽지 않아도 되고, 새 느낌이 아닌 화면에서는 예전 색이 나온다.
struct VibeStyle: ShapeStyle {
    enum Part { case ink, deep, well, faint, soft }
    let part: Part

    func resolve(in environment: EnvironmentValues) -> Color {
        guard let tone = environment.vibe else {
            return switch part {
            case .ink: ReelBrand.accent
            case .deep: .white
            case .well: Color.primary.opacity(0.05)
            case .faint: Color.primary.opacity(0.07)
            case .soft: .secondary
            }
        }
        return switch part {
        case .ink: tone.ink
        case .deep: tone.deep
        case .well: tone.well
        case .faint: tone.ink.opacity(0.16)
        case .soft: .white.opacity(0.86)
        }
    }
}

extension ShapeStyle where Self == VibeStyle {
    /// 큰 글자와 켜진 표시
    static var vibeInk: VibeStyle { VibeStyle(part: .ink) }
    /// 밝게 찬 칸 위의 글자
    static var vibeDeep: VibeStyle { VibeStyle(part: .deep) }
    /// 바탕보다 한 단계 짙은 칸
    static var vibeWell: VibeStyle { VibeStyle(part: .well) }
    /// 칸 위에 얹는 옅은 자리(동그란 기호, 꺼진 칩)
    static var vibeFaint: VibeStyle { VibeStyle(part: .faint) }
    /// 곁에 적는 설명 글. `.secondary`는 색 바탕 위에서 너무 흐려서 쓰지 않는다.
    static var vibeSoft: VibeStyle { VibeStyle(part: .soft) }
}

/// 화면 하나를 새 느낌으로 물들인다: 색 바탕, 흰 글자, 위 막대는 투명하게.
struct ServerGround: ViewModifier {
    let tone: Tone
    /// 넘기는 손가락을 따라 이미 조금씩 바뀌는 색이면 여기서 또 늦추지 않는다.
    var isLive = false

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .scrollIndicators(.hidden)
            .background { Ground(tone: tone, seconds: isLive ? 0 : 0.6).ignoresSafeArea() }
            .foregroundStyle(.white, .white.opacity(0.9), .white.opacity(0.72))
            .labeledContentStyle(VibeLabeled())
            .tint(tone.ink)
            .environment(\.vibe, tone)
            .animation(isLive ? nil : Ground.turn, value: tone)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .preferredColorScheme(.dark)
    }
}

/// 서버 화면의 뼈대: 색 바탕 위를 칸들이 지나간다.
struct FormationScreen<Content: View>: View {
    var tone: Tone = .blue
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(spacing: 10) { content }
                .frame(maxWidth: 520)
                .padding(.horizontal, VibePageMetrics.edge)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .modifier(ServerGround(tone: tone))
    }
}

func formationCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    content()
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.vibeWell, in: RoundedRectangle(cornerRadius: VibePageMetrics.corner, style: .continuous))
}

/// 화면 맨 위: 지금 어떤 상태인지를 한 낱말로 크게, 그 아래에 뜻을 한두 줄로.
struct ServerHead: View {
    let word: String
    var title = ""
    var detail = ""
    var height: CGFloat = 116
    /// 남이 답하기를 기다리는 중인지. 글자가 천천히 숨 쉰다.
    var isWaiting = false

    var body: some View {
        VStack(spacing: 0) {
            WordBanner(word: word, height: height, isWaiting: isWaiting).accessibilityHidden(true)
            if !title.isEmpty { Text(title).font(.title3.weight(.bold)).padding(.top, 14).accessibilityAddTraits(.isHeader) }
            if !detail.isEmpty { Text(detail).font(.subheadline.weight(.medium)).padding(.top, title.isEmpty ? 14 : 4) }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 10)
    }
}

/// 목록의 한 칸: 큰 낱말이 너비를 채우고, 그 아래에 얼굴과 설명이 선다. 내가 할 일이 있으면 칸이 밝게 찬다.
struct ServerCard<Face: View>: View {
    let word: String
    var title = ""
    var detail = ""
    var pill = ""
    var isLit = false
    var isWaiting = false
    @ViewBuilder var face: Face
    @Environment(\.vibe) private var vibe
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let tone = vibe ?? .blue, text = isLit ? tone.deep : .white, shape = RoundedRectangle(cornerRadius: VibePageMetrics.corner, style: .continuous)
        VStack(alignment: .leading, spacing: 14) {
            WordBanner(word: word, height: typeSize.isAccessibilitySize ? 60 : 78, isWaiting: isWaiting)
                .environment(\.vibe, isLit ? tone.flipped : tone)
                .accessibilityHidden(true)
            HStack(spacing: 12) {
                face
                VStack(alignment: .leading, spacing: 2) {
                    if !title.isEmpty { Text(title).font(.headline) }
                    if !detail.isEmpty { Text(detail).font(.subheadline.weight(.medium)).foregroundStyle(text.opacity(0.88)) }
                    if !pill.isEmpty { Text(pill).font(.footnote.weight(.semibold)).foregroundStyle(text.opacity(0.88)) }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                TileMark(symbol: "chevron.right", isLit: isLit)
            }
        }
        .foregroundStyle(text)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isLit ? tone.ink : tone.well, in: shape)
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }
}

extension ServerCard where Face == EmptyView {
    init(word: String, title: String = "", detail: String = "", pill: String = "", isLit: Bool = false, isWaiting: Bool = false) {
        self.init(word: word, title: title, detail: detail, pill: pill, isLit: isLit, isWaiting: isWaiting) { EmptyView() }
    }
}

/// 약속 한 장: 언제가 화면 너비를 채우고, 그 아래로 할 것, 동네, 만날 팀이 같은 큰 글자로 선다. 정확한 시각과 이름은 아래 칸에 글로 적혀 있어서 읽어 주기에서는 숨긴다.
struct ServerPoster: View {
    let when: Date
    let words: [String]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            WordBanner(word: when.bigWhen, height: 90).padding(.bottom, 6).accessibilityHidden(true)
        } else {
            let items = words.enumerated().map { PlanWords.Item(id: "\($0.offset)", word: $0.element, says: $0.element) }
            VStack(spacing: 11) {
                WordBanner(word: when.bigWhen, height: 104)
                PlanWords(items: items).frame(height: PlanWords.height(of: items))
            }
            .padding(.bottom, 10)
            .accessibilityHidden(true)
        }
    }

    /// 서버가 준 이름들을 큰 글자로. 앱이 모르는 활동은 온 그대로 쓴다.
    static func words(activities: [String], region: String) -> [String] {
        activities.prefix(3).map { MeetActivity(server: $0).bigWord } + [region == "어디서나" ? bigLabel("어디든") : Districts.short(region)]
    }
}

/// 비어 있거나 읽지 못한 화면: 무슨 일인지와 할 일만 적는다. 회색 그림은 두지 않는다.
struct ServerNotice<Name: View, Detail: View, Actions: View>: View {
    private let name: Name, detail: Detail, actions: Actions

    init(@ViewBuilder label: () -> Name, @ViewBuilder description: () -> Detail = { EmptyView() }, @ViewBuilder actions: () -> Actions = { EmptyView() }) {
        (name, detail, self.actions) = (label(), description(), actions())
    }

    var body: some View {
        VStack(spacing: 6) {
            name.labelStyle(.titleOnly).font(.title3.weight(.bold)).foregroundStyle(.primary)
            detail.font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            actions.padding(.top, 12)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
        .padding(.horizontal, 12)
    }
}

extension ServerNotice where Name == Label<Text, Image>, Detail == EmptyView, Actions == EmptyView {
    init(_ title: String, systemImage: String) { self.init(label: { Label(title, systemImage: systemImage) }) }
}

/// 칸 안의 단추. 그 화면에서 할 일 하나만 밝게 채우고(main), 나머지는 옅은 판 위에 둔다(side). 줄 끝에 붙는 작은 것은 small이다.
struct ServerAction: View {
    enum Kind { case main, side, small }
    let title: String
    var kind = Kind.side
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(kind == .small ? .subheadline.weight(.semibold) : .headline)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .foregroundStyle(kind == .main ? AnyShapeStyle(.vibeDeep) : AnyShapeStyle(.white))
                .padding(.horizontal, kind == .small ? 16 : 14)
                .padding(.vertical, 8)
                .frame(maxWidth: kind == .small ? nil : .infinity, minHeight: kind == .small ? 44 : 52)
                .background(kind == .main ? AnyShapeStyle(.vibeInk) : AnyShapeStyle(.vibeFaint), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(TapStyle(scale: 0.98, bounce: 0))
        .opacity(isEnabled ? 1 : 0.5)
    }
}

/// 시작·끝처럼 날짜와 시각을 고르는 한 줄. 기본 줄은 날짜가 "2027. 1.…"처럼 잘려서, 이름을 왼쪽에 두고 고르는 칸은 제 크기대로 둔다.
struct ServerWhen: View {
    let title: String
    @Binding var date: Date
    let range: PartialRangeFrom<Date>
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        // 아주 큰 글씨에서는 한 줄에 다 들어가지 않는다. 제 크기를 지키는 칸이라 나란히 두면 화면 밖으로 밀려난다.
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Text(title).font(.body.weight(.medium)).accessibilityHidden(true)
            if !size.isAccessibilitySize { Spacer(minLength: 0) }
            DatePicker(title, selection: $date, in: range, displayedComponents: .date).labelsHidden().fixedSize()
            DatePicker(title, selection: $date, in: range, displayedComponents: .hourAndMinute).labelsHidden().fixedSize()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: 44)
    }
}

/// 옆으로 나란히 두되, 글씨가 커서 들어가지 않으면 위아래로 쌓는다.
struct BesideOrBelow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { content }
            VStack(alignment: .leading, spacing: 6) { content }
        }
    }
}

/// 글을 적는 칸. 기본 안내 글은 색 바탕 위에서 거의 안 보여서 색을 따로 준다.
struct ServerInput: View {
    private let title: String
    @Binding private var text: String
    private let axis: Axis
    @Environment(\.vibe) private var vibe

    init(_ title: String, text: Binding<String>, axis: Axis = .horizontal) {
        self.title = title
        _text = text
        self.axis = axis
    }

    var body: some View {
        TextField(title, text: $text, prompt: vibe == nil ? nil : Text(title).foregroundStyle(.white.opacity(0.72)), axis: axis)
    }
}

/// 칸 안에서 다음 화면으로 가는 한 줄
struct ServerRow: View {
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.body.weight(.semibold)).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.vibeSoft).accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .background(.vibeFaint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// 다시 시도처럼 곁에 두는 작은 알약 단추
struct ServerPill: ButtonStyle {
    @Environment(\.vibe) private var vibe
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .frame(minHeight: 44)
            .contentShape(Capsule())
            .modifier(PillGlass(fill: (vibe ?? .blue).plate))
            .opacity(isEnabled ? configuration.isPressed ? 0.8 : 1 : 0.5)
    }
}

extension View {
    /// 켜고 끄는 단추의 색. 흰 손잡이가 보이도록 글자색이 아니라 판 색을 쓴다.
    func serverTint() -> some View { modifier(ServerTint()) }

    /// 글을 적는 칸
    func serverField() -> some View {
        padding(.horizontal, 16)
            .padding(.vertical, 13)
            .background(.vibeFaint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    /// 누르면 다음 화면으로 가는 칸
    func serverTile() -> some View {
        padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.vibeWell, in: RoundedRectangle(cornerRadius: VibePageMetrics.corner, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: VibePageMetrics.corner, style: .continuous))
    }
}

private struct ServerTint: ViewModifier {
    @Environment(\.vibe) private var vibe
    func body(content: Content) -> some View { content.tint(vibe?.plate ?? ReelBrand.accent) }
}
