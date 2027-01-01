import SwiftUI

// 상대 팀을 보여 주는 카드 그림들과, 매칭된 뒤의 화면들.
// 상대 팀 두 사람의 사진은 카드 바탕에 크게 깔린다(2026-12-20 밤 사용자). 서버가 사진을 주지 않으면 그 자리에 사람 그림이 놓인다.
// 앱이 후보 세 팀을 찾아 주고 두 사람이 투표하던 화면들은 2026-12-25 새 기획(직접 둘러보고 신청)에서 없앴다.

/// 넘긴 정도를 읽는다 (iOS 18부터). 카드 한 장의 너비나 높이(`step`)를 1로 센다.
struct PageReader: ViewModifier {
    @Binding var page: CGFloat
    let step: CGFloat
    var axis = Axis.horizontal

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { geometry in
                let moved = axis == .horizontal ? geometry.contentOffset.x + geometry.contentInsets.leading : geometry.contentOffset.y + geometry.contentInsets.top
                return (moved / max(step, 1) * 100).rounded() / 100
            } action: { _, value in
                page = value
            }
        } else {
            content
        }
    }
}

/// 상대 팀을 프로필 카드 한 장으로 옮긴다.
@MainActor
enum CandidateArt {
    /// 구워 둔 카드 바탕(두 사람의 사진을 이은 그림). 화면을 다시 그릴 때마다 굽지 않게 한다.
    private static var collages: [String: UIImage] = [:]

    /// 두 사람의 사진을 이어 붙인 카드 바탕. 사진이 나중에 도착하면 새로 굽는다.
    private static func collage(for team: CandidateTeam, isKept: Bool) -> UIImage? {
        guard isKept else { return render(TeamCollage(photos: team.members.map(\.photo)), isOpaque: true) }
        let key = team.id + team.members.map { $0.photo.map { "\(ObjectIdentifier($0).hashValue)" } ?? "-" }.joined(separator: ",")
        if let done = collages[key] { return done }
        let image = render(TeamCollage(photos: team.members.map(\.photo)), isOpaque: true)
        collages[key] = image
        return image
    }

    /// 뒷면에는 그 팀이 올린 약속(언제, 하고 싶은 것, 동네)과 두 사람의 소개를 적는다.
    /// `isKept`가 거짓이면 이은 사진을 따로 간직하지 않는다: 서버가 사진을 거두면 앱에도 남지 않아야 한다.
    static func info(for team: CandidateTeam, isKept: Bool = true) -> ProfileCardInfo {
        var notes: [CardNote] = []
        if let when = team.plan?.whenText { notes.append(CardNote(label: tr("언제"), text: when)) } else if !team.days.isEmpty { notes.append(CardNote(label: tr("되는 날"), text: dayList(team.days))) }
        if !team.activities.isEmpty { notes.append(CardNote(label: tr("하고 싶은 것"), text: team.activities.dotted())) }
        if !team.area.isEmpty { notes.append(CardNote(label: tr("동네"), text: Districts.shown(team.area))) }
        for person in team.members {
            let about = ([person.bio] + [person.tags.prefix(3).dotted()]).filter { !$0.isEmpty }.joined(separator: " — ")
            // AI로 만든 사진이면 누구의 사진인지까지 알린다. 앞면에는 "AI로 생성된 프로필" 표시가 붙는다.
            let label = [person.name] + (person.age > 0 ? [tr("만 \(person.age)세")] : []) + (person.isAIPhoto ? [tr("AI 사진")] : person.hasOtherAIPhoto ? [tr("AI 포함")] : [])
            notes.append(CardNote(label: label.joined(separator: " · "), text: about.isEmpty ? person.name : about))
        }
        let reason = team.reason ?? ""
        let people = team.members.map { $0.age > 0 ? "\($0.name) \($0.age)" : $0.name }.dotted()
        // 팀 이름이 따로 없어 두 사람의 이름을 그대로 쓰는 팀이면, 이름을 두 번 적지 않고 나이만 적는다.
        let isNamedByPeople = team.name == team.members.map(\.name).joined(separator: " · ")
        return ProfileCardInfo(
            // 두 사람의 사진이 카드 전체에 바탕으로 깔린다 (2026-12-20 밤 사용자: 사진이 크게 보이게, 배경에 자연스럽게).
            photo: collage(for: team, isKept: isKept),
            name: team.name,
            // 팀 이름 아래 한 줄에는 두 사람의 이름과 나이만 적는다. 겹치는 날과 동네는 뒷면에 있다 (같은 날 사용자: 겹치는 날 제거).
            detail: isNamedByPeople ? team.members.filter { $0.age > 0 }.map { tr("만 \($0.age)세") }.dotted() : people,
            // 앞면에는 팀 소개, 뒷면의 큰 글에는 "왜 잘 맞는지"(없으면 팀 소개)
            bio: team.intro,
            tags: [],
            facts: [],
            // 뒷면 머리줄에는 두 사람의 이름과 나이를 적는다.
            photoIsAI: team.members.contains(where: \.isAIPhoto),
            teammate: people,
            badge: team.members.contains(where: \.hasOtherAIPhoto) ? tr("AI 포함") : nil,
            notes: notes,
            backLine: reason.isEmpty ? nil : reason
        )
    }

