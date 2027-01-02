import SwiftUI

// S1-C Discovery: 우리 약속 하나에 맞는 상대 팀들을 한 장씩 위로 넘겨 보고 신청한다.
// 넘기는 화면(Vibe/TeamWall)과 확인 창은 우리 앱의 둘러보기(Explore)와 같은 것이고, 자료와 요청은 PlanFlowStore가 맡는다.
// Hard filters are server-enforced; activity/region narrowing is the
// server `p_filter` (cursor restarts on change).
// AI-generated photos always carry a visible label (PP-OD-14-S2).

extension DiscoveryFilter: Hashable {
    func hash(into hasher: inout Hasher) { hasher.combine(activityCode); hasher.combine(regionLabel) }
}

struct ServerDiscoveryView: View {
    @Bindable var store: FormationHomeStore
    let basisPlan: PlanSummary
    @State private var filter = DiscoveryFilter.none
    /// 이 화면에서 한 번이라도 불러왔는지. 그 전에는 지난번에 받아 둔 목록을 보여 주지 않는다: 차단했거나 사진을 거둔 팀이 남아 있을 수 있다.
    @State private var hasEntered = false
    /// 넘기는 줄에 놓인 팀들과, 지금 보고 있는 팀
    @State private var teams: [CandidateTeam] = []
    @State private var shown: String?
    /// 목록을 통째로 다시 받는 동안 기억해 두는, 보던 팀
    @State private var kept: String?
    @State private var cuts = 0
    /// 넘긴 정도. 화면 색이 이만큼 물든다.
    @State private var page: CGFloat = 0
    /// 사진을 눌러 봤는지. 그 전에는 단추 위에 안내가 있다.
    @AppStorage("reel.explore.knowsPhotos") private var knowsHow = false
    @State private var photos = PhotoBook()
    /// 다시 허락받아야 하는 사진들. 앱에 돌아왔을 때 이미 받아 둔 것이 모두 여기에 들어간다.
    @State private var stale: Set<UUID> = []
    /// 보고 있는 팀의 사진이 왔다. 그때까지는 불러오는 중으로 보인다: 빈 자리에 사진이 나중에 튀어나오지 않게.
    @State private var hasPhotos = false
    /// 신청 확인 창을 띄운 카드와, 신청 현황을 보러 간 신청
    @State private var asked: DiscoveryCard?
    @State private var checked: UUID?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    private var flow: PlanFlowStore { store.planFlow }
    private var discovery: PlanFlowStore.DiscoveryState { flow.discovery }
    private var isMine: Bool { hasEntered && discovery.basisPlanId == basisPlan.id }
    private var cards: [DiscoveryCard] { isMine ? discovery.cards : [] }
    private var found: [CandidateTeam] {
        cards.map { card in CandidateTeam(card) { photos.image($0, from: flow.cachedPhoto(photoId: $0, basisPlanId: basisPlan.id, opponentPlanId: card.planId)) } }
    }
    private var isLoading: Bool { teams.isEmpty ? !isMine || discovery.isLoading || !discovery.hasLoaded : !hasPhotos }
    /// 팀을 불러오는 동안에도 첫 팀의 색이라, 다 불러왔을 때 색이 튀지 않는다.
    private var tone: Tone { Tone.at(page: page, count: teams.count) }

