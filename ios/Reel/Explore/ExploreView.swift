import SwiftUI

// 둘러보기 (2026-12-25 새 기획, 노션 "날짜·시간·지역·활동 기반 규칙 추천 및 스크롤 탐색"). 공개한 약속 화면에서 들어온다.
//   우리가 공개한 약속과 시간·지역이 맞는 팀들을 한 장씩 위로 넘겨 보고(TeamWall), 마음에 들면 신청한다.
//   사진 옆에는 그 팀과 만나면 정해지는 조건(겹치는 시간, 지역, 같이 할 것)이 큰 글자로 보인다.
//   둘러보려면 공개된 우리 약속이 있어야 한다. 없으면 지금 할 일을 하나만 보여 준다(BrowseGate).
// 2026-12-22에 만든 "관심 있음·없음으로 밀기"는 새 기획에서 빠졌다: 신청해 둔 팀은 카드에 그대로 표시되고, 여러 팀에 신청할 수 있다.

/// 둘러보는 중인 것. 다른 탭에 다녀와도 보던 카드가 그대로 있게 앱 상태(AppStore)에 둔다.
struct ExploreState {
    /// 무엇으로 찾은 목록인지. 하나라도 바뀌면 처음부터 다시 찾는다.
    struct Query: Equatable {
        var team: UUID
        var plan: TeamPlan
        var activities: Set<MeetActivity>
    }

    /// 기준으로 고른 내 팀. 공개된 약속이 여럿일 때만 고른다.
    var base: UUID?
    /// 이 가운데 하나라도 하는 팀만 본다. 비어 있으면 모두 본다.
    var activities: Set<MeetActivity> = []
    var query: Query?
    /// nil이면 아직 불러오지 않았다.
    var teams: [CandidateTeam]?
    /// 더 있으면 다음 묶음을 부를 때 넘길 값
    var next: String?
    /// 지금 가운데 있는 팀
    var shown: String?
    /// 목록에서 팀이 빠진 횟수
    private(set) var cuts = 0
    var loadedAt = Date.distantPast

    mutating func remove(team: String) { remove { $0.id == team } }
    /// 이 사람이 있는 팀을 모두 뺀다(차단했을 때).
    mutating func remove(person: String) { remove { $0.members.contains { $0.id == person } } }

    /// 보던 팀이 빠지면 그 자리에 오는 팀을 보여 준다.
    private mutating func remove(where isGone: (CandidateTeam) -> Bool) {
        guard let old = teams else { return }
        let left = old.filter { !isGone($0) }
        guard left.count < old.count else { return }
        cuts += 1
        if let place = old.firstIndex(where: { $0.id == shown }), isGone(old[place]) {
            shown = left.isEmpty ? nil : left[min(old[..<place].filter { !isGone($0) }.count, left.count - 1)].id
        }
        teams = left
    }
}

extension AppStore {
    /// 둘러볼 수 있는 내 팀들: 약속이 공개돼 있다. 네 명이 모두 동의해 1만 원을 맡길 차례인 팀은 그 일이 먼저라 뺀다.
    var browsable: [TeamSlot] { slots.filter { $0.isPublic && $0.agreed == nil } }
    /// 둘러보던 팀이 막 네 명의 동의를 얻었는지. 그러면 말없이 다른 팀의 목록으로 바꾸지 않고 그 소식부터 보여 준다(BrowseGate).
    private var hasJustAgreed: Bool { explore.query.flatMap { slot($0.team) }?.agreed != nil }
    /// 지금 둘러보는 기준이 되는 내 팀
    var browsing: TeamSlot? {
        let all = browsable
        return hasJustAgreed ? nil : all.first { $0.id == explore.base } ?? all.first { $0.id == activeID } ?? all.first
    }
    /// 지금 찾아야 할 것
    var exploreQuery: ExploreState.Query? {
        browsing.flatMap { slot in slot.plan.map { ExploreState.Query(team: slot.id, plan: $0, activities: explore.activities) } }
    }