    /// 매칭된 상대 팀의 한 사람을 소개하는 카드. 가입할 때 만든 내 프로필 카드와 같은 모양이다.
    static func info(for person: MatchPerson, in team: CandidateTeam) -> ProfileCardInfo {
        ProfileCardInfo(
            photo: person.photo,
            name: person.name,
            detail: ([tr("만 \(person.age)세")] + (team.area.isEmpty ? [] : [Districts.shown(team.area)])).dotted(),
            bio: person.bio,
            tags: person.tags,
            facts: [],
            photoIsAI: person.isAIPhoto,
            teammate: tr("\(team.name) 팀")
        )
    }

    private static func render(_ view: some View, isOpaque: Bool) -> UIImage? {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        renderer.isOpaque = isOpaque
        return renderer.uiImage
    }
}

/// 여러 날을 한 줄로 적는다. 하루면 "12월 26일 토요일", 세 날까지는 모두("12월 28일 (월), 29일 (화), 1월 4일 (월)"),
/// 그보다 많으면 "12월 24일 (목) 외 3일".
func dayList(_ days: [Date]) -> String {
    let days = days.sorted(), calendar = Calendar.current
    guard let first = days.first else { return "" }
    if days.count == 1 { return first.formatted(.inApp.month().day().weekday(.wide)) }
    let texts = days.enumerated().map { index, day in
        let short = day.formatted(.inApp.day().weekday(.abbreviated))
        // 앞 날과 같은 달은 다시 적지 않는다. "29일"처럼 날만 적어도 날짜인 줄 아는 말에서만 그렇게 한다.
        let skipsMonth = index > 0 && calendar.isDate(day, equalTo: days[index - 1], toGranularity: .month) && (short.contains("일 ") || short.contains("日"))
        return skipsMonth ? short : day.formatted(.inApp.month().day().weekday(.abbreviated))
    }
    // 하루 한가운데에서 줄이 바뀌지 않게("29일"과 "(화)"가 떨어지지 않게) 날짜 안의 빈칸은 줄바꿈 없는 빈칸으로 둔다.
        .map { $0.replacingOccurrences(of: " ", with: "\u{00A0}") }
    if texts.count > 3 { return tr("\(texts[0]) 외 \(texts.count - 1)일") }
    // 영어처럼 날짜 안에 쉼표가 있으면 가운뎃점으로 나눈다.
    return texts[0].contains(",") ? texts.dotted() : texts.joined(separator: ", ")
}

/// 옆으로 넘겨 보는 카드가 몇 번째인지. 지금 보는 것은 길고 진하고, 내가 답할 것(marked)은 강조색이다. 신청 현황 창이 쓴다.
struct PageDots: View {
    let ids: [String]
    let shown: String?
    var marked: Set<String> = []
    @Environment(\.vibe) private var vibe

    var body: some View {
        HStack(spacing: 7) {
            ForEach(ids, id: \.self) { id in
                Capsule()
                    .fill(marked.contains(id) ? AnyShapeStyle(vibe?.ink ?? ReelBrand.accent) : AnyShapeStyle(Color.primary.opacity(id == shown ? vibe == nil ? 0.55 : 0.9 : vibe == nil ? 0.18 : 0.32)))
                    .frame(width: id == shown ? 18 : 7, height: 7)
            }
        }
        .animation(.rState, value: shown)
        .animation(.rState, value: marked)
        .accessibilityHidden(true)
    }
}

