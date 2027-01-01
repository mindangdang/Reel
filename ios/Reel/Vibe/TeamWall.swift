import SwiftUI

// 둘러보기. 한 팀이 화면 한 장을 다 쓰고, 위로 넘기면 다음 팀이 올라온다.
// (2026-12-31 사용자: 사진 두 장·이름·정보 칸·단추를 차례로 쌓은 앞의 화면을 두고 "이 화면 전체도 그냥 너무 마음에 안들어")
//   TeamWall: 위로 넘기는 줄. 넘기는 만큼 화면 색과 사진의 경계가 함께 움직인다. 화면 아래 끝에 다음 팀이 늘 조금 보이고, 그 자리나 "다음팀" 단추를 눌러도 넘어간다
//   (2027-01-01 사용자: "여기서 아래로 스크롤하면 다른 팀 나오는거 그 기능을 모르겠음").
//   "다음팀"은 왼쪽 큰 글자들 아래의 빈자리에 선다 (같은 날 사용자: "다음팀 버튼 화살표 위치로 옮기고 화면 전체적으로 살짝 아래로 내려 그리고 저 화살표 위 방향이 아니라 아래 방향으로").
//   TeamSpread: 한 장. 두 사람의 사진이 화면 끝까지 엇갈려 놓이고, 남은 두 자리에 몇 시인지와 뭐 하는지가 큰 글자로 들어간다.
//               사진을 누르면 그 사람이 화면을 채우며 자기를 소개한다.

struct TeamWall<Page: View>: View {
    let teams: [CandidateTeam]
    /// 지금 보고 있는 팀
    @Binding var shown: String?
    /// 목록에서 팀이 빠진 횟수. 바뀔 때마다 줄을 새로 만든다(사라지던 줄이 그대로 다시 쓰이면 보이는 팀과 답하는 팀이 어긋난다).
    let cuts: Int
    /// 넘긴 정도 (0: 첫 팀, 1: 둘째 팀 …)
    @Binding var page: CGFloat
    /// 화면 끝에서 안전한 자리까지의 여백
    let insets: EdgeInsets
    /// 끝에 가까워졌다. 다음 묶음을 부를 때다.
    let onNearEnd: @MainActor () async -> Void
    /// 팀과, 화면에서 얼마나 떨어져 있는지(0: 지금 보는 팀, 1: 바로 아래), 그 장의 여백. 아래에 다음 팀이 보이는 장은 아래쪽 여백이 거의 없다.
    @ViewBuilder let sheet: (CandidateTeam, CGFloat, EdgeInsets) -> Page
    @Environment(\.accessibilityReduceMotion) private var calm
    /// 첫 팀이 자리를 잡았다. 그 뒤로 넘겨서 만나는 팀은 처음부터 다 그려져 있다.
    @State private var isSettled = false
    /// "다음팀"을 누른 뒤 보는 팀을 바꿔 적는 일
    @State private var turning: Task<Void, Never>?
    /// 한 번이라도 넘겨 봤는지. 그 전에는 처음 들어왔을 때 줄이 한 번 스르르 들렸다 내려온다.
    @AppStorage("reel.explore.hasTurned") private var hasTurned = false
    @State private var lift: CGFloat = 0

    /// 다음 팀이 아래 끝에 보이는 높이
    private var peek: CGFloat { max(insets.bottom, 12) + 14 }