    /// 맞는 팀들을 처음부터 다시 불러온다. 같은 조건으로 다시 부르는 것이면 보고 있던 만큼은 한꺼번에 채워서 보던 카드가 사라지지 않게 한다.
    func loadMatches() async throws {
        guard let query = exploreQuery else { return }
        let count = max(1, explore.query == query ? explore.teams?.count ?? 0 : 0)
        var found: [CandidateTeam] = [], next: String?
        repeat {
            let page = try await meet.matchingTeams(team: query.team.uuidString, activities: query.activities, next: next)
            found = joined(found, page.teams)
            next = page.next
        } while next != nil && found.count < count
        // 기다리는 사이 조건이 바뀌었으면 버린다. 새 조건으로 다시 불린다.
        guard !Task.isCancelled, exploreQuery == query else { return }
        if explore.query != query { explore.shown = nil }
        explore.query = query
        explore.teams = found
        explore.next = next
        explore.loadedAt = .now
        if !found.contains(where: { $0.id == explore.shown }) { explore.shown = found.first?.id }
    }

    /// 다음 묶음을 이어 붙인다. 못 불러오면 그대로 두고, 카드를 더 넘길 때 다시 부른다.
    func loadMoreMatches() async {
        guard let query = explore.query, let next = explore.next else { return }
        guard let page = try? await meet.matchingTeams(team: query.team.uuidString, activities: query.activities, next: next),
              explore.query == query, explore.next == next else { return }
        explore.teams = joined(explore.teams ?? [], page.teams)
        explore.next = page.next
    }

    /// 두 번 온 팀, 차단한 사람이 있는 팀, 이미 만나기로 한 팀은 뺀다.
    private func joined(_ old: [CandidateTeam], _ new: [CandidateTeam]) -> [CandidateTeam] {
        let known = Set(old.map(\.id) + slots.compactMap { $0.match.room?.other.id }), gone = Set(blocked.map(\.id))
        return old + new.filter { team in !known.contains(team.id) && !team.members.contains { gone.contains($0.id) } }
    }
}