    var body: some View {
        ZStack {
            Group {
                if isLoading { ProgressView().tint(tone.ink).accessibilityLabel(tr("불러오는 중")) } else if teams.isEmpty { nobody } else { wall }
            }
            .transition(.opacity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.smooth(duration: 0.35), value: teams.isEmpty)
        .animation(.smooth(duration: 0.35), value: isLoading)
        // 팀을 보는 동안에는 날짜가 팀마다의 시각 위에 있다.
        .navigationTitle(isLoading || teams.isEmpty ? tr("\(basisPlan.startsAt.formatted(.inApp.month().day())) 약속에 맞는 팀") : "")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { narrowing } }
        .navigationDestination(item: $checked) { ServerApplicationDetailView(store: store, teamId: basisPlan.teamId, applicationId: $0) }
        .sheet(item: $asked) { ServerApplySheet(store: store, basisPlan: basisPlan, card: $0) }
        .modifier(ServerGround(tone: tone, isLive: true))
        // 차단했거나 계정이 바뀌어 받아 둔 것을 모두 버렸다. 그 전에 연 확인 창에 옛 팀이 남지 않게 닫는다.
        .onChange(of: flow.photoCacheEpoch) { asked = nil }
        // 들어올 때마다, 신청 현황을 보고 돌아왔을 때도 다시 읽는다. 돌아온 것이면 보던 카드는 그대로 둔다.
        .task {
            if isMine, !discovery.cards.isEmpty { await recheck() } else { hasEntered = true; await load() }
            await findApplications()
        }
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await recheck() } } }
        .onChange(of: found, initial: true) { _, found in settle(found) }
        .task(id: PhotoTurn(shown: shown, ids: cards.map(\.planId), stale: stale.isEmpty)) { await loadPhotos() }
        // 사진이 오래 걸리면 기다리지 않고 팀부터 보여 준다.
        .task(id: teams.isEmpty || hasPhotos) {
            guard !teams.isEmpty, !hasPhotos, (try? await Task.sleep(for: .seconds(2.5))) != nil else { return }
            hasPhotos = true
        }
    }

    // MARK: 한 팀씩

    private var wall: some View {
        GeometryReader { proxy in
            TeamWall(teams: teams, shown: $shown, cuts: cuts, page: $page, insets: proxy.safeAreaInsets, onNearEnd: { await flow.loadMoreDiscovery() }) { team, away, insets in
                let card = card(of: team), one = card.flatMap(application(with:)), terms = card.map { TeamPlan($0.termsPreview) }
                TeamSpread(team: team, terms: terms, insets: insets, bar: 18, away: away, hint: hint(for: team)) {
                    // 이미 신청이 오간 팀이면 어디까지 왔는지 보러 간다.
                    // 식별자는 저장소의 검사가 글자 그대로 찾으므로 두 단추를 따로 적는다.
                    ZStack {
                        if let one {
                            VibePill(button: VibeButton(title: tr("신청 현황 보기")) { checked = one.id }, isTall: true)
                                .accessibilityIdentifier("foundation-discovery-status")
                                .transition(.opacity)
                        } else {
                            VibePill(button: VibeButton(title: tr("신청하기")) { asked = card }, isTall: true, symbol: "arrow.up.right")
                                .accessibilityIdentifier("foundation-discovery-card")
                                .transition(.opacity)
                        }
                    }
                    .animation(.smooth(duration: 0.35), value: one != nil)
                }
            }
            .ignoresSafeArea()
        }
        .overlay(alignment: .top) {
            if discovery.failure != nil {
                failureRow { Task { if discovery.hasMore { await flow.loadMoreDiscovery() } else { await flow.refreshDiscovery() } } }
                    .padding(.horizontal, 18)
                    .background(tone.plate, in: Capsule())
                    .padding(.top, 6)
                    .transition(.opacity)
            }
        }
    }

    private func hint(for team: CandidateTeam) -> String {
        if !knowsHow { return tr("사진을 누르면 소개가 나와요") }
        return teams.count > 1 && team.id == teams.last?.id && !discovery.hasMore ? tr("여기까지예요. 새 팀이 오면 알려 드릴게요.") : ""
    }

    private func card(of team: CandidateTeam) -> DiscoveryCard? { cards.first { $0.id.uuidString == team.id } }

    private func application(with card: DiscoveryCard) -> ApplicationDetail? {
        flow.applicationDetails.values.first { $0.myPlanId == basisPlan.id && $0.opponentPlanId == card.planId && !$0.summary.status.isEnded }
    }

    /// 새로 받은 목록을 카드 줄에 놓는다. 보던 팀이 빠졌으면 그 자리에 오는 팀을 보여 준다.
    private func settle(_ new: [CandidateTeam]) {
        photos.keep(Set(cards.flatMap(\.members).flatMap(\.photos).map(\.id)))
        let old = teams.map(\.id), ids = new.map(\.id)
        guard old != ids else { teams = new; return }
        if new.isEmpty {
            kept = kept ?? shown
            shown = nil
        } else {
            if let now = shown ?? kept, ids.contains(now) { shown = now } else {
                let before = old.firstIndex { $0 == shown }.map { old[..<$0].filter(ids.contains).count } ?? 0
                shown = ids[min(before, ids.count - 1)]
            }
            kept = nil
            // 목록이 앞에서부터 달라졌으면 줄을 새로 만든다.
            if old.isEmpty { hasPhotos = false }
            if !ids.starts(with: old) || old.isEmpty { cuts += 1 }
        }
        teams = new
    }

    // MARK: 불러오기

    private func load() async { await flow.loadDiscovery(basisPlanId: basisPlan.id, filter: filter) }

    /// 이 약속으로 이미 신청이 오간 팀을 알아 둔다. 둘러보기 목록에는 그런 팀도 그대로 나오고, 누구와의 신청인지는 신청을 하나씩 읽어야 안다.
    private func findApplications() async {
        await flow.refreshApplications(teamId: basisPlan.teamId)
        for one in flow.applicationList(teamId: basisPlan.teamId).value ?? [] where !one.status.isEnded && one.status != .completed && flow.applicationDetails[one.id] == nil {
            await flow.refreshApplication(id: one.id)
            guard !Task.isCancelled else { return }
        }
    }

    /// 목록과 사진을 다시 확인한다. 그사이 차단했거나 사진을 거둔 팀이 남지 않게, 받아 둔 사진도 다시 허락받을 때까지 감춘다.
    private func recheck() async {
        guard isMine else { return }
        let held = cards.flatMap { card in card.members.flatMap(\.photos).map(\.id).filter { flow.cachedPhoto(photoId: $0, basisPlanId: basisPlan.id, opponentPlanId: card.planId) != nil } }
        if !held.isEmpty { hasPhotos = false }
        await flow.refreshDiscovery()
        stale = Set(held)
        if held.isEmpty { hasPhotos = true }
    }

    private struct PhotoTurn: Equatable { var shown: String?; var ids: [UUID]; var stale: Bool }

    /// 가운데 카드부터 양옆 두 장까지의 사진을 받는다. 다시 허락받을 사진이 있으면 나머지 카드의 것도 이어서 확인한다.
    private func loadPhotos() async {
        guard !cards.isEmpty else { return }
        let cards = cards, center = cards.firstIndex { $0.id.uuidString == shown } ?? 0
        for index in cards.indices.sorted(by: { abs($0 - center) < abs($1 - center) }) {
            for member in cards[index].members {
                for photo in member.photos where stale.contains(photo.id) || abs(index - center) <= 2 && photo.id == member.photos.first?.id {
                    await flow.loadPhoto(photoId: photo.id, basisPlanId: basisPlan.id, opponentPlanId: cards[index].planId, revalidate: stale.contains(photo.id))
                    guard !Task.isCancelled else { return }
                }
            }
            if index == center { hasPhotos = true }
        }
        stale = []
    }

    // MARK: 거르기

    private var narrowing: some View {
        Menu {
            Picker(tr("같이 하고 싶은 것"), selection: Binding { filter } set: { choose($0) }) {
                Text(tr("모두 보기")).tag(DiscoveryFilter.none)
                ForEach(basisPlan.activityCodes, id: \.self) { code in
                    let title = PlanCatalog.title(for: code)
                    Label(MeetActivity(rawValue: code)?.title ?? title, systemImage: MeetActivity(rawValue: code)?.icon ?? "sparkles").tag(DiscoveryFilter(activityCode: code))
                }
                if !basisPlan.anywhere { Label(TermsSnapshot.place(basisPlan.regionLabel), systemImage: "mappin.and.ellipse").tag(DiscoveryFilter(regionLabel: basisPlan.regionLabel)) }
            }
            Button(tr("새로 고침"), systemImage: "arrow.clockwise") { Task { await load() } }
        } label: {
            Image(systemName: "line.3.horizontal.decrease").foregroundStyle(filter == .none ? AnyShapeStyle(.primary) : AnyShapeStyle(.vibeInk))
        }
        .accessibilityLabel(tr("골라 보기"))
        .accessibilityValue(filter.activityCode.map { MeetActivity(rawValue: $0)?.title ?? $0 } ?? filter.regionLabel.map(TermsSnapshot.place) ?? tr("모두 보기"))
    }

    private func choose(_ new: DiscoveryFilter) {
        guard new != filter else { return }
        filter = new
        shown = nil
        Task { await load() }
    }

    // MARK: 보여 줄 팀이 없을 때

    @ViewBuilder private var nobody: some View {
        if discovery.failure?.isDefinitiveDenial == true {
            // 확정된 거절은 연결 문제가 아니다: 다시 시도하라고 하지 않는다.
            BrowseNotice(title: tr("더 이상 이용할 수 없어요"), detail: tr("이 약속으로는 더 이상 상대 팀을 둘러볼 수 없어요."), word: poster("다음에")) { goBack }
        } else if discovery.failure != nil {
            BrowseNotice(title: tr("팀을 불러오지 못했어요"), detail: tr("연결을 확인하고 다시 시도해 주세요."), word: poster("다시한번")) {
                Button { Task { await load() } } label: { OnboardingSecondaryLabel(title: tr("다시 시도")) }.onboardingSecondaryButton()
            }
        } else if let eligibility = discovery.eligibility, !eligibility.eligible {
            BrowseNotice(title: tr("아직 둘러볼 수 없어요"), detail: eligibility.text, word: poster("아직은")) { goBack }
        } else if filter != .none {
            BrowseNotice(title: tr("이 조건의 팀이 아직 없어요"), detail: tr("모두 보면 맞는 팀이 있을 수 있어요."), word: poster("아직은")) {
                OnboardingPrimaryButton(title: tr("모두 보기"), showsArrow: false) { choose(.none) }
            }
        } else {
            BrowseNotice(title: tr("아직 맞는 팀이 없어요"), detail: tr("조건이 맞는 팀이 약속을 올리면 여기에 보여요."), word: poster("아직은")) { goBack }
        }
    }

    private var goBack: some View {
        Button { dismiss() } label: { OnboardingSecondaryLabel(title: tr("우리 약속 보기")) }.onboardingSecondaryButton()
    }
}