    var body: some View {
        GeometryReader { proxy in
            let cut = cuts, step = max(1, proxy.size.height - peek)
            ScrollViewReader { scroller in
                ScrollView(.vertical) {
                    VStack(spacing: 0) {
                        ForEach(Array(teams.enumerated()), id: \.element.id) { index, team in
                            let away = CGFloat(index) - page, isLast = index == teams.count - 1
                            Group {
                                // 빠르게 연달아 넘겨도 빈 화면이 보이지 않게, 서서히 띄우지 않고 바로 그린다.
                                if abs(away) < 2.1 { sheet(team, away, isLast ? insets : EdgeInsets(top: insets.top, leading: 0, bottom: 0, trailing: 0)).transition(.identity) } else { Color.clear.transition(.identity) }
                            }
                            .frame(width: proxy.size.width, height: isLast ? proxy.size.height : step)
                            .allowsHitTesting(abs(away) < 0.5)
                            .accessibilityHidden(abs(away) >= 0.5)
                            .environment(\.skipsRise, isSettled)
                            .environment(\.nextTeam, isLast ? nil : { turn(scroller) })
                            .id(team.id)
                            .transition(.identity)
                        }
                    }
                    .scrollTargetLayout()
                    .offset(y: -lift)
                }
                .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
                .scrollPosition(id: Binding { shown } set: { if cut == cuts { shown = $0 } })
                .scrollIndicators(.hidden)
                .modifier(PlainEdges())
                .modifier(KeepsPlace())
                .modifier(PageReader(page: Binding { page } set: { if cut == cuts { page = $0 } }, step: step, axis: .vertical))
                .onAppear {
                    page = CGFloat(teams.firstIndex { $0.id == shown } ?? 0)
                    if let shown, shown != teams.first?.id { scroller.scrollTo(shown, anchor: .top) }
                }
                .id(cut)
                .onChange(of: cuts) { page = CGFloat(teams.firstIndex { $0.id == shown } ?? 0) }
                .onChange(of: [shown ?? ""] + teams.map(\.id), initial: true) {
                    // 넘긴 정도를 읽지 못하는 iOS 17에서는 멈춘 자리만 안다.
                    if #unavailable(iOS 18.0), let index = teams.firstIndex(where: { $0.id == shown }) {
                        withAnimation(.smooth(duration: 0.5)) { page = CGFloat(index) }
                    }
                }
                .onChange(of: page > 0.9) { _, didTurn in if didTurn { hasTurned = true } }
                .overlay(alignment: .bottom) {
                    // 아래 끝에 걸친 다음 팀을 눌러도 넘어간다. 읽어 주기에서는 "다음팀" 단추가 그 일을 한다.
                    if Int(page.rounded()) < teams.count - 1 {
                        Color.clear.frame(height: peek).contentShape(Rectangle()).onTapGesture { turn(scroller) }
                            .allowsHitTesting(abs(page - page.rounded()) < 0.1).accessibilityHidden(true)
                    }
                }
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(0.8))
            isSettled = true
            guard !hasTurned, !calm, teams.count > 1, (try? await Task.sleep(for: .seconds(1.1))) != nil, page < 0.05 else { return }
            withAnimation(.timingCurve(0.45, 0, 0.35, 1, duration: 0.8)) { lift = 54 }
            guard (try? await Task.sleep(for: .seconds(0.95))) != nil else { return lift = 0 }
            withAnimation(.timingCurve(0.45, 0, 0.35, 1, duration: 1.0)) { lift = 0 }
        }
        .task(id: teams.map(\.id)) {
            await Glyph.prepare(teams.flatMap { team in
                let facts = team.plan.map { CollageFacts($0) } ?? CollageFacts(team)
                return facts.when + facts.words + team.members.map { "\($0.name)\($0.age)" }
            })
        }
        .task(id: [shown ?? ""] + teams.map(\.id)) {
            guard let index = teams.firstIndex(where: { $0.id == shown }), index >= teams.count - 3 else { return }
            await onNearEnd()
        }
    }

    private func turn(_ scroller: ScrollViewProxy) {
        let next = Int(page.rounded()) + 1
        guard teams.indices.contains(next) else { return }
        Haptic.light()
        let id = teams[next].id
        withAnimation(calm ? nil : .timingCurve(0.45, 0, 0.2, 1, duration: 0.8)) { scroller.scrollTo(id, anchor: .top) }
        // 단추로 넘기면 보는 팀(shown)이 저절로 바뀌지 않는다. 그대로 두면 다음 묶음을 부르지 않아서 몇 팀 뒤에 줄이 끝난다.
        // 이어서 또 누르면 앞 누름의 일은 그만둔다. 늦게 적히면 방금 넘긴 팀에서 앞 팀으로 되돌아간다.
        turning?.cancel()
        turning = Task {
            guard (try? await Task.sleep(for: .seconds(0.9))) != nil, teams.indices.contains(next), teams[next].id == id else { return }
            if #available(iOS 18.0, *), Int(page.rounded()) != next { return }
            if shown != id { shown = id }
        }
    }
}