struct ExploreView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var failure: String?
    /// 첫 카드가 그려졌는지. 그때까지는 불러오는 중으로 보인다: 글과 단추만 먼저 뜨고 카드가 나중에 튀어나오지 않게.
    @State private var isShown = false
    /// 넘긴 정도. 화면 색이 이만큼 물든다.
    @State private var page: CGFloat = 0
    /// 떠 있는 창. 어느 내 팀의 일인지 함께 적어 둔다: 창을 보는 사이에 둘러보는 기준이 다른 팀으로 바뀔 수 있다.
    private enum Opened: Identifiable {
        case apply(CandidateTeam, from: UUID)
        /// 신청 현황 창과, 거기서 처음 보여 줄 신청
        case check(TeamApplication, of: UUID)
        var id: String {
            switch self {
            case .apply(let team, let slot): "apply-\(team.id)-\(slot)"
            case .check(let one, let slot): "check-\(one.id)-\(slot)"
            }
        }
    }
    @State private var opened: Opened?
    /// 신청 현황 창을 보는 사이에 네 명이 모두 동의한 내 팀. 창이 내려간 뒤에 그 팀을 연다.
    @State private var agreed: UUID?

    /// 이보다 오래된 목록은 앱으로 돌아왔을 때 새로 받는다.
    private static let shelfLife: TimeInterval = 600

    private struct Trigger: Equatable {
        var query: ExploreState.Query?
        var isActive: Bool
    }

    /// 지금 조건으로 찾은 팀들
    private var teams: [CandidateTeam]? { store.explore.query == store.exploreQuery ? store.explore.teams : nil }
    /// 팀을 불러오는 중이거나, 불러온 첫 카드를 아직 그리는 중이다.
    private var isLoading: Bool {
        guard store.browsing != nil else { return false }
        guard let teams else { return failure == nil }
        return !isShown && !teams.isEmpty
    }

    /// 팀을 불러오는 동안에도 첫 팀의 색이라, 다 불러왔을 때 색이 튀지 않는다.
    private var tone: Tone { Tone.at(page: page, count: teams?.count ?? 0) }

    var body: some View {
        ZStack {
            // 넘기는 손가락을 따라 이미 조금씩 바뀌는 색이다. 여기서 또 늦추면 사진 아래의 그늘과 어긋난다.
            Ground(tone: tone, seconds: 0).ignoresSafeArea()
            Group {
                if let mine = store.browsing {
                    if let teams {
                        if teams.isEmpty { nobody(for: mine) } else {
                            MatchWall(teams: teams, mine: mine, page: $page, onApply: { opened = .apply($0, from: mine.id) }, onCheck: { opened = .check($0, of: mine.id) })
                                .onAppear { isShown = true }
                        }
                    } else if let failure {
                        BrowseNotice(title: tr("팀을 불러오지 못했어요"), detail: failure, word: poster("다시한번")) {
                            Button { Task { await load() } } label: { OnboardingSecondaryLabel(title: tr("다시 시도")) }.onboardingSecondaryButton()
                        }
                    }
                } else {
                    BrowseGate()
                }
            }
            .transition(.opacity)
            if isLoading { ProgressView().tint(tone.ink).accessibilityLabel(tr("불러오는 중")).transition(.opacity) }
            top
        }
        .animation(.smooth(duration: 0.35), value: teams?.isEmpty)
        .animation(.smooth(duration: 0.35), value: failure)
        .animation(.smooth(duration: 0.35), value: isLoading)
        .animation(.smooth(duration: 0.35), value: store.browsing?.id)
        .foregroundStyle(.white)
        .environment(\.vibe, tone)
        .task(id: Trigger(query: store.exploreQuery, isActive: scenePhase == .active)) {
            guard scenePhase == .active, store.exploreQuery != nil else { return }
            if teams == nil {
                isShown = false
                await load()
            } else if teams?.isEmpty == true || store.explore.loadedAt.addingTimeInterval(Self.shelfLife) < .now {
                try? await store.loadMatches()
            }
        }
        .sheet(item: $opened, onDismiss: { if let team = agreed { agreed = nil; store.open(team: team) } }) { opened in
            switch opened {
            case .apply(let team, let slot): ApplySheet(slot: slot, other: team)
            case .check(let one, let slot): ApplicationsView(slot: slot, first: one.id) { agreed = slot }
            }
        }
    }

    private func load() async {
        failure = nil
        do { try await store.loadMatches() } catch {
            guard !Task.isCancelled else { return }
            failure = error.meetMessage(tr("연결을 확인하고 다시 시도해 주세요."))
        }
    }

    // MARK: 위쪽

    /// 돌아가면 우리 팀에 할 일이 있는지(확인할 약속, 수락한 친구, 들어온 신청, 새로 열린 방). 다음 약속을 고르는 팀은 세지 않는다.
    /// 화면을 읽어 주는 사람에게만 알린다. 뒤로 단추에 점을 찍으면 까닭을 알 수 없다 (2027-01-01 사용자: "저 점이 왜 있는지 모르겠음").
    private var hasNews: Bool { store.slots.contains { $0.headline.needsMe && !$0.isBlank && $0.idle == nil } }

    private var top: some View {
        HStack(spacing: 8) {
            Button { store.isExploring = false } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                    .onboardingGlass(in: Circle())
            }
            .buttonStyle(TapStyle())
            .accessibilityLabel(tr("뒤로"))
            .accessibilityValue(hasNews ? tr("새 알림이 있어요") : "")
            Spacer(minLength: 0)
            if store.browsing != nil {
                ActivityFilter().transition(.opacity)
            }
        }
        .overlay {
            // 팀을 보는 동안에는 사진과 큰 글자만 둔다. 약속은 오른쪽 위 단추에서 바꾼다.
            if let mine = store.browsing, teams?.isEmpty != false { BaseMenu(mine: mine) { Text(Self.title(of: mine)).font(.headline) }.padding(.horizontal, 52).transition(.opacity) }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// "12월 29일 약속에 맞는 팀"
    static func title(of slot: TeamSlot) -> String {
        guard let day = slot.plan?.day else { return tr("탐색") }
        return tr("\(day.formatted(.inApp.month().day())) 약속에 맞는 팀")
    }

    // MARK: 맞는 팀이 없을 때

    @ViewBuilder private func nobody(for mine: TeamSlot) -> some View {
        if store.explore.activities.isEmpty {
            BrowseNotice(title: tr("아직 맞는 팀이 없어요"), detail: tr("시간을 늘리거나 지역을 넓히면\n더 많은 팀을 만날 수 있어요."), showsCards: true, word: poster("아직은")) {
                OnboardingPrimaryButton(title: tr("약속 수정하기")) { store.startPost(team: mine.id) }
            }
        } else {
            BrowseNotice(title: tr("고른 활동을 하는 팀이 없어요"), detail: tr("다른 활동도 함께 보면\n맞는 팀이 있을 수 있어요."), showsCards: true, word: poster("아직은")) {
                OnboardingPrimaryButton(title: tr("모두 보기"), showsArrow: false) { store.explore.activities = [] }
            }
        }
    }
}

/// 오른쪽 위의 거르기: 고른 활동을 하는 팀만 본다. 거르는 중에는 파랗다.
private struct ActivityFilter: View {
    @Environment(AppStore.self) private var store

    @Environment(\.vibe) private var vibe
    private var isOn: Bool { !store.explore.activities.isEmpty }