/// 두 사람의 사진을 한 장으로 이은 그림(300×420). 후보 팀 카드의 바탕이다.
/// 왼쪽 절반에 한 사람, 오른쪽 절반에 한 사람. 가운데에서는 선으로 자르지 않고 두 사진이 서로 스며들게 이어 붙인다.
/// 사진이 없는 사람의 자리에는 어두운 바탕에 사람 그림을 둔다. 한 사람뿐이면 그 사진이 카드를 다 채운다.
struct TeamCollage: View {
    let photos: [UIImage?]

    var body: some View {
        ZStack {
            if photos.count < 2 {
                half(photos.first ?? nil, width: 300)
            } else {
                half(photos[1], width: 172)
                    .frame(width: 300, alignment: .trailing)
                half(photos[0], width: 172)
                    .frame(width: 300, alignment: .leading)
                    // 왼쪽 사진은 가운데(128~172pt)에서 서서히 사라져 오른쪽 사진과 섞인다.
                    .mask {
                        LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 128.0 / 300),
                                               .init(color: .black.opacity(0.5), location: 150.0 / 300), .init(color: .clear, location: 172.0 / 300)],
                                       startPoint: .leading, endPoint: .trailing)
                    }
            }
        }
        .frame(width: 300, height: 420)
        .clipped()
    }

    @ViewBuilder
    private func half(_ photo: UIImage?, width: CGFloat) -> some View {
        if let photo {
            Color.clear.overlay { Image(uiImage: photo).resizable().scaledToFill() }
                .frame(width: width, height: 420)
                .clipped()
        } else {
            ZStack {
                LinearGradient(colors: [Color(white: 0.3), Color(white: 0.2)], startPoint: .top, endPoint: .bottom)
                Image(systemName: "person.fill")
                    .font(.system(size: 120))
                    .foregroundStyle(Color(white: 0.42))
                    .offset(y: -18)
            }
            .frame(width: width, height: 420)
            .clipped()
        }
    }
}

/// 팀 카드의 앞면을 작게 줄인 그림: 두 사람의 사진이 가득 깔리고 아래에 팀 이름이 놓인다.
/// 답을 기다리는 화면과 매칭된 화면에서 쓴다. 너비만 정해 주면 나머지는 비율대로 줄어든다.
struct TeamCardFace: View {
    let photos: [UIImage?]
    let title: String
    var caption = ""

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottomLeading) {
                TeamCollage(photos: photos)
                LinearGradient(stops: [.init(color: .black.opacity(0.22), location: 0), .init(color: .black.opacity(0), location: 0.22),
                                       .init(color: .black.opacity(0), location: 0.5), .init(color: .black.opacity(0.72), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                Image("ReelLogoWhite").resizable().scaledToFit().frame(height: 30)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 46, weight: .black))
                        .tracking(-1)
                        .lineLimit(2)
                        .minimumScaleFactor(0.5)
                    if !caption.isEmpty {
                        Text(caption).font(.system(size: 21, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7).opacity(0.86)
                    }
                }
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.25), radius: 8, y: 1)
                .padding(22)
            }
            .frame(width: 300, height: 420)
            .scaleEffect(proxy.size.width / 300, anchor: .topLeading)
        }
        .aspectRatio(300.0 / 420, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1) }
        .accessibilityHidden(true)
    }
}

/// 카드의 뒷면을 작게 줄인 그림: 까만 면에 흰 로고만 있다.
struct TeamCardCover: View {
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color(white: 0.045)
                Image("ReelLogoWhite").resizable().scaledToFit().frame(width: proxy.size.width * 0.44)
            }
        }
        .aspectRatio(300.0 / 420, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 1) }
        .accessibilityHidden(true)
    }
}

/// 세로축으로 뒤집히는 카드 한 장. 각도가 90도를 넘는 순간 뒷면이 앞면으로 바뀐다.
struct FlipCard<Front: View, Back: View>: View, Animatable {
    /// 0이면 뒷면, 180이면 앞면
    var angle: Double
    let front: Front
    let back: Back

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    var body: some View {
        ZStack {
            back.opacity(angle < 90 ? 1 : 0)
            front.scaleEffect(x: -1).opacity(angle < 90 ? 0 : 1)
        }
        .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.35)
    }
}