extension DiscoveryEligibility {
    /// 무엇을 마치면 둘러볼 수 있는지. 팀원이 무엇을 덜 마쳤는지는 서버가 말해 주지 않는다.
    fileprivate var text: String {
        var lines = myReasons.map { reason in
            switch reason {
            case "PASS_REQUIRED": tr("본인인증을 마치면 탐색할 수 있어요.")
            case "FACE_VERIFICATION_REQUIRED": tr("얼굴 확인을 마치면 탐색할 수 있어요.")
            case "PHOTO_DISCLOSURE_OFF": tr("미팅 상대에게 프로필 사진 공개를 켜면 탐색할 수 있어요.")
            case "REAL_PHOTO_REQUIRED": tr("실제 사진이 한 장 이상 필요해요.")
            case "UNDERAGE", "AGE_UNVERIFIED": tr("만 19세 이상만 탐색할 수 있어요.")
            case "ACCOUNT_RESTRICTED": tr("계정 이용이 제한돼 탐색할 수 없어요.")
            default: tr("프로필을 마저 채우면 탐색할 수 있어요.")
            }
        }
        if !teammateEligible { lines.append(tr("팀원도 탐색 준비를 마쳐야 해요.")) }
        lines += basisReasons.map { reason in
            switch reason {
            case "BASIS_PLAN_NOT_PUBLISHED": tr("약속이 공개되면 탐색할 수 있어요.")
            case "BASIS_PLAN_EXPIRED": tr("약속 시간이 지나 탐색할 수 없어요.")
            default: tr("팀 상태 때문에 탐색할 수 없어요.")
            }
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - 신청하기

/// 이 팀과 언제 어디서 뭐 하는지, 얼마를 맡기는지 보고 신청하는 창. 신청하면 여기 보이는 조건에 동의한 것이 된다(OD-2).
struct ServerApplySheet: View {
    @Bindable var store: FormationHomeStore
    let basisPlan: PlanSummary
    let card: DiscoveryCard
    @State private var photos = PhotoBook()
    @State private var warning: String?
    /// 신청하는 중. 다 보내고 창이 내려갈 때까지 다시 누를 수 없다.
    @State private var isSending = false
    /// 신청해 보니 서버가 사라진 팀이라고 답했다.
    @State private var isRefused = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    private var flow: PlanFlowStore { store.planFlow }
    /// 창이 떠 있는 동안 그 팀이 약속을 바꾸면 새로 받은 내용을 보여 준다.
    private var latest: DiscoveryCard? { flow.discovery.cards.first { $0.planId == card.planId } }
    private var current: DiscoveryCard { latest ?? card }
    private var team: CandidateTeam {
        CandidateTeam(current) { photos.image($0, from: flow.cachedPhoto(photoId: $0, basisPlanId: basisPlan.id, opponentPlanId: card.planId)) }
    }
    private var slot: String { PlanFlowStore.Slot.apply(basisPlanId: basisPlan.id, targetPlanId: card.planId) }
    private var isBusy: Bool { isSending || flow.isBusy(slot) }
    /// 다시 읽어 보니 사라진 팀이다(내렸거나, 차단했거나, 사진을 거뒀다).
    private var isGone: Bool {
        if isRefused || store.isRestrictedExisting || flow.discovery.basisPlanId != basisPlan.id { return true }
        return latest == nil && !isBusy && flow.discovery.hasLoaded && !flow.discovery.isLoading
    }
    private var canSend: Bool {
        !isBusy && !isOver && latest != nil && !flow.discovery.isLoading && flow.discovery.failure == nil
    }
    private var isOver: Bool { isGone || !current.termsPreview.isLongEnough }

    /// 아래 글: 안 되는 까닭이 있으면 그것부터, 없으면 신청하면 어떻게 되는지
    private var note: (text: String, isWarning: Bool) {
        if isGone { return (tr("이 팀은 더 이상 둘러볼 수 없어요."), true) }
        if flow.discovery.failure != nil { return (tr("약속 조건을 다시 확인해 주세요."), true) }
        if isOver { return (tr("겹치는 시간이 1시간보다 짧아 신청할 수 없어요."), true) }
        if flow.hasUnknownOutcome(slot) { return (tr("신청이 갔는지 확인하지 못했어요. 한 번 더 눌러 확인해 주세요."), true) }
        if let warning { return (warning, true) }
        return (tr("신청하면 이 조건에 동의한 것으로 기록되고, 우리 팀 프로필이 상대 팀에게 보여요."), false)
    }

    var body: some View {
        FittedSheet(isBusy: isBusy) {
            // 사라진 팀이면 이름과 사진을 더 보여 주지 않는다.
            OnboardingTitle(text: isGone ? tr("더 이상 이용할 수 없어요") : tr("\(current.teamName) 팀에\n신청할까요?").replacingOccurrences(of: "\n", with: " "))
            if !isOver {
                // 사진이 더 있으면 그 줄이 들어갈 만큼 낮춘다: 신청 단추가 화면 밖으로 밀리지 않게.
                let hasMore = current.members.contains { $0.photos.count > 1 }
                MeetPoster(team: team, terms: TeamPlan(current.termsPreview), height: hasMore ? 276 : 340)
                if hasMore { morePhotos }
                Text([current.termsPreview.whenText, current.termsPreview.whereAndWhat].joined(separator: "\n"))
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                TextTile(title: tr("한 사람에 \(current.termsPreview.depositAmountKRW.formatted())원"), detail: tr("네 명이 모두 동의하면 맡겨요. 참석하면 만난 뒤에 환불 절차가 진행돼요."), symbol: "")
            }
            OnboardingCaption(text: note.text, isWarning: note.isWarning)
            if isOver {
                OnboardingPrimaryButton(title: tr("확인"), showsArrow: false) { dismiss() }
            } else if flow.discovery.failure != nil {
                OnboardingPrimaryButton(title: tr("다시 시도"), showsArrow: false, isBusy: flow.discovery.isLoading) {
                    Task { await refresh() }
                }
            } else {
                OnboardingPrimaryButton(title: flow.hasUnknownOutcome(slot) ? tr("다시 확인하기") : tr("신청하기"), symbol: "paperplane.fill", isBusy: isBusy) { Task { await send() } }
                    .disabled(!canSend)
                    .accessibilityIdentifier("foundation-discovery-apply")
            }
        }
        .announcesWarning(note.isWarning ? note.text : nil)
        .animation(.rState, value: note.text)
        .task { await refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refresh() } }
        }
        .onChange(of: current.termsPreview.digest) { if !isBusy { fail(tr("그 팀이 약속을 바꿨어요. 바뀐 내용을 보고 다시 신청해 주세요.")) } }
    }

    private func refresh() async {
        guard !isBusy, flow.discovery.basisPlanId == basisPlan.id else { return }
        await flow.refreshDiscovery()
        guard !isGone, flow.discovery.failure == nil, let latest else { return }
        // 뒤쪽 묶음의 사진도 다시 허락받는다.
        for member in latest.members {
            for photo in member.photos {
                await flow.loadPhoto(photoId: photo.id, basisPlanId: basisPlan.id, opponentPlanId: card.planId, revalidate: true)
            }
        }
    }

    /// 카드에는 한 사람에 한 장만 보인다. 사진이 더 있으면 신청하기 전에 여기서 모두 본다.
    private var morePhotos: some View {
        ViewThatFits(in: .horizontal) {
            photoRow
            ScrollView(.horizontal) { photoRow }.scrollIndicators(.hidden).scrollClipDisabled()
        }
    }

    private var photoRow: some View {
        HStack(spacing: 10) {
            ForEach(current.members) { member in
                ForEach(member.photos) { photo in
                    let isAI = photo.kind.requiresAILabel
                    VStack(spacing: 6) {
                        ZStack {
                            Rectangle().fill(.vibeWell)
                            if let image = photos.image(photo.id, from: flow.cachedPhoto(photoId: photo.id, basisPlanId: basisPlan.id, opponentPlanId: card.planId)) {
                                Image(uiImage: image).resizable().scaledToFill().allowsHitTesting(false)
                            }
                        }
                        .frame(width: 76, height: 92)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        Text(isAI ? [member.nickname, tr("AI 사진")].dotted() : member.nickname)
                            .font(.footnote.weight(isAI ? .semibold : .regular))
                            .foregroundStyle(isAI ? .primary : .secondary)
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel([member.nickname, isAI ? tr("AI로 생성된 사진") : photo.kind == .real ? tr("실제 사진") : tr("사진")].joined(separator: ", "))
                }
            }
        }
    }

    private func send() async {
        guard canSend else { return }
        warning = nil
        isSending = true
        defer { isSending = false }
        do {
            try await flow.apply(basisPlan: basisPlan, target: current)
            Haptic.success()
            dismiss()
        } catch FormationFlowError.payloadMismatch {
            fail(tr("그 팀이 약속을 바꿨어요. 바뀐 내용을 보고 다시 신청해 주세요."))
        } catch let failure as FormationFailure {
            guard !flow.hasUnknownOutcome(slot) else { return Haptic.warning() }
            let digest = current.termsPreview.digest
            if failure == .unavailable {
                isRefused = true
                await flow.loadDiscovery(basisPlanId: basisPlan.id, filter: flow.discovery.filter)
                return Haptic.warning()
            }
            if failure.requiresRefresh {
                await flow.refreshDiscovery()
                // 뒤쪽 묶음에 있던 팀은 첫 묶음만 다시 읽어서는 바뀌지 않는다. 그때는 처음부터, 그 팀이 나올 때까지 다시 받는다.
                if failure == .versionConflict, latest?.termsPreview.digest == digest {
                    await flow.loadDiscovery(basisPlanId: basisPlan.id, filter: flow.discovery.filter)
                    var turns = 0
                    while latest == nil, flow.discovery.hasMore, flow.discovery.failure == nil, turns < 10 { await flow.loadMoreDiscovery(); turns += 1 }
                }
            }
            fail(failure == .versionConflict ? tr("그 팀이 약속을 바꿨어요. 바뀐 내용을 보고 다시 신청해 주세요.") : failure == .duplicate ? tr("이 팀과는 이미 신청이 오가고 있어요. 신청 현황에서 볼 수 있어요.") : failure.text)
        } catch { fail(tr("신청을 보내지 못했어요. 다시 눌러 주세요.")) }
    }

    private func fail(_ message: String) {
        Haptic.warning()
        warning = message
    }
}
