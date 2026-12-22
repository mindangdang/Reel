import SwiftUI

// 후보 팀을 보고 고르는 화면들 (2026-12-20, 민준님 명세 2.3에 맞춤).
//   후보 도착(세 팀까지, 옆으로 넘겨 본다) → 만나고 싶은 팀을 모두 골라 보내기 → 팀원과 상대 팀의 답 기다리기
//   → 서로 골랐으면 "매칭됐어요". 이어지지 않았거나 맞는 팀이 없으면 찾는 화면(TeamSearchView)에 머물며 그렇다고 알린다.
// 상대 팀의 사진은 두 팀이 서로 고르기 전까지 보이지 않는다. 서버가 사진을 주지 않으므로 화면은 기본 그림에 자물쇠를 얹는다.

// MARK: - 후보 고르기

/// 후보 팀을 3D 프로필 카드로 보여 준다 (2026-12-20 사용자 요청: 프로필 카드 형식으로, 3D로, 세련되게 다시).
/// 팀마다 카드 한 장: 앞면은 두 사람의 사진이 가득 깔리고 그 위에 팀 이름, 뒷면(검정)에는 겹치는 날·하고 싶은 것·동네와 두 사람의 소개가 있다.
/// 카드는 옆으로 넘겨 보고, 넘기는 동안 가운데를 바라보도록 돌아선다.
/// 톡 누르면 뒤집히고, 꾹 누르면 "만나고 싶은 팀"으로 고른다(카드에 도장이 찍힌다). 한 번 더 꾹 누르면 취소다.
/// 단추는 아래에 하나만 둔다: 고른 팀이 없으면 "이번엔 넘어가기", 있으면 "N팀 선택 완료"
/// (2026-12-20 사용자 지적: 단추가 너무 많다, 카드를 꾹 눌러 고르게 해도 좋겠다).
struct CandidatesView: View {
    let round: CandidateRound
    let mateName: String
    let warning: String?
    let isBusy: Bool
    /// 고른 팀들을 보낸다. 비어 있으면 "이번엔 넘어가기"다.
    let onSubmit: (Set<String>) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var picks: Set<String> = []
    @State private var shown: String?
    @State private var asksSkip = false
    /// 팀마다 구워 둔 카드 내용. 앞면 그림을 매번 다시 만들지 않는다.
    @State private var cards: [String: ProfileCardInfo] = [:]
    /// 옆으로 넘긴 정도 (0: 첫 팀, 1: 둘째 팀 …). 넘기는 중에는 소수다.
    @State private var page: CGFloat = 0

    /// 카드끼리 겹치는 폭. 3D 카드는 돌 자리까지 품고 있어서 틀이 카드보다 넓다. 그만큼 당겨야 옆 카드가 가장자리에 걸쳐 보인다.
    private static let overlap: CGFloat = 46

    private var guide: String {
        if let warning { return warning }
        return mateName.isEmpty ? tr("마음에 드는 팀의 카드를 꾹 눌러 골라요.")
                                : tr("마음에 드는 팀의 카드를 꾹 눌러 골라요.\n\(mateName) 님도 따로 골라요.")
    }