// MARK: - 매칭됨

/// 네 사람이 다 모였다. 통과된 확정 화면(2026-12-30)의 모습 그대로: 양옆에 만나는 때가 큰 글자로 서고 그 사이에 네 사람의 사진이 있다.
/// 사람을 누르면 그 높이의 사진과 글자가 함께 늘어나고 화면이 그 사람의 색으로 물든다.
struct MatchedView: View {
    let me: User
    let mate: User?
    let other: CandidateTeam
    /// 언제 어디서 만나는지. 매칭되면 약속이 이미 정해져 있다.
    let plan: MeetPlan
    /// 채팅방이 벌써 열렸는지. 만나기 6시간 안쪽에 매칭되면 처음부터 열려 있다.
    let isOpen: Bool
    let onEnter: () -> Void
    @State private var chosen: Int?
    /// 상대 팀의 두 사람을 만나 보는 중. 두 사람의 카드를 모두 봐야 방으로 갈 수 있다 (2026-12-20 밤 사용자 결정).
    @State private var isMeeting = false
    @Environment(\.vibe) private var vibe

    private var people: [FourPoster.Person] {
        other.members.map { .init(id: $0.id, name: $0.name, age: $0.age, line: $0.bio, photo: $0.photo, isAI: $0.isAIPhoto) }
            + [me, mate].compactMap(\.self).map { .init(id: "우리-" + $0.id, name: $0.name, age: $0.age, line: $0.bio, photo: $0.photo, isAI: $0.photoIsAI) }
    }
    private var tone: Tone { chosen.map { FourPoster.tones[$0 % FourPoster.tones.count] } ?? .blue }

    var body: some View {
        if isMeeting {
            MeetMembersView(team: other, isOpen: isOpen, onDone: onEnter)
        } else {
            celebration.transition(.opacity)
        }
    }

    private var celebration: some View {
        TeamPage(title: tr("매칭됐어요!"), subtitle: isOpen ? tr("두 사람의 프로필을 다 보면 채팅이 열려요.") : tr("채팅방은 만나기 6시간 전에 열려요.")) {
            FourPoster(people: people, left: plan.date.bigDay, right: plan.date.bigWhen, chosen: $chosen).frame(minHeight: 380, maxHeight: .infinity)
        } footer: {
            OnboardingPrimaryButton(title: tr("\(other.name) 팀 알아보기")) { withAnimation(.smooth(duration: 0.4)) { isMeeting = true } }
        }
        .background { Ground(tone: tone).ignoresSafeArea() }
        .environment(\.vibe, tone)
        .animation(Ground.turn, value: tone)
        .task {
            guard (try? await Task.sleep(for: .seconds(0.75))) != nil else { return }
            Haptic.success()
        }
    }
}

// MARK: - 상대 팀 만나 보기

/// 매칭된 뒤, 방에 들어가기 전에 상대 팀의 두 사람을 만나 본다. 한 사람에 프로필 카드 한 장.
/// 카드는 옆으로 밀어 자유롭게 오가며 본다(후보 카드와 같은 넘기기). 두 사람을 모두 봐야 "채팅 시작하기"가 나오고,
/// 그 전에는 아직 안 본 사람에게 데려다주는 "다음 사람 보기"가 있다 (2026-12-20 밤 사용자 결정: 무조건 카드를 본 다음에 채팅으로,
/// 같은 날: "스와이프로 그냥 자유롭게 두 프로필 왔다 갔다 하면서 볼 수 있게").
struct MeetMembersView: View {
    let team: CandidateTeam
    /// 다 보면 채팅방으로 가는지. 아직 열리지 않았으면 약속 화면으로 간다.
    let isOpen: Bool
    let onDone: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 지금 가운데 있는 사람
    @State private var shown: String?
    /// 한 번이라도 가운데에 와서 본 사람
    @State private var seen: Set<String> = []
    /// "다음 사람 보기"로 카드가 옮겨 가는 중. 그동안 단추를 한 번 더 눌러도 채팅으로 넘어가지 않는다.
    @State private var isMoving = false

    private var current: MatchPerson? { team.members.first { $0.id == shown } ?? team.members.first }
    /// 아직 못 본 사람. 지금 가운데 있는 사람은 본 것으로 친다.
    private var unseen: MatchPerson? { team.members.first { !seen.contains($0.id) && $0.id != current?.id } }