private struct NextTeamKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
private extension EnvironmentValues {
    /// 다음 팀으로 넘긴다. 마지막 팀과 둘러보기가 아닌 화면에는 없다.
    var nextTeam: (() -> Void)? {
        get { self[NextTeamKey.self] }
        set { self[NextTeamKey.self] = newValue }
    }
}

/// "다음팀" 단추. 배경 없이 아래 화살표와 큰 글자만 둔다
/// (2027-01-01 사용자: 유리 알약 위에 적었던 것을 두고 "저거 이상한 필 형태 배경 지워줘"). 누르는 자리는 글자보다 넓다.
private struct NextTeamButton: View {
    let action: () -> Void
    static let height: CGFloat = 52
    @Environment(\.vibe) private var vibe

    var body: some View {
        let word = bigLabel("다음팀")
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.down").font(.system(size: 22, weight: .black)).foregroundStyle((vibe ?? .green).ink)
                Letters(word: word, axis: .horizontal, gap: 3, isStill: true)
                    .frame(maxWidth: word.reduce(CGFloat(0)) { $0 + Glyph.width(String($1)) } * 27).frame(height: 32)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(TapStyle(scale: 0.96, bounce: 0))
        .frame(height: Self.height)
        .accessibilityLabel(tr("다음 팀 보기"))
    }
}

/// 끝까지 넘긴 순간에 다음 묶음이 이어 붙어도 보던 자리를 지킨다. 그러지 않으면 새로 생긴 끝으로 끌려가 팀을 건너뛴다.
private struct KeepsPlace: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) { content.defaultScrollAnchor(.top, for: .sizeChanges) } else { content }
    }
}