    var body: some View {
        GeometryReader { proxy in
            // 카드는 남는 높이만큼 크게. 3D 카드의 틀은 320×430 비율이다. 카드 아래 안내 두 줄 자리를 뺀다.
            let cardHeight = min(430, max(250, proxy.size.height - 204))
            let cardWidth = (cardHeight * 320 / 430).rounded()
            ScrollView {
                VStack(spacing: 0) {
                    VStack(spacing: 10) {
                        OnboardingTitle(text: round.teams.count > 1 ? tr("후보 팀이 도착했어요") : tr("후보 팀이 한 팀 도착했어요"))
                        OnboardingCaption(text: guide, isWarning: warning != nil)
                    }
                    .padding(.horizontal, 24)

                    ScrollView(.horizontal) {
                        HStack(spacing: -Self.overlap) {
                            ForEach(Array(round.teams.enumerated()), id: \.element.id) { index, team in
                                card(team, away: CGFloat(index) - page, isFirst: index == 0)
                                    .frame(width: cardWidth, height: cardHeight)
                                    .id(team.id)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.viewAligned)
                    .scrollPosition(id: $shown)
                    .contentMargins(.horizontal, max(0, (proxy.size.width - cardWidth) / 2), for: .scrollContent)
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                    .modifier(PageReader(page: $page, step: cardWidth - Self.overlap))
                    .disabled(isBusy)

                    VStack(spacing: 12) {
                        if round.teams.count > 1 { dots }
                        // 고르는 법을 먼저, 진하게 (2026-12-20 밤 사용자: 꾹 눌러 고르는 과정을 잘 모르겠다).
                        // 누르는 동안에는 카드 둘레에 파란 테두리가 돌아가며 채워진다(ProfileCard).
                        VStack(spacing: 4) {
                            (Text(tr("꾹 누르면 고르기")).foregroundStyle(.primary).fontWeight(.semibold)
                             + Text(verbatim: " · ") + Text(tr("톡 누르면 뒷면")))
                            Text(tr("\(round.deadline.formatted(.dateTime.month().day().weekday(.abbreviated).hour().minute()))까지"))
                        }
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, 24)
                    }
                }
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
        .onboardingTopFade()
        .onboardingBottomBar {
            // 단추는 하나만. 고르기 전에는 조용한 글자 단추, 고른 뒤에는 보내는 단추.
            ZStack {
                if picks.isEmpty {
                    Button { asksSkip = true } label: {
                        Text(tr("이번엔 넘어가기"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 20)
                            .frame(minHeight: 50)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(TapStyle())
                    .disabled(isBusy)
                    .transition(.opacity)
                } else {
                    OnboardingPrimaryButton(title: tr("\(picks.count)팀 선택 완료"), showsArrow: false, isBusy: isBusy) { onSubmit(picks) }
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.26, extraBounce: 0), value: picks.isEmpty)
        }
        .confirmationDialog(tr("이번 후보는 넘어갈까요?"), isPresented: $asksSkip, titleVisibility: .visible) {
            Button(tr("넘어가기")) { onSubmit([]) }
            Button(tr("취소"), role: .cancel) {}
        } message: {
            Text(tr("맡긴 크레딧은 그대로 있어요. 다음 후보를 다시 찾아 드려요."))
        }
        .onAppear { if shown == nil { shown = round.teams.first?.id } }
        .onChange(of: shown) {
            // 넘긴 정도를 읽지 못하는 iOS 17에서는 멈춘 자리만 안다.
            if #unavailable(iOS 18.0), let index = round.teams.firstIndex(where: { $0.id == shown }) {
                withAnimation(.smooth(duration: 0.3)) { page = CGFloat(index) }
            }
        }
        .task(id: round.teams) {
            var made: [String: ProfileCardInfo] = [:]
            for team in round.teams { made[team.id] = cards[team.id] ?? CandidateArt.info(for: team) }
            cards = made
        }
    }

    /// 팀 한 장. 가운데에서 멀어질수록 가운데 쪽으로 돌아서고, 조금 작고 어두워진다. 화면 밖에 가까운 카드는 그리기를 쉰다.
    @ViewBuilder
    private func card(_ team: CandidateTeam, away: CGFloat, isFirst: Bool) -> some View {
        let far = min(1, abs(away))
        // 오른쪽에 있는 카드는 왼쪽(가운데)을, 왼쪽에 있는 카드는 오른쪽을 바라본다.
        let turn: Double = reduceMotion ? 0 : Double(max(-1.3, min(1.3, away))) * -0.62
        let isPicked = picks.contains(team.id)
        if let info = face(of: team, isPicked: isPicked) {
            ProfileCard(info: info, allowsTurning: false, yaw: turn, isPaused: abs(away) > 0.97, skipsEntrance: !isFirst,
                        isMarked: isPicked, onHold: { toggle(team) })
                .scaleEffect(1 - far * 0.1)
                .opacity(Double(1 - far * 0.42))
                // 옆에 걸친 카드는 손을 받지 않는다. 그 자리를 끌면 그대로 넘어간다.
                .allowsHitTesting(abs(away) < 0.5 && !isBusy)
                .accessibilityHint(tr("카드를 눌러 뒷면도 볼 수 있어요."))
                .accessibilityAction(named: isPicked ? tr("고른 것 취소") : tr("만나고 싶어요")) { toggle(team) }
                .accessibilityAddTraits(isPicked ? .isSelected : [])
        } else {
            Color.clear
        }
    }

    /// 카드에 적을 것. 고른 카드는 오른쪽 위에 도장이 찍히므로 그 자리의 작은 글을 뺀다.
    private func face(of team: CandidateTeam, isPicked: Bool) -> ProfileCardInfo? {
        guard var info = cards[team.id] else { return nil }
        if isPicked { info.badge = nil }
        return info
    }

    /// 지금 보고 있는 후보가 몇 번째인지. 고른 팀의 점은 강조색이다.
    private var dots: some View {
        HStack(spacing: 7) {
            ForEach(round.teams) { team in
                Capsule()
                    .fill(picks.contains(team.id) ? AnyShapeStyle(ReelBrand.accent) : AnyShapeStyle(Color.primary.opacity(team.id == shown ? 0.55 : 0.18)))
                    .frame(width: team.id == shown ? 18 : 7, height: 7)
            }
        }
        .animation(.rState, value: shown)
        .animation(.rState, value: picks)
        .accessibilityHidden(true)
    }

    private func toggle(_ team: CandidateTeam) {
        guard !isBusy else { return }
        if picks.contains(team.id) { Haptic.light() } else { UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.9) }
        if picks.contains(team.id) { picks.remove(team.id) } else { picks.insert(team.id) }
    }
}

/// 옆으로 넘긴 정도를 읽는다 (iOS 18부터). 카드 한 장 너비(`step`)를 1로 센다.
private struct PageReader: ViewModifier {
    @Binding var page: CGFloat
    let step: CGFloat

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { geometry in
                ((geometry.contentOffset.x + geometry.contentInsets.leading) / max(step, 1) * 100).rounded() / 100
            } action: { _, value in
                page = value
            }
        } else {
            content
        }
    }
}

/// 후보 팀을 프로필 카드 한 장으로 옮긴다.
@MainActor
enum CandidateArt {
    /// 구워 둔 카드 바탕(두 사람의 사진을 이은 그림). 화면을 다시 그릴 때마다 굽지 않게 한다.
    private static var collages: [String: UIImage] = [:]