    private var tone: Tone { FourPoster.tones[(team.members.firstIndex { $0.id == current?.id } ?? 0) % FourPoster.tones.count] }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 14) {
                VibeHeader(title: tr("\(current?.name ?? "") 님이에요"), caption: team.members.count < 2 ? "" : isOpen ? tr("옆으로 넘겨 두 사람을 모두 보면\n채팅이 열려요.") : tr("옆으로 넘겨 두 사람을 모두 만나 보세요."), minHeight: 58, side: 16)
                    .padding(.top, 8)
                GeometryReader { room in
                    MemberCards(team: team, width: room.size.width, cardHeight: max(250, room.size.height), under: Self.under, shown: $shown)
                }
                // 단추는 사진 위에 뜬 투명한 유리다. 넘기는 동안 두 사람의 사진이 유리 뒤로 비쳐 지나간다
                // (2027-01-01 사용자: 밝게 꽉 찬 단추를 두고 "이것도 별로야 버튼 좀 더 리퀴드 글래스 느낌으로").
                .overlay(alignment: .bottom) { button.padding(.horizontal, MemberCards.side + 12).padding(.bottom, 12) }
                .padding(.bottom, VibePageMetrics.edge)
            }
            .frame(width: proxy.size.width, height: proxy.size.height + proxy.safeAreaInsets.bottom, alignment: .top)
        }
        .onAppear { if shown == nil { shown = team.members.first?.id } }
        .onChange(of: shown, initial: true) { _, id in if let id { seen.insert(id) } }
        .background { Ground(tone: tone).ignoresSafeArea() }
        .environment(\.vibe, tone)
        .animation(Ground.turn, value: tone)
    }

    /// 카드의 아래에서 단추에 덮이는 높이
    private static let under: CGFloat = 56 + 12 + 14

    private var button: some View {
        VibePill(button: VibeButton(title: unseen != nil ? tr("다음 사람 보기") : isOpen ? tr("채팅 시작하기") : tr("우리 약속 보기"), action: next), isGlass: true)
            .animation(.smooth(duration: 0.3), value: unseen == nil)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private func next() {
        guard !isMoving else { return }
        guard let unseen else { return onDone() }
        Haptic.light()
        isMoving = true
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.45)) { shown = unseen.id }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.5))
            isMoving = false
        }
    }
}

/// 상대 팀 사람들의 프로필 카드. 한 사람에 한 장이고 옆으로 밀어 오가며 본다. 톡 누르면 뒤집힌다.
/// 방에 들어가기 전의 소개(MeetMembersView)와 방의 "프로필 보기"(MemberCardsSheet)가 함께 쓴다.
struct MemberCards: View {
    let team: CandidateTeam
    /// 카드가 놓이는 자리의 너비
    let width: CGFloat
    let cardHeight: CGFloat
    /// 카드 아래쪽에서 떠 있는 단추에 덮이는 높이. 있으면 사진이 카드를 꽉 채우고 이름과 소개가 그 위에 앉는다.
    var under: CGFloat = 0
    /// 옆 사람의 카드가 살짝 보이게 비우는 폭. 사람이 더 있다는 것은 이것으로 안다
    /// (2027-01-01 사용자: 카드 아래의 점을 두고 "저 인디케이터 별로").
    static let side: CGFloat = 27
    /// 돌면서 나타나는 카드. 처음에 가운데 서는 사람이고, 없으면 첫 사람이다.
    var first: String?
    /// 지금 가운데 있는 사람
    @Binding var shown: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 옆으로 넘긴 정도 (0: 첫 사람, 1: 둘째 사람). 넘기는 중에는 소수다.
    @State private var page: CGFloat = 0

    @Environment(\.vibe) private var vibe
    /// 카드끼리 겹치는 폭 (후보 카드와 같다). 새 느낌의 포스터는 겹치지 않고 조금 떨어져 선다.
    private var overlap: CGFloat { vibe == nil ? 46 : -9 }
    private var cardWidth: CGFloat { vibe == nil ? (cardHeight * 320 / 430).rounded() : width - 2 * (team.members.count > 1 ? Self.side : VibePageMetrics.edge) }