struct TeamSpread<Action: View>: View {
    let team: CandidateTeam
    /// 이 팀과 만나면 정해지는 조건. 없으면 그 팀이 올린 약속을 쓴다.
    let terms: TeamPlan?
    /// 화면 끝에서 안전한 자리까지의 여백
    let insets: EdgeInsets
    /// 안전한 자리 아래에서 위쪽 단추들이 차지하는 높이. 시스템 막대가 있는 화면에서는 막대가 이미 insets에 들어 있어서 작다.
    var bar: CGFloat = 76
    let away: CGFloat
    /// 아래 단추 위의 안내 한 줄(넘기는 법, 끝까지 왔다는 말). 보통은 없다.
    var hint = ""
    @ViewBuilder let action: Action
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { proxy in
            let rowHeight: CGFloat = VibePill.tall + (hint.isEmpty ? 0 : typeSize.isAccessibilitySize ? 92 : 36)
            /// 사진이 끝나는 높이
            let floor: CGFloat = proxy.size.height - max(insets.bottom, 12) - 6 - rowHeight - 14
            VStack(spacing: 14) {
                CrossedPair(members: team.members, facts: (terms ?? team.plan).map { CollageFacts($0) } ?? CollageFacts(team), clear: insets.top + bar, shade: insets.top + 26, away: away)
                    .frame(height: max(0, floor))
                // 두 사람의 사진과 언제·어디서·뭐 하는지만 남긴다 (2027-01-01 사용자: "다 너무 복잡하고").
                // 팀 이름과 팀의 한마디도 적지 않는다. 큰 글자 곁의 작은 글은 어울리지 않는다 (같은 날 사용자: "저 텍스트나 성동구 뭐 저런것도 뭔가 좀 깬다고 해야하나 스타일이").
                foot.frame(height: rowHeight)
                    .rise(0.6, distance: 84)
                    .padding(.horizontal, VibePageMetrics.edge)
            }
        }
        .foregroundStyle(.white)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(team.name)
    }

    /// 맨 아래: 화면 너비의 단추 하나. 다른 화면의 큰 단추와 같은 모양이다.
    private var foot: some View {
        VStack(spacing: 10) {
            if !hint.isEmpty {
                Text(hint.replacingOccurrences(of: "\n", with: " "))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            }
            action
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

/// 엇갈린 사진 사이의 두 빈자리에 들어가는 말. 모두 같은 큰 글자로 한 줄씩 쌓는다.
struct CollageFacts: Equatable {
    /// 오른쪽 위: "월요일", "6시". 만나기로 한 약속이면 날짜와 끝나는 때까지다.
    var when: [String] = []
    /// 왼쪽 아래: 동네와 같이 할 것(세 개까지)
    var words: [String] = []
    /// 읽어 주기에서 들리는 정확한 때와 곳
    var time = ""
    var says = ""
}

extension CollageFacts {
    /// 둘러보기: 날짜는 우리가 올린 약속의 날이라 요일과 시각만 적는다.
    init(_ plan: TeamPlan) {
        self.init(when: plan.startsAt?.bigParts() ?? [], words: Self.spot(of: plan) + plan.activities.prefix(3).map(\.bigWord), time: plan.whenText ?? "", says: plan.whereAndWhat)
    }
    /// 만나기로 한 약속: 날짜부터 끝나는 때까지 적는다.
    init(meeting plan: TeamPlan) {
        self.init(plan)
        guard let start = plan.startsAt, let end = plan.endsAt else { return }
        when = [start.bigDay] + when + [end.bigParts().last.map { bigLabel("\($0)까지") } ?? ""].filter { !$0.isEmpty }
    }
    /// 방이 열린 만남. 뭐 할지 아직 정하지 않았으면 동네만 적는다.
    init(_ plan: MeetPlan) {
        self.init(when: [plan.date.bigDay] + plan.date.bigParts(), words: ([plan.place.isEmpty ? "" : Districts.short(plan.place)] + Self.split(plan.activity ?? "")).filter { !$0.isEmpty },
                  time: plan.whenText, says: plan.whereText)
    }
    /// 약속이 없는 팀
    init(_ team: CandidateTeam) {
        self.init(words: (team.area.isEmpty ? [] : [Districts.short(team.area)]) + team.activities.prefix(3), says: ([Districts.shown(team.area)] + team.activities).filter { !$0.isEmpty }.dotted())
    }

    /// "보드게임 카페"처럼 한 줄의 큰 글자로는 너무 긴 말은 띄어 쓴 자리에서 두 줄로 나눈다. 큰 글자들 사이에 작은 글을 남기지 않는다.
    private static func split(_ word: String) -> [String] {
        let parts = word.split(separator: " ").map(String.init)
        return word.count > 5 && parts.count == 2 && parts.allSatisfy { $0.count <= 5 } ? parts : [word]
    }

    private static func spot(of plan: TeamPlan) -> [String] {
        guard let place = plan.place else { return [] }
        if case .area(let name, _, _) = place { return [Districts.short(name)] }
        return [bigLabel("어디든")]
    }

    /// "토요일6시"를 요일과 시각 두 줄로 나눈다. 다른 말에서는 나눌 자리가 달라서 큰 글자를 쓰지 않는다.
    static func rows(_ when: String) -> [String] {
        guard BigWords.isEnglish, let cut = when.firstIndex(where: \.isNumber), cut != when.startIndex else { return [] }
        return [String(when[..<cut]).trimmingCharacters(in: .whitespaces), String(when[cut...])]
    }
}

/// 두 사람의 사진이 화면 끝에 닿아 엇갈려 놓이고, 남은 두 자리에 언제와 뭐 하는지가 큰 글자로 들어간다. 사진을 누르면 그 사람이 앞으로 나와 소개한다.
/// 사진 두 장을 길게 반씩 나란히 세우지 않는다 (2027-01-01 사용자: "이런 구성이 너무 구려").
struct CrossedPair: View {
    let members: [MatchPerson]
    let facts: CollageFacts
    /// 큰 시각이 시작하는 높이. 화면 맨 위까지 차는 둘러보기에서만 있다.
    var clear: CGFloat = 0
    /// 화면 맨 위의 시계가 읽히게 사진 위쪽을 물들이는 높이. 0이면 화면 중간에 놓인 것이라 위쪽 모서리도 둥글다.
    var shade: CGFloat = 0
    var away: CGFloat = 0
    /// 사진이 글자보다 얼마나 늦게 들어오는지(Rise.at)
    var photosFrom = 0.0
    @Environment(\.vibe) private var vibe
    @Environment(\.accessibilityReduceMotion) private var calm
    /// 앞으로 나와 소개하는 사람
    @State private var focus: Int?
    @AppStorage("reel.explore.knowsPhotos") private var knowsHow = false
    @Environment(\.nextTeam) private var nextTeam

    private let gap = VibePageMetrics.gap, edge = VibePageMetrics.edge

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            // 넘기는 동안 두 사진의 경계가 밀려난다.
            let middle: CGFloat = size.height * (0.5 + (calm ? 0 : max(-0.6, min(0.6, away)) * 0.34))
            let wide: CGFloat = size.width * 0.615, side: CGFloat = size.width - wide - gap
            let boxes = boxes(size: size, floor: size.height, middle: middle, wide: wide)
            ZStack(alignment: .topLeading) {
                Group {
                    column(facts.when, says: facts.time, size: CGSize(width: side - edge, height: max(0, middle - clear - gap)), from: 0.2)
                        .offset(x: wide + gap, y: clear)
                    column(facts.words, says: facts.says, size: CGSize(width: side - edge, height: max(0, size.height - middle - gap / 2 - 8 - (nextTeam == nil ? 0 : NextTeamButton.height + 20))), from: 0.5)
                        .offset(x: edge, y: middle + gap / 2 + 8)
                    if let nextTeam {
                        // 오른쪽 사진에 적힌 이름과 같은 줄에 선다.
                        NextTeamButton(action: nextTeam)
                            .frame(width: side - edge)
                            .rise(0.7, distance: 60)
                            .offset(x: edge, y: size.height - NextTeamButton.height - 16)
                    }
                }
                .opacity(focus == nil ? 1 : 0)
                .allowsHitTesting(focus == nil)
                ForEach(Array(members.prefix(2).enumerated()), id: \.element.id) { index, person in
                    photo(person, index: index, box: boxes[index])
                        // 작아진 사진이 늘 위에 있다. 나란히 있을 때는 겹치지 않아서 차례가 바뀌어도 보이지 않는다.
                        .zIndex(focus == nil || focus == index ? 0 : 1)
                }
            }
        }
        .foregroundStyle(.white)
        .onChange(of: abs(away) > 0.7) { _, isGone in if isGone { focus = nil } }
        .accessibilityElement(children: .contain)
    }

    // MARK: 사진

    private struct Box { var rect: CGRect, corners: RectangleCornerRadii }

    private func boxes(size: CGSize, floor: CGFloat, middle: CGFloat, wide: CGFloat) -> [Box] {
        let round = VibePageMetrics.corner + 6
        if let focus {
            let big = Box(rect: CGRect(x: 0, y: 0, width: size.width, height: floor), corners: .init(topLeading: shade > 0 ? 0 : round, bottomLeading: round, bottomTrailing: round, topTrailing: shade > 0 ? 0 : round))
            let width: CGFloat = size.width * 0.25, height: CGFloat = width * 1.26
            let small = Box(rect: CGRect(x: size.width - edge - width, y: floor - edge - height, width: width, height: height),
                            corners: .init(topLeading: 22, bottomLeading: 22, bottomTrailing: 22, topTrailing: 22))
            return focus == 0 ? [big, small] : [small, big]
        }
        // 화면 끝에 닿는 모서리는 각지고, 안쪽 모서리만 둥글다.
        return [Box(rect: CGRect(x: 0, y: 0, width: wide, height: middle - gap / 2), corners: .init(bottomTrailing: round, topTrailing: shade > 0 ? 0 : round)),
                Box(rect: CGRect(x: size.width - wide, y: middle + gap / 2, width: wide, height: floor - middle - gap / 2), corners: .init(topLeading: round, bottomLeading: round))]
    }

    private func photo(_ person: MatchPerson, index: Int, box: Box) -> some View {
        let shape = UnevenRoundedRectangle(cornerRadii: box.corners, style: .continuous)
        let isBig = focus == index, isSmall = focus != nil && !isBig, tone = vibe ?? .green
        return ZStack {
            if let photo = person.photo {
                VibePhoto(image: photo, corner: 0)
            } else {
                tone.well
                Letters(word: person.name.posterName, axis: .horizontal, gap: 5, isStill: true)
                    .frame(maxHeight: isSmall ? 40 : 130)
                    .padding(isSmall ? 12 : 26)
            }
        }
        .overlay {
            // 소개 글 뒤로만 화면 색이 올라온다.
            LinearGradient(stops: [.init(color: tone.ground.opacity(0), location: 0.56), .init(color: tone.ground.opacity(0.58), location: 0.78), .init(color: tone.ground, location: 1)], startPoint: .top, endPoint: .bottom)
                .opacity(isBig ? 1 : 0)
        }
        .overlay(alignment: .top) {
            // 밝은 사진 위에서도 시계가 읽힌다.
            if shade > 0, index == 0 || isBig { LinearGradient(colors: [tone.ground.opacity(0.75), tone.ground.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: shade).opacity(isSmall ? 0 : 1) }
        }
        .overlay(alignment: .bottomLeading) {
            if isBig {
                story(person).padding(.leading, edge + 4).padding(.trailing, box.rect.width * 0.25 + edge * 2).padding(.bottom, edge + 4).transition(.opacity)
            } else if !isSmall {
                // 사진이 없으면 이름이 이미 칸을 채우고 있다.
                PhotoLabel(name: person.photo == nil ? "" : person.name, age: person.age, isAI: person.isAIPhoto, hasOtherAI: person.hasOtherAIPhoto, line: person.photo == nil && person.age > 0 ? tr("만 \(person.age)세") : "", height: max(28, min(46, box.rect.height * 0.16)))
                    .transition(.opacity)
            }
        }
        .frame(width: box.rect.width, height: box.rect.height)
        .clipShape(shape)
        // 큰 사진 위에 놓인 작은 사진은 바탕색 틈으로 갈라 놓는다.
        .background { if isSmall { shape.fill(tone.ground).padding(-6) } }
        .contentShape(shape)
        .onTapGesture {
            Haptic.select()
            // 누르는 법을 알았으니 안내 글을 거둔다.
            withAnimation(.smooth(duration: 0.5)) { knowsHow = true }
            withAnimation(calm ? .easeOut(duration: 0.25) : .smooth(duration: 0.75)) { focus = isBig ? nil : index }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([person.name, person.age > 0 ? tr("만 \(person.age)세") : "", person.bio, person.tags.dotted(), person.aiNote].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .rise(photosFrom + (index == 0 ? 0.05 : 0.35), distance: 96)
        .offset(x: box.rect.minX, y: box.rect.minY)
    }

    private func story(_ person: MatchPerson) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            NameWord(text: person.age > 0 ? "\(person.name) \(person.age)" : person.name, height: 54).padding(.bottom, 4)
            if !person.bio.isEmpty { Text(person.bio).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true) }
            if !person.tags.isEmpty { Text(person.tags.prefix(4).dotted()).font(.subheadline.weight(.semibold)).opacity(0.9) }
            if !person.aiNote.isEmpty { Text(person.aiNote).font(.footnote.weight(.semibold)).opacity(0.9) }
        }
        .multilineTextAlignment(.leading)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    // MARK: 남은 두 자리

    /// 줄마다 자리의 너비를 채우는 큰 글자들. 글자가 많은 줄은 낮고 적은 줄은 높아서 획의 굵기가 비슷하다. 자리가 모자라면 다 같이 낮아진다.
    private func column(_ words: [String], says: String, size: CGSize, from: Double) -> some View {
        let gap: CGFloat = 9
        let lines = words.map { word -> (units: CGFloat, height: CGFloat) in
            let units = word.reduce(CGFloat(0)) { $0 + Glyph.width(String($1)) }, one = size.width / max(units, 1.9)
            // 한 글자가 너무 가늘어지는 말은 굵은 보통 글자로 쓴다.
            return one < (word.contains { BlockWord.isSquare(String($0)) } ? 19 : 12.5) ? (0, 52) : (units, min(112, one * 2.35))
        }
        let all = lines.reduce(CGFloat(0)) { $0 + $1.height }, scale = min(1, max(0, size.height - gap * CGFloat(max(words.count - 1, 0))) / max(all, 1))
        return VStack(alignment: .leading, spacing: gap) {
            ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                Group {
                    if lines[index].units > 0 {
                        Letters(word: word, axis: .horizontal, gap: 4, isStill: true).frame(maxWidth: lines[index].units * 62)
                    } else {
                        Text(word).font(.title2.weight(.heavy)).foregroundStyle((vibe ?? .green).ink).lineLimit(2).minimumScaleFactor(0.5)
                    }
                }
                .frame(height: lines[index].height * scale)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(says)
        .rise(from, distance: 60)
    }
}