    var body: some View {
        Menu {
            // 공개한 약속이 둘 이상이면 어느 약속에 맞는 팀을 볼지도 여기서 고른다.
            if store.browsable.count > 1 {
                Section(tr("둘러볼 약속")) {
                    ForEach(store.browsable) { slot in
                        Toggle(isOn: Binding { slot.id == store.browsing?.id } set: { _ in store.explore.base = slot.id }) {
                            Text(slot.title)
                            Text(slot.plan?.whenText ?? "")
                        }
                    }
                }
            }
            Section(tr("같이 하고 싶은 것")) {
                ForEach(MeetActivity.allCases) { activity in
                    Toggle(isOn: Binding { store.explore.activities.contains(activity) } set: { on in
                        if on { store.explore.activities.insert(activity) } else { store.explore.activities.remove(activity) }
                    }) { Label(activity.title, systemImage: activity.icon) }
                }
            }
            if isOn { Button(tr("모두 보기"), systemImage: "arrow.counterclockwise") { store.explore.activities = [] } }
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.body.weight(.semibold))
                .foregroundStyle(isOn ? vibe?.deep ?? .white : .white)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
                .onboardingGlass(in: Circle(), selected: isOn)
        }
        // 여럿을 이어서 고를 수 있게 메뉴를 열어 둔다.
        .menuActionDismissBehavior(.disabled)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityLabel(tr("활동으로 거르기"))
        .accessibilityValue(MeetActivity.allCases.filter(store.explore.activities.contains).map(\.title).dotted())
    }
}

/// 어느 약속에 맞는 팀들인지. 공개된 약속이 둘 이상이면 눌러서 고른다.
private struct BaseMenu<Title: View>: View {
    let mine: TeamSlot
    @ViewBuilder let title: Title
    @Environment(AppStore.self) private var store