    var body: some View {
        VStack(spacing: vibe == nil ? 0 : 14) {
            ScrollView(.horizontal) {
                HStack(spacing: -overlap) {
                    ForEach(Array(team.members.enumerated()), id: \.element.id) { index, person in
                        Group {
                            if vibe == nil { card(person, away: CGFloat(index) - page) } else {
                                MemberPoster(person: person, under: under).opacity(Double(1 - min(1, abs(CGFloat(index) - page)) * 0.35)).rise(0.3, distance: 84)
                            }
                        }
                        .frame(width: cardWidth, height: cardHeight)
                        .id(person.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $shown)
            // 처음 설 자리는 이것으로 정한다: `shown`에 둘째 사람을 넣고 열어도 첫 카드 앞에 멈춰 있었다(2026-12-22 시뮬레이터에서 확인).
            .defaultScrollAnchor(first != nil && first == team.members.last?.id ? .trailing : .leading)
            .contentMargins(.horizontal, max(0, (width - cardWidth) / 2), for: .scrollContent)
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .modifier(PageReader(page: $page, step: cardWidth - overlap))

            if vibe == nil {
                VStack(spacing: 12) {
                    if team.members.count > 1 { dots }
                    Text(tr("톡 누르면 뒷면"))
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: shown, initial: true) { _, id in
            // 넘긴 정도를 읽지 못하는 iOS 17에서는 멈춘 자리만 안다.
            if #unavailable(iOS 18.0), let index = team.members.firstIndex(where: { $0.id == id }) {
                withAnimation(.smooth(duration: 0.3)) { page = CGFloat(index) }
            }
        }
    }

    /// 한 사람의 카드. 가운데에서 멀어질수록 가운데 쪽으로 돌아서고, 조금 작고 어두워진다.
    private func card(_ person: MatchPerson, away: CGFloat) -> some View {
        let far = min(1, abs(away))
        let turn: Double = reduceMotion ? 0 : Double(max(-1.3, min(1.3, away))) * -0.62
        return ProfileCard(info: CandidateArt.info(for: person, in: team), allowsTurning: false, yaw: turn,
                           isPaused: abs(away) > 0.97, skipsEntrance: person.id != (first ?? team.members.first?.id))
            .scaleEffect(1 - far * 0.1)
            .opacity(Double(1 - far * 0.42))
            // 옆에 걸친 카드는 손을 받지 않는다. 그 자리를 끌면 그대로 넘어간다.
            .allowsHitTesting(abs(away) < 0.5)
            .accessibilityHint(tr("카드를 눌러 뒷면도 볼 수 있어요."))
    }

    /// 지금 보고 있는 사람이 몇 번째인지
    private var dots: some View {
        HStack(spacing: 7) {
            ForEach(team.members) { person in
                Capsule()
                    .fill(Color.primary.opacity(person.id == shown ? 0.55 : 0.18))
                    .frame(width: person.id == shown ? 18 : 7, height: 7)
            }
        }
        .animation(.rState, value: shown)
        .accessibilityHidden(true)
    }
}

/// 방에서 상대 팀의 프로필 카드를 본다. "프로필 보기"를 누르면 첫 사람부터, 대화나 방 정보에서 얼굴을 누르면 그 사람부터 보인다.
struct MemberCardsSheet: View {
    let team: CandidateTeam
    let first: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.vibe) private var vibe
    @State private var shown: String?
    /// 카드 아래의 점과 "톡 누르면 뒷면"이 차지하는 높이. 글씨를 키우면 함께 커진다.
    @ScaledMetric(relativeTo: .footnote) private var caption: CGFloat = 38

    init(team: CandidateTeam, first: String) {
        self.team = team
        self.first = first
        _shown = State(initialValue: first)
    }

    var body: some View {
        VStack(spacing: 14) {
            GeometryReader { proxy in
                MemberCards(team: team, width: proxy.size.width, cardHeight: min(430, max(250, proxy.size.height - (vibe == nil ? caption : 0))), first: first, shown: $shown)
            }
            Button { dismiss() } label: { OnboardingSecondaryLabel(title: tr("닫기"), isWide: true) }
                .onboardingSecondaryButton()
                .padding(.horizontal, 24)
        }
        .padding(.top, 30)
        .padding(.bottom, 12)
        .presentationDetents([.height(580)])
        .presentationDragIndicator(.visible)
        .modifier(VibeSheet())
    }
}