    /// 두 사람의 사진을 이어 붙인 카드 바탕. 사진이 나중에 도착하면 새로 굽는다.
    private static func collage(for team: CandidateTeam) -> UIImage? {
        let key = team.id + team.members.map { $0.photo.map { "\(ObjectIdentifier($0).hashValue)" } ?? "-" }.joined(separator: ",")
        if let done = collages[key] { return done }
        let image = render(TeamCollage(photos: team.members.map(\.photo)), isOpaque: true)
        collages[key] = image
        return image
    }

    static func info(for team: CandidateTeam) -> ProfileCardInfo {
        var notes: [CardNote] = []
        if let days = daysText(team.days) { notes.append(CardNote(label: tr("겹치는 날"), text: days)) }
        if !team.activities.isEmpty { notes.append(CardNote(label: tr("하고 싶은 것"), text: team.activities.joined(separator: " · "))) }
        if !team.area.isEmpty { notes.append(CardNote(label: tr("동네"), text: team.area)) }
        for person in team.members {
            let about = ([person.bio] + [person.tags.prefix(3).joined(separator: " · ")]).filter { !$0.isEmpty }.joined(separator: " — ")
            notes.append(CardNote(label: "\(person.name) · " + tr("만 \(person.age)세"), text: about.isEmpty ? person.name : about))
        }
        let reason = team.reason ?? ""
        return ProfileCardInfo(
            // 두 사람의 사진이 카드 전체에 바탕으로 깔린다 (2026-12-20 밤 사용자: 사진이 크게 보이게, 배경에 자연스럽게).
            photo: collage(for: team),
            name: team.name,
            // 팀 이름 아래 한 줄에는 두 사람의 이름과 나이만 적는다. 겹치는 날과 동네는 뒷면에 있다 (같은 날 사용자: 겹치는 날 제거).
            detail: team.members.map { "\($0.name) \($0.age)" }.joined(separator: " · "),
            // 앞면에는 팀 소개, 뒷면의 큰 글에는 "왜 잘 맞는지"(없으면 팀 소개)
            bio: team.intro,
            tags: [],
            facts: [],
            // 뒷면 머리줄에는 두 사람의 이름과 나이를 적는다.
            teammate: team.members.map { "\($0.name) \($0.age)" }.joined(separator: " · "),
            notes: notes,
            backLine: reason.isEmpty ? nil : reason
        )
    }