    var body: some View {
        let all = store.browsable
        Group {
            if all.count > 1 {
                Menu {
                    ForEach(all) { slot in
                        Toggle(isOn: Binding { slot.id == mine.id } set: { _ in store.explore.base = slot.id }) {
                            Text(slot.title)
                            Text(slot.plan?.whenText ?? "")
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        title
                        Image(systemName: "chevron.down").font(.caption2.weight(.heavy))
                    }
                    .foregroundStyle(.white)
                    .contentShape(Rectangle().inset(by: -14))
                }
                .accessibilityHint(tr("다른 약속으로 바꿔요"))
            } else {
                title.accessibilityAddTraits(.isHeader)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

// MARK: - 한 장씩 넘겨 보기

/// 맞는 팀들. 우리와 겹치는 조건과, 신청하거나 신청 현황을 보는 단추가 함께 있다.
private struct MatchWall: View {
    let teams: [CandidateTeam]
    let mine: TeamSlot
    @Binding var page: CGFloat
    let onApply: (CandidateTeam) -> Void
    let onCheck: (TeamApplication) -> Void
    @Environment(AppStore.self) private var store
    /// 사진을 눌러 봤는지. 그 전에는 단추 위에 안내가 있다.
    @AppStorage("reel.explore.knowsPhotos") private var knowsHow = false

    var body: some View {
        @Bindable var state = store
        GeometryReader { proxy in
            TeamWall(teams: teams, shown: $state.explore.shown, cuts: store.explore.cuts, page: $page, insets: proxy.safeAreaInsets, onNearEnd: { await store.loadMoreMatches() }) { team, away, insets in
                // 이미 신청이 오간 팀이면 어디까지 왔는지 보러 간다. 날짜도 신청할 때의 날이다.
                let one = mine.application(with: team.id)
                let terms = one?.terms ?? team.plan.flatMap { mine.plan?.overlap(with: $0) }
                TeamSpread(team: team, terms: terms, insets: insets, away: away, hint: knowsHow ? "" : tr("사진을 누르면 소개가 나와요")) {
                    VibePill(button: VibeButton(title: one == nil ? tr("신청하기") : tr("신청 현황 보기")) { if let one { onCheck(one) } else { onApply(team) } }, isTall: true, symbol: one == nil ? "arrow.up.right" : nil)
                        .animation(.smooth(duration: 0.35), value: one != nil)
                }
            }
            .ignoresSafeArea()
        }
    }
}

// MARK: - 둘러볼 수 없을 때

/// 공개된 우리 약속이 없어서 아직 둘러볼 수 없다. 내 팀들이 어디까지 왔는지 보고, 둘러보기에 가장 가까운 일 하나만 보여 준다.
private struct BrowseGate: View {
    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var onboarding

    /// 보고 있던 팀부터 살펴본다.
    private func first(_ fits: (TeamSlot) -> Bool) -> TeamSlot? { ([store.activeSlot] + store.slots).first(where: fits) }

    var body: some View {
        if let slot = first({ $0.agreed != nil }), let other = slot.agreed?.other {
            BrowseNotice(title: tr("네 명이 모두\n동의했어요!"), detail: tr("\(other.name) 팀과의 약속을 마저 확정해 주세요."), showsCards: true, word: poster("넷다좋아")) {
                VStack(spacing: 4) {
                    OnboardingPrimaryButton(title: tr("이어서 하기")) { store.open(team: slot.id) }
                    // 공개된 약속이 또 있으면 그 약속으로는 계속 둘러볼 수 있다.
                    if !store.browsable.isEmpty { QuietButton(title: tr("다른 약속으로 둘러보기")) { store.explore.query = nil } }
                }
            }
        } else if let slot = first({ $0.plan != nil && $0.approval == .needsMe && $0.match.room == nil && $0.ending == nil }) {
            BrowseNotice(title: slot.reviewText, detail: tr("확인해서 공개하면\n맞는 팀을 둘러볼 수 있어요."), showsCards: true, word: poster("약속")) {
                OnboardingPrimaryButton(title: tr("약속 확인하기")) { store.open(team: slot.id) }
            }
        } else if let slot = first(\.canPost) {
            BrowseNotice(title: tr("약속을 올리면\n맞는 팀이 보여요"), detail: tr("친구와 잡은 약속의 시간과 지역이\n맞는 팀을 보여 드려요."), showsCards: true, word: poster("약속")) {
                OnboardingPrimaryButton(title: tr("약속 올리기")) { store.startPost(team: slot.id) }
            }
        } else if let slot = first({ $0.plan != nil && $0.approval == .waitsForMate && $0.match.room == nil && $0.ending == nil }) {
            BrowseNotice(title: slot.plan?.asksDay == true ? tr("\(slot.inviter?.name ?? tr("팀원")) 님이 날짜를 고르고 있어요") : tr("\(slot.inviter?.name ?? tr("팀원")) 님의 확인을\n기다리고 있어요"), detail: tr("약속이 공개되면\n맞는 팀을 둘러볼 수 있어요."), showsCards: true, word: poster("약속"), isWaiting: true) {
                OnboardingPrimaryButton(title: tr("우리 약속 보기")) { store.open(team: slot.id) }
            }
        } else if let slot = first({ $0.waitsForHost && $0.ending == nil }) {
            BrowseNotice(title: tr("\(slot.inviter?.name ?? "") 님이\n약속을 정하고 있어요"), detail: tr("약속이 공개되면\n맞는 팀을 둘러볼 수 있어요."), showsCards: true, word: poster("약속"), isWaiting: true) {
                OnboardingPrimaryButton(title: tr("우리 팀 보기")) { store.open(team: slot.id) }
            }
        } else if let slot = first({ $0.ending == nil && $0.inviter == nil && !$0.isBlank }) {
            BrowseNotice(title: slot.headline.needsMe ? tr("팀이 되면\n맞는 팀이 보여요") : tr("친구의 답을\n기다리고 있어요"),
                         detail: tr("팀이 돼서 약속을 올리면\n시간과 지역이 맞는 팀을 보여 드려요."), showsCards: true, word: poster("친구")) {
                OnboardingPrimaryButton(title: tr("우리 팀 보기")) { store.open(team: slot.id) }
            }
        } else if store.canAddTeam {
            BrowseNotice(title: tr("친구와 약속이 있나요?"), detail: tr("친구와 팀을 만들어 약속을 올리면\n시간과 지역이 맞는 팀을 보여 드려요."), showsCards: true, word: poster("친구")) {
                OnboardingPrimaryButton(title: tr("친구 초대하기")) { onboarding.startNewTeam(in: store) }
            }
        } else {
            BrowseNotice(title: tr("지금은 둘러볼 약속이 없어요"), detail: tr("팀은 \(AppStore.teamLimit)개까지예요. 만남을 마친 팀부터\n새 약속을 올릴 수 있어요."), showsCards: true, word: poster("다음에")) {
                OnboardingPrimaryButton(title: tr("우리 팀 보기")) { store.open(team: store.activeID) }
            }
        }
    }
}