    /// 매칭된 상대 팀의 한 사람을 소개하는 카드. 가입할 때 만든 내 프로필 카드와 같은 모양이다.
    static func info(for person: MatchPerson, in team: CandidateTeam) -> ProfileCardInfo {
        ProfileCardInfo(
            photo: person.photo,
            name: person.name,
            detail: ([tr("만 \(person.age)세")] + (team.area.isEmpty ? [] : [team.area])).joined(separator: " · "),
            bio: person.bio,
            tags: person.tags,
            facts: [],
            teammate: tr("\(team.name) 팀")
        )
    }

    private static func render(_ view: some View, isOpaque: Bool) -> UIImage? {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        renderer.isOpaque = isOpaque
        return renderer.uiImage
    }

    private static func daysText(_ days: [Date]) -> String? {
        guard let first = days.sorted().first else { return nil }
        let text = first.formatted(.dateTime.month().day().weekday(.abbreviated))
        return days.count > 1 ? tr("\(text) 외 \(days.count - 1)일") : text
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

// MARK: - 답 기다리기

/// 내 투표를 보낸 뒤. 후보 카드를 손에 든 카드처럼 부채꼴로 펼쳐 보여 준다. 카드는 후보 카드 앞면 그대로(사진·팀 이름)다.
/// 누가 고른 카드는 앞으로 올라오고, 아무도 고르지 않은 카드는 색이 빠진 채 뒤로 물러난다. 카드 아래 가장자리에는 고른 사람의 얼굴이 걸터앉고,
/// 나와 팀원이 둘 다 고른 카드에는 체크가 찍힌다. 결과가 나오면 다음 화면으로 넘어간다.
/// (2026-12-20 밤 사용자 지적: 작은 카드 세 장이 나란히 놓인 모습이 "너무 별로", 다시 디자인.)
struct VoteStatusView: View {
    let round: CandidateRound
    let myPicks: Set<String>
    /// 팀원의 투표. 아직이면 nil.
    let matePicks: Set<String>?
    let me: UIImage?
    let mate: User?
    let warning: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 카드가 한 장으로 겹쳐 있다가 부채꼴로 펼쳐졌다.
    @State private var isFanned = false

    private var mateName: String { mate?.name ?? "" }

    private var title: String {
        if matePicks == nil { return mateName.isEmpty ? tr("팀원의 선택을 기다려요") : tr("\(mateName) 님의 선택을 기다려요") }
        return tr("상대 팀의 답을 기다려요")
    }

    var body: some View {
        TeamPage(title: title, subtitle: tr("결과가 나오면 알림으로 알려 드릴게요.\n앱을 나가도 괜찮아요."), warning: warning) {
            VStack(spacing: 24) {
                ZStack {
                    ForEach(Array(round.teams.enumerated()), id: \.element.id) { index, team in
                        tile(team, index: index, count: round.teams.count)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 250)
                .onAppear {
                    guard !isFanned else { return }
                    if reduceMotion { isFanned = true } else { withAnimation(.spring(response: 0.7, dampingFraction: 0.84).delay(0.15)) { isFanned = true } }
                }

                if matePicks == nil {
                    // 팀원이 아직 고르는 중
                    HStack(spacing: 8) {
                        TeamFace(photo: mate?.photo, size: 24)
                        Text(tr("고르는 중"))
                            .font(.footnote.weight(.semibold))
                        Image(systemName: "ellipsis")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(.secondary)
                            .symbolEffect(.variableColor.iterative, options: .repeating, isActive: !reduceMotion)
                    }
                    .padding(.leading, 6)
                    .padding(.trailing, 14)
                    .frame(height: 36)
                    .onboardingGlass(in: Capsule())
                    .accessibilityHidden(true)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                }

                Text(tr("둘 다 고른 팀이 우리를 고르면 방이 열려요."))
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        } footer: {
            EmptyView()
        }
        .animation(.rState, value: matePicks)
    }

    /// 후보 한 팀의 카드. 가운데에서 몇 번째인지에 따라 옆으로 비켜서고 기울어진다.
    private func tile(_ team: CandidateTeam, index: Int, count: Int) -> some View {
        let mine = myPicks.contains(team.id), theirs = matePicks?.contains(team.id) ?? false
        let isLit = mine || theirs
        // 가운데 카드가 0, 왼쪽이 음수, 오른쪽이 양수
        let spread = CGFloat(index) - CGFloat(count - 1) / 2
        let gap: CGFloat = count > 3 ? 70 : 96
        return TeamCardFace(photos: team.members.map(\.photo), title: team.name)
            .frame(width: 132)
            .saturation(isLit ? 1 : 0)
            .brightness(isLit ? 0 : -0.18)
            .overlay(alignment: .topTrailing) {
                if mine && theirs {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(ReelBrand.accent, in: Circle())
                        .padding(8)
                        .transition(.scale(scale: 1.6).combined(with: .opacity))
                }
            }
            .shadow(color: .black.opacity(isLit ? 0.45 : 0.2), radius: isLit ? 16 : 8, y: isLit ? 10 : 4)
            .padding(.bottom, 14)
            .overlay(alignment: .bottom) {
                HStack(spacing: -7) {
                    if mine { voter(me) }
                    if theirs { voter(mate?.photo) }
                }
            }
            .opacity(isLit ? 1 : 0.6)
            .scaleEffect(isFanned ? (isLit ? 1 : 0.9) : 0.86)
            .rotationEffect(.degrees(isFanned ? Double(spread) * 8 : 0), anchor: .bottom)
            .offset(x: isFanned ? spread * gap : 0, y: isFanned ? abs(spread) * 6 + (isLit ? -10 : 12) : 0)
            // 고른 카드가 앞에, 둘 다 고른 카드가 맨 앞에 온다.
            .zIndex((mine ? 1 : 0) + (theirs ? 1 : 0))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken(team))
    }

    /// 고른 사람의 작은 얼굴. 바탕색 테두리를 둘러서 카드에서 도려낸 것처럼 보인다.
    private func voter(_ photo: UIImage?) -> some View {
        TeamFace(photo: photo, size: 26)
            .padding(2.5)
            .background(ReelBrand.background, in: Circle())
            .transition(.scale(scale: 0.5).combined(with: .opacity))
    }

    private func spoken(_ team: CandidateTeam) -> String {
        let mine = myPicks.contains(team.id) ? tr("나는 골랐어요") : tr("나는 고르지 않았어요")
        let theirs = matePicks.map { $0.contains(team.id) ? tr("팀원도 골랐어요") : tr("팀원은 고르지 않았어요") } ?? tr("팀원은 아직 고르는 중이에요")
        return "\(team.name), \(mine), \(theirs)"
    }
}

// MARK: - 매칭됨

/// 두 팀이 서로를 골랐다. 엎어진 카드 두 장(우리 팀·상대 팀)이 양쪽에서 미끄러져 들어와 가운데에서 맞닿고,
/// 한 장씩 뒤집히며 두 팀의 얼굴과 이름을 보여 준다. 뒤에서는 색 없는 빛이 번지고, 다 뒤집힌 카드는 가만히 떠 있듯 천천히 흔들린다.
/// (2026-12-20 밤 사용자 지적: 동그란 얼굴 넷이 나란히 놓인 모습이 "너무 흔하다", UI를 바꾸고 모션을 더 넣을 것.)
struct MatchedView: View {
    let me: UIImage?
    let mate: UIImage?
    let myTeam: String
    let other: CandidateTeam
    let onEnter: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 카드가 양쪽에서 들어와 가운데에 섰다.
    @State private var hasArrived = false
    /// 카드가 뒤집힌 각도 (0: 뒷면, 180: 앞면)
    @State private var mineTurn = 0.0
    @State private var theirsTurn = 0.0
    @State private var blooms = false
    @State private var floats = false
    @State private var showsText = false
    /// 상대 팀의 두 사람을 만나 보는 중. 두 사람의 카드를 모두 봐야 방으로 갈 수 있다 (2026-12-20 밤 사용자 결정).
    @State private var isMeeting = false

    var body: some View {
        if isMeeting {
            MeetMembersView(team: other, onDone: onEnter)
                .transition(.opacity)
        } else {
            celebration
                .transition(.opacity)
        }
    }

    private var celebration: some View {
        TeamPage(title: tr("매칭됐어요!"), subtitle: tr("먼저 \(other.name) 팀의 두 사람을 만나 봐요.\n카드를 다 보면 방이 열려요."), showsText: showsText) {
            VStack(spacing: 26) {
                ZStack {
                    card(photos: other.members.map(\.photo), title: other.name, turn: theirsTurn, side: 1)
                    card(photos: [me, mate], title: myTeam, turn: mineTurn, side: -1)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 270)
                // 카드 뒤에서 번지는 색 없는 빛. 화면 안쪽 폭(354pt)보다 넓어서 뒤에 깔기만 하고 자리 계산에서는 뺀다.
                // 같은 묶음에 넣으면 내용이 380pt로 넓어져 글과 카드가 12pt 오른쪽으로 밀린다(2026-12-22 사용자 지적, 화면으로 잼).
                .background {
                    Circle()
                        .fill(RadialGradient(colors: [ReelBrand.glow.opacity(0.3), ReelBrand.glow.opacity(0)], center: .center, startRadius: 0, endRadius: 190))
                        .frame(width: 380, height: 380)
                        .scaleEffect(blooms ? 1 : 0.5)
                        .opacity(blooms ? 1 : 0)
                        .allowsHitTesting(false)
                }

                Text(verbatim: myTeam.isEmpty ? other.name : "\(myTeam) × \(other.name)")
                    .font(.title3.weight(.heavy))
                    .multilineTextAlignment(.center)
                    .opacity(showsText ? 1 : 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tr("\(other.name) 팀과 매칭됐어요"))
        } footer: {
            OnboardingPrimaryButton(title: tr("\(other.name) 팀 알아보기")) {
                withAnimation(.smooth(duration: 0.4)) { isMeeting = true }
            }
                .opacity(showsText ? 1 : 0)
                .accessibilityHidden(!showsText)
        }
        .task {
            if reduceMotion {
                hasArrived = true
                mineTurn = 180
                theirsTurn = 180
                blooms = true
                showsText = true
                Haptic.success()
                return
            }
            try? await Task.sleep(for: .milliseconds(250))
            // 1. 엎어진 카드 두 장이 양쪽에서 들어와 가운데에서 맞닿는다.
            withAnimation(.spring(response: 0.7, dampingFraction: 0.82)) { hasArrived = true }
            try? await Task.sleep(for: .milliseconds(520))
            Haptic.medium()
            // 2. 우리 팀 카드가 먼저, 상대 팀 카드가 뒤따라 뒤집힌다. 빛이 번진다.
            withAnimation(.spring(response: 0.75, dampingFraction: 0.8)) { mineTurn = 180 }
            withAnimation(.easeOut(duration: 1.1)) { blooms = true }
            try? await Task.sleep(for: .milliseconds(200))
            withAnimation(.spring(response: 0.75, dampingFraction: 0.8)) { theirsTurn = 180 }
            try? await Task.sleep(for: .milliseconds(520))
            Haptic.success()
            // 3. 글이 나타나고, 카드는 떠 있듯 천천히 흔들린다.
            withAnimation(.smooth(duration: 0.5)) { showsText = true }
            withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true)) { floats = true }
        }
    }

    /// 한 팀의 카드. side가 -1이면 왼쪽(우리 팀), 1이면 오른쪽(상대 팀)에 선다.
    private func card(photos: [UIImage?], title: String, turn: Double, side: CGFloat) -> some View {
        FlipCard(angle: turn, front: TeamCardFace(photos: photos, title: title), back: TeamCardCover())
            .frame(width: 150)
            .shadow(color: .black.opacity(0.45), radius: 18, y: 12)
            .rotationEffect(.degrees(Double(side) * (hasArrived ? 6 : 20) + (floats ? Double(side) * 1.2 : 0)))
            .offset(x: side * (hasArrived ? 76 : 260), y: (side < 0 ? -8 : 8) + (floats ? side * 5 : 0))
            .opacity(hasArrived ? 1 : 0)
    }
}

// MARK: - 상대 팀 만나 보기

/// 매칭된 뒤, 방에 들어가기 전에 상대 팀의 두 사람을 만나 본다. 한 사람에 프로필 카드 한 장.
/// 카드는 옆으로 밀어 자유롭게 오가며 본다(후보 카드와 같은 넘기기). 두 사람을 모두 봐야 "채팅 시작하기"가 나오고,
/// 그 전에는 아직 안 본 사람에게 데려다주는 "다음 사람 보기"가 있다 (2026-12-20 밤 사용자 결정: 무조건 카드를 본 다음에 채팅으로,
/// 같은 날: "스와이프로 그냥 자유롭게 두 프로필 왔다 갔다 하면서 볼 수 있게").
struct MeetMembersView: View {
    let team: CandidateTeam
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

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    VStack(spacing: 10) {
                        OnboardingTitle(text: tr("\(current?.name ?? "") 님이에요"))
                            .contentTransition(.opacity)
                            .animation(.smooth(duration: 0.25), value: shown)
                        if team.members.count > 1 {
                            OnboardingCaption(text: tr("옆으로 넘겨 두 사람을 모두 보면\n채팅이 열려요."))
                        }
                    }
                    .padding(.horizontal, 24)

                    MemberCards(team: team, width: proxy.size.width, cardHeight: min(430, max(250, proxy.size.height - 184)), shown: $shown)
                }
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
        .onboardingTopFade()
        .onboardingBottomBar {
            OnboardingPrimaryButton(title: unseen == nil ? tr("채팅 시작하기") : tr("다음 사람 보기")) {
                guard !isMoving else { return }
                if let unseen {
                    Haptic.light()
                    isMoving = true
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.45)) { shown = unseen.id }
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(0.5))
                        isMoving = false
                    }
                } else {
                    onDone()
                }
            }
            .animation(.smooth(duration: 0.3), value: unseen == nil)
        }
        .onAppear { if shown == nil { shown = team.members.first?.id } }
        .onChange(of: shown, initial: true) { _, id in if let id { seen.insert(id) } }
    }
}

/// 상대 팀 사람들의 프로필 카드. 한 사람에 한 장이고 옆으로 밀어 오가며 본다. 톡 누르면 뒤집힌다.
/// 방에 들어가기 전의 소개(MeetMembersView)와 방의 "프로필 보기"(MemberCardsSheet)가 함께 쓴다.
struct MemberCards: View {
    let team: CandidateTeam
    /// 카드가 놓이는 자리의 너비
    let width: CGFloat
    let cardHeight: CGFloat
    /// 돌면서 나타나는 카드. 처음에 가운데 서는 사람이고, 없으면 첫 사람이다.
    var first: String?
    /// 지금 가운데 있는 사람
    @Binding var shown: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 옆으로 넘긴 정도 (0: 첫 사람, 1: 둘째 사람). 넘기는 중에는 소수다.
    @State private var page: CGFloat = 0

    /// 카드끼리 겹치는 폭 (후보 카드와 같다)
    private static let overlap: CGFloat = 46
    private var cardWidth: CGFloat { (cardHeight * 320 / 430).rounded() }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal) {
                HStack(spacing: -Self.overlap) {
                    ForEach(Array(team.members.enumerated()), id: \.element.id) { index, person in
                        card(person, away: CGFloat(index) - page)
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
            .modifier(PageReader(page: $page, step: cardWidth - Self.overlap))

            VStack(spacing: 12) {
                if team.members.count > 1 { dots }
                Text(tr("톡 누르면 뒷면"))
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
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
                MemberCards(team: team, width: proxy.size.width, cardHeight: min(430, max(250, proxy.size.height - caption)), first: first, shown: $shown)
            }
            Button { dismiss() } label: { OnboardingSecondaryLabel(title: tr("닫기"), isWide: true) }
                .onboardingSecondaryButton()
                .padding(.horizontal, 24)
        }
        .padding(.top, 30)
        .padding(.bottom, 12)
        .presentationDetents([.height(580)])
        .presentationDragIndicator(.visible)
    }
}
