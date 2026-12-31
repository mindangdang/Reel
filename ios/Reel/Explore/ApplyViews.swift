import SwiftUI

// 신청하고 네 명이 동의하는 화면들 (2026-12-25 새 기획).
//   ApplySheet: 둘러보기의 "신청하기"를 누르면 뜨는 확인 창. 이 팀과 언제 어디서 뭐 하는지 보고 신청한다.
//   ApplicationsView: 보내고 받은 신청들의 현황 창. 카드를 옆으로 넘기며 동의하거나 거절하고, 누가 동의했는지 본다.
//   AgreedView: 네 명이 모두 동의한 팀의 메인. 한 사람에 1만 원을 맡기면 약속이 확정된다.
//   OpenTeamView: 올린 약속이 없는 팀이 새 약속을 올리러 가는 화면(약속을 내렸거나, 시간이 지났거나, 만남을 마친 뒤)
//   ApplicationNewsRow: 약속을 올린 뒤의 화면 아래에 뜨는 신청 줄

// MARK: - 신청하기

struct ApplySheet: View {
    let slot: UUID
    let other: CandidateTeam
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var warning: String?
    @State private var isBusy = false
    /// 신청할 수 없게 됐다: 그 팀이 더 받지 않거나, 우리와 겹치는 시간이 없어졌다.
    @State private var isOver = false

    /// 창이 떠 있는 동안 그 팀이 약속을 바꾸면 새로 받은 내용을 보여 준다.
    private var team: CandidateTeam { store.explore.teams?.first { $0.id == other.id } ?? other }
    private var terms: TeamPlan? { team.plan.flatMap { store.slot(slot)?.plan?.overlap(with: $0) } }
    /// 아직 신청할 수 있는지. 약속이 내려갔거나, 다른 팀과 네 명의 동의가 모였으면 신청할 것이 없다.
    private var canApply: Bool { store.slot(slot).map { $0.isPublic && $0.agreed == nil } ?? false }

    var body: some View {
        FittedSheet(isBusy: isBusy) {
            OnboardingTitle(text: tr("\(team.name) 팀에\n신청할까요?").replacingOccurrences(of: "\n", with: " "))
            PairPhotos(members: team.members).frame(height: 168)
            if let terms { TermsPoster(terms: terms) }
            OnboardingCaption(text: warning ?? guide, isWarning: warning != nil)
            if isOver {
                OnboardingPrimaryButton(title: tr("확인"), showsArrow: false) { dismiss() }
            } else {
                OnboardingPrimaryButton(title: tr("신청하기"), symbol: "paperplane.fill", isBusy: isBusy, action: send)
            }
        }
        .announcesWarning(warning)
        .animation(.rState, value: warning)
        .onChange(of: canApply) { _, canApply in if !canApply, !isBusy { dismiss() } }
    }

    private var guide: String {
        let mate = store.slot(slot)?.inviter?.name ?? tr("팀원")
        return tr("\(mate) 님과 상대 팀도 동의해야 해요. 네 명이 모두 동의하면 한 사람에 10,000원을 맡기고, 만나면 전액 돌려받아요.")
    }

    private func send() {
        guard !isBusy, let terms else { return }
        guard (store.slot(slot)?.sentCount ?? 0) < TeamApplication.limit else { return fail(Self.full) }
        isBusy = true
        warning = nil
        Task {
            defer { isBusy = false }
            do {
                try await store.apply(to: team, terms: terms, from: slot)
                Haptic.success()
                dismiss()
            } catch {
                switch error.onboardingFailure {
                case .changed:
                    // 바뀐 내용을 받아 와서 같은 창에 보여 준다. 더 겹치지 않으면 신청할 수 없다.
                    do { try await store.loadMatches() } catch {
                        return fail(tr("그 팀이 약속을 바꿨는데 바뀐 내용을 불러오지 못했어요. 다시 눌러 주세요."))
                    }
                    isOver = store.explore.teams?.contains { $0.id == other.id } != true || self.terms == nil
                    fail(isOver ? tr("그 팀이 약속을 바꿔서 이제 시간이 맞지 않아요.") : tr("그 팀이 약속을 바꿨어요. 바뀐 내용을 보고 다시 신청해 주세요."))
                case .taken:
                    isOver = true
                    fail(tr("\(team.name) 팀은 이제 신청을 받지 않아요."))
                    store.explore.remove(team: other.id)
                case .full: fail(Self.full)
                default: fail(error.meetMessage(tr("신청을 보내지 못했어요. 다시 눌러 주세요.")))
                }
                // 보내는 사이에 신청할 수 없게 됐으면 그때 못 닫은 창을 닫는다.
                if !canApply { dismiss() }
            }
        }
    }

    private static var full: String { tr("한 번에 \(TeamApplication.limit)팀까지 신청할 수 있어요. 답이 오면 더 신청할 수 있어요.") }

    private func fail(_ message: String) {
        Haptic.warning()
        warning = message
    }
}

/// 만남 조건을 한 장에: 언제, 뭐 하고, 어디서. 네 명이 동의하는 것이 이 내용이다. 올린 약속을 살펴보는 카드(PlanReviewView)와 같은 모양이고, 고칠 수는 없다.
struct TermsCard: View {
    /// 한 줄: 그림, 큰 글, 그 아래 작은 글
    struct Line { var icon: String; var text: String; var detail: String? }
    let lines: [Line]

    init(lines: [Line]) { self.lines = lines }
    init(terms: TeamPlan) {
        lines = [Line(icon: "calendar", text: terms.dayText ?? "", detail: terms.timeText),
                 Line(icon: terms.activities.first?.icon ?? MeetActivity.meal.icon, text: terms.activities.map(\.title).dotted()),
                 Line(icon: "mappin.and.ellipse", text: terms.place?.title ?? "")]
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(lines.indices, id: \.self) { index in
                if index > 0 { Divider().padding(.leading, 62).padding(.trailing, 20) }
                line(lines[index].icon, lines[index].text, detail: lines[index].detail)
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: 400)
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func line(_ icon: String, _ text: String, detail: String? = nil) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .foregroundStyle(.secondary)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(text).font(.headline)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 신청 현황

/// 보내고 받은 신청들. 카드를 옆으로 넘겨 보고, 내가 답할 것이면 동의하거나 거절한다. 창을 그냥 내리면 나중에 답할 수 있다.
/// 카드에는 누구와 언제만 크게 보인다: 번갈아 한마디 하는 두 사람과 만나는 때, 그 아래 날짜·동네·할 것 한 줄.
/// (2026-12-31 사용자: "이 화면에 전체적으로 너무 정보가 많고 보기 복잡함 그리고 재미가 없음 디자인적으로 감각도 떨어짐")
/// 우리 팀에서는 누가 동의했는지 보이고, 상대 팀은 두 사람을 묶어서만 보인다(서버 규칙). 끝난 까닭도 말하지 않는다.
struct ApplicationsView: View {
    let slot: UUID
    /// 처음에 보여 줄 신청. 없으면 맨 앞(내가 답할 것부터)이다.
    var first: String?
    /// 네 명이 모두 동의한 것을 보여 주고 창을 닫는다. 그다음 일은 부르는 쪽이 한다.
    var onAgreed: () -> Void = {}
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.vibe) private var vibe
    /// 옆으로 넘겨 지금 보고 있는 신청
    @State private var current: String?
    /// 창을 열었을 때의 차례. 답할 때마다 카드가 자리를 바꾸지 않게 하고, 새로 온 신청은 뒤에 붙인다.
    @State private var order: [String] = []
    /// 마지막으로 보인 목록. 다 답하고 창이 내려가는 동안 내용이 비지 않게 한다.
    @State private var last: [TeamApplication] = []
    @State private var warning: String?
    /// 하고 있는 일. 누른 단추에만 도는 표시를 보여 준다(거절했는데 "동의하기"가 돌면 동의한 것처럼 보인다).
    private enum Work { case agree, refuse, withdraw }
    @State private var busy: Work?
    /// 옆으로 넘긴 정도 (0: 첫 신청, 1: 둘째 신청 …). iOS 18부터 읽을 수 있다.
    @State private var page: CGFloat = 0
    /// 확인 창에서 묻고 있는 신청. 창이 떠 있는 사이 목록이 바뀌어도, 물어본 그 신청의 그 내용에만 답한다.
    @State private var asked: TeamApplication?
    @State private var asksAgree = false
    @State private var asksDecline = false
    @State private var asksWithdraw = false

    private var mine: TeamSlot? { store.slot(slot) }
    private var mateName: String { mine?.inviter?.name ?? tr("팀원") }
    private var now: [TeamApplication] { mine?.openApplications ?? [] }
    private var pages: [TeamApplication] {
        let all = now
        return all.isEmpty ? last : order.compactMap { id in all.first { $0.id == id } } + all.filter { !order.contains($0.id) }
    }
    /// 지금 눈에 보이는 신청. 아래 단추는 모두 이 신청에 답하므로, 보내려던 자리(current)보다 실제로 멈춰 있는 자리를 먼저 믿는다.
    private var shown: TeamApplication? {
        CardPager<TeamApplication, TeamCardContent>.shown(in: pages, page: page, current: current)
    }
    /// 목록에서 빠진 신청들
    private var gone: [String] { let all = pages; return order.filter { id in !all.contains { $0.id == id } } }
    private var isBusy: Bool { busy != nil }

    var body: some View {
        CardPager(items: pages, gone: Binding { gone } set: { _ in }, current: $current, page: $page, isLocked: isBusy) { one in
            TeamCardContent(title: title(of: one), team: one.other, caption: caption(of: one), status: status(of: one), warning: one.id == shown?.id ? warning : nil, isOver: one.state == .ended,
                            consent: one.state == .ended ? nil : ConsentLine(mateName: mateName, mine: one.mine, mate: one.mate, theirs: one.theirs,
                                                                             myPhoto: store.me.photo, matePhoto: mine?.inviter?.photo, theirPhotos: one.other.members.map(\.photo)),
                            asking: one.state == .ended ? nil : .init(terms: one.terms, guide: guide(of: one)), allowsTurning: pages.count == 1)
        }
        .onboardingTopFade()
        .onboardingBottomBar { if let shown { footer(for: shown).animation(.smooth(duration: 0.3), value: shown.needsMe) } }
        .padding(.top, 24)
        .modifier(VibeSheet())
        .interactiveDismissDisabled(isBusy)
        .presentationDragIndicator(.visible)
        .announcesWarning(warning)
        .onAppear {
            order = now.map(\.id)
            last = now
            if let first, order.contains(first) { current = first }
        }
        .onChange(of: now) { _, now in
            // 다 답했거나 약속이 내려가서 보여 줄 것이 없어지면 창을 닫는다.
            guard !now.isEmpty else { if !isBusy { dismiss() }; return }
            last = now
            order += now.map(\.id).filter { !order.contains($0) }
        }
        // 다른 팀으로 넘기면 앞 팀에서 실패한 말은 지운다.
        .onChange(of: shown?.id) { warning = nil }
        .onChange(of: gone) { page = CGFloat(pages.firstIndex { $0.id == current } ?? 0) }
        // 네 명이 모두 동의했으면, 마지막 동의가 채워지는 것을 보여 준 다음 닫고 1만 원을 맡기는 화면으로 간다.
        .task(id: mine?.agreed?.id) {
            guard let agreed = mine?.agreed else { return }
            withAnimation(.smooth(duration: 0.35)) { current = agreed.id }
            guard (try? await Task.sleep(for: .seconds(1.4))) != nil else { return }
            onAgreed()
            dismiss()
        }
    }

    // MARK: 말

    private func title(of one: TeamApplication) -> String {
        let name = one.other.name
        switch one.state {
        case .ended: return tr("\(name) 팀과는\n이어지지 않았어요")
        case .paying: return tr("네 명이 모두\n동의했어요!")
        case .consenting:
            if one.needsMe {
                if one.needsAgain { return tr("약속이 바뀌었어요\n다시 확인해 주세요") }
                return one.direction == .received ? tr("\(name) 팀이\n같이 놀자고 했어요") : tr("\(mateName) 님이\n\(name) 팀에 신청했어요")
            }
            return one.theirs ? tr("\(mateName) 님의 동의를\n기다리고 있어요") : tr("\(name) 팀의\n답을 기다리고 있어요")
        }
    }

    /// 만남 조건 두 줄. 끝난 신청이면 우리 약속은 그대로라는 말만 한다.
    private func caption(of one: TeamApplication) -> String {
        one.state == .ended ? tr("우리 약속은 그대로 공개돼 있어요.") : [one.terms.whenText ?? "", one.terms.whereAndWhat].joined(separator: "\n")
    }

    /// 제목 아래 한마디. 답할 차례이면 기한은 단추 위에 있어서 비워 두고, 약속이 바뀌었으면 제목에 없는 팀 이름을 적는다.
    private func guide(of one: TeamApplication) -> String {
        guard one.state == .consenting else { return "" }
        guard one.needsMe else { return status(of: one) ?? "" }
        return one.needsAgain ? one.other.name : ""
    }

    /// 답하는 기한
    private func status(of one: TeamApplication) -> String? {
        guard one.state == .consenting else { return nil }
        return one.needsMe ? tr("\(one.deadline.nearText)까지 답해 주세요") : tr("\(one.deadline.nearText)까지 기다려요")
    }

    // MARK: 단추

    @ViewBuilder
    private func footer(for one: TeamApplication) -> some View {
        if pages.count > 1 { PageDots(ids: pages.map(\.id), shown: one.id, marked: Set(pages.filter(\.needsMe).map(\.id))).padding(.bottom, 6) }
        switch one.state {
        case .paying:
            EmptyView()
        case .ended:
            OnboardingPrimaryButton(title: tr("확인"), showsArrow: false) { leave(one) { store.drop(one, of: slot) } }
        case .consenting:
            if one.needsMe {
                // 언제까지 답하는지는 답하는 단추 바로 위에 둔다.
                if vibe != nil, let status = status(of: one) {
                    Text(status).font(.footnote.weight(.semibold)).multilineTextAlignment(.center).dynamicTypeSize(...DynamicTypeSize.accessibility1)
                }
                OnboardingButtonPair {
                    Button { asked = one; asksDecline = true } label: { OnboardingSecondaryLabel(title: tr("거절하기"), isBusy: busy == .refuse) }
                        .onboardingSecondaryButton()
                        .disabled(isBusy)
                        .confirmationDialog(tr("\((asked ?? one).other.name) 팀과의 약속을 거절할까요?"), isPresented: $asksDecline, titleVisibility: .visible, presenting: asked) { asked in
                            Button(tr("거절하기"), role: .destructive) { refuse(asked) }
                            Button(tr("그대로 두기"), role: .cancel) {}
                        } message: { _ in
                            Text(tr("되돌릴 수 없어요."))
                        }
                    OnboardingPrimaryButton(title: tr("동의하기"), showsArrow: false, isBusy: busy == .agree) { asked = one; asksAgree = true }
                        .disabled(isBusy)
                        .confirmationDialog(tr("\((asked ?? one).other.name) 팀과의 약속에 동의할까요?"), isPresented: $asksAgree, titleVisibility: .visible, presenting: asked) { asked in
                            Button(tr("동의하기")) { agree(asked) }
                            Button(tr("취소"), role: .cancel) {}
                        } message: { asked in
                            // 카드의 큰 글자에는 끝나는 시각이 없다. 동의하기 바로 앞에서 정확한 때를 한 번 보여 준다.
                            Text((asked.terms.whenText ?? "") + "\n" + tr("네 명이 모두 동의하면 한 사람에 10,000원을 맡겨요. 만나면 전액 돌려받아요."))
                        }
                }
            } else {
                QuietButton(title: one.direction == .sent ? tr("신청 취소하기") : tr("동의 취소하기")) { asked = one; asksWithdraw = true }
                    .opacity(isBusy ? 0 : 1)
                    .overlay { if isBusy { ProgressView() } }
                    .disabled(isBusy)
                    .confirmationDialog(one.direction == .sent ? tr("신청을 취소할까요?") : tr("동의를 취소할까요?"), isPresented: $asksWithdraw, titleVisibility: .visible, presenting: asked) { asked in
                        Button(asked.direction == .sent ? tr("신청 취소하기") : tr("동의 취소하기"), role: .destructive) { if asked.direction == .sent { withdraw(asked) } else { refuse(asked) } }
                        Button(tr("그대로 두기"), role: .cancel) {}
                    } message: { asked in
                        Text(asked.direction == .sent ? tr("\(mateName) 님의 화면에서도 사라져요. 우리 약속은 그대로 공개돼 있어요.") : tr("이 팀과는 이어지지 않아요. 우리 약속은 그대로 공개돼 있어요."))
                    }
            }
        }
    }

    // MARK: 하는 일

    private func agree(_ one: TeamApplication) {
        run(.agree, one) { try await store.agree(to: one, of: slot); Haptic.success() }
    }

    private func refuse(_ one: TeamApplication) {
        run(.refuse, one) { _ = try await store.meet.answer(one.id, team: slot.uuidString, agrees: false, terms: one.terms) } then: { leave(one) { store.drop(one, of: slot) } }
    }

    private func withdraw(_ one: TeamApplication) {
        run(.withdraw, one) { try await store.meet.withdraw(one.id, team: slot.uuidString) } then: { leave(one) { store.forget(one, of: slot) } }
    }

    private func run(_ kind: Work, _ one: TeamApplication, _ work: @escaping () async throws -> Void, then done: @escaping () -> Void = {}) {
        // 답하고 창이 내려가는 동안 다시 누른 것과, 묻는 사이 사라진 신청에 한 답은 받지 않는다.
        guard !isBusy, now.contains(where: { $0.id == one.id }) else { return }
        busy = kind
        warning = nil
        Task {
            do {
                try await work()
                busy = nil
                done()
            } catch {
                busy = nil
                Haptic.warning()
                warning = error.onboardingFailure == .changed ? tr("그 사이 약속이 바뀌었어요. 바뀐 내용을 보고 다시 답해 주세요.")
                    : error.meetMessage(kind == .withdraw ? tr("신청을 취소하지 못했어요. 다시 눌러 주세요.") : tr("답을 보내지 못했어요. 다시 눌러 주세요."))
            }
            // 기다리는 사이 목록이 비었으면(약속이 내려갔거나 방이 열렸으면) 그때 못 닫은 창을 닫는다.
            if now.isEmpty { dismiss() }
        }
    }

    /// 끝난 신청을 목록에서 빼고 옆 신청을 보여 준다. 다 끝났으면 목록이 비면서 창이 닫힌다.
    private func leave(_ one: TeamApplication, _ remove: () -> Void) {
        let place = pages.firstIndex { $0.id == one.id } ?? 0, rest = pages.filter { $0.id != one.id }
        withAnimation(.smooth(duration: 0.35)) {
            remove()
            if !rest.isEmpty { current = rest[min(place, rest.count - 1)].id }
        }
        if let next = shown, next.id != one.id { AccessibilityNotification.Announcement(next.other.name).post() }
    }
}

/// 누가 동의했는지: 상대 팀(두 사람을 묶어서), 나, 팀원. 새 느낌의 화면에서는 누가 남았는지를 말로 적고 얼굴을 늘어놓는다.
/// 칸으로 그리면 누르는 단추로 보인다 (2026-12-31 사용자: "이 버튼들 뭔지 잘 모르겠음").
struct ConsentLine: View {
    let mateName: String
    let mine: Bool
    let mate: Bool
    let theirs: Bool
    var myPhoto: UIImage?
    var matePhoto: UIImage?
    var theirPhotos: [UIImage?] = [nil, nil]

    @Environment(\.dynamicTypeSize) private var typeSize

    @Environment(\.vibe) private var vibe

    var body: some View {
        if let vibe {
            VStack(spacing: 13) {
                Text(sentence).font(.headline).multilineTextAlignment(.center).contentTransition(.opacity)
                HStack(alignment: .top, spacing: 0) {
                    person(tr("상대 팀"), theirPhotos, theirs, vibe)
                    person(tr("나 (사람)"), [myPhoto], mine, vibe)
                    person(mateName, [matePhoto], mate, vibe)
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .frame(maxWidth: .infinity)
            .animation(.smooth(duration: 0.7), value: [mine, mate, theirs])
        } else { plain }
    }

    /// 누가 남았는지 한 문장으로
    private var sentence: String {
        switch (theirs, mine, mate) {
        case (true, true, true): tr("네 명이 모두 동의했어요")
        case (true, false, false): tr("상대 팀은 동의했어요. 우리 둘만 남았어요.")
        case (true, false, true): tr("이제 나만 동의하면 돼요.")
        case (true, true, false): tr("이제 \(mateName) 님만 동의하면 돼요.")
        case (false, true, true): tr("우리 둘은 동의했어요. 상대 팀만 남았어요.")
        case (false, true, false): tr("\(mateName) 님과 상대 팀이 남았어요.")
        case (false, false, true): tr("나와 상대 팀이 남았어요.")
        case (false, false, false): tr("네 명이 모두 동의하면 만날 수 있어요.")
        }
    }

    /// 얼굴과 이름, 그 아래 답했는지. 아직이면 옅고, 동의하면 또렷해지며 체크가 붙는다.
    private func person(_ name: String, _ photos: [UIImage?], _ isOn: Bool, _ tone: Tone) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: -14) {
                ForEach(photos.indices, id: \.self) { i in
                    TeamFace(photo: photos[i], size: 46).overlay { Circle().stroke(tone.ground, lineWidth: 2.5) }
                }
            }
            .opacity(isOn ? 1 : 0.5)
            .overlay(alignment: .bottomTrailing) {
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .black))
                        .foregroundStyle(tone.deep)
                        .frame(width: 21, height: 21)
                        .background(tone.ink, in: Circle())
                        .overlay { Circle().stroke(tone.ground, lineWidth: 2.5) }
                        .offset(x: 5, y: 3)
                        .transition(.opacity)
                }
            }
            Text(name).font(.subheadline.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
            Text(isOn ? tr("동의했어요") : tr("아직이에요")).font(.caption.weight(.semibold)).foregroundStyle(isOn ? tone.ink : .white.opacity(0.82))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isOn ? tr("\(name), 동의했어요") : tr("\(name), 아직 답하지 않았어요"))
    }

    private var plain: some View {
        Group {
            // 큰 글씨에서 한 줄에 다 들어가지 않으면 이름을 자르지 않고 아래로 쌓는다.
            if typeSize.isAccessibilitySize {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 20) { marks }
                    VStack(alignment: .leading, spacing: 8) { marks }
                }
            } else {
                HStack(spacing: 20) { marks }
            }
        }
        .font(.subheadline.weight(.semibold))
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .animation(.smooth(duration: 0.35), value: [mine, mate, theirs])
    }

    @ViewBuilder private var marks: some View {
        mark(tr("나 (사람)"), mine)
        mark(mateName, mate)
        mark(tr("상대 팀"), theirs)
    }

    private func mark(_ name: String, _ isOn: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isOn ? AnyShapeStyle(ReelBrand.accent) : AnyShapeStyle(.tertiary))
                .contentTransition(.symbolEffect(.replace))
            Text(name).foregroundStyle(isOn ? .primary : .secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isOn ? tr("\(name), 동의했어요") : tr("\(name), 아직 답하지 않았어요"))
    }
}

extension Date {
    /// 가까운 때를 말로: "오늘 오후 9:00", "내일 오후 3:00"
    var nearText: String {
        let formatter = DateFormatter()
        formatter.locale = AppLanguage.shared.locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        formatter.formattingContext = .middleOfSentence // "by today at 11:08 AM"
        return formatter.string(from: self)
    }
}

// MARK: - 네 명이 모두 동의함

/// 네 명이 모두 동의했다. 아직 확정은 아니고, 정해진 때까지 네 명이 1만 원씩 맡기면 확정된다. 그래서 여기서는 "확정됐다"고 하지 않는다.
struct AgreedView: View {
    let application: TeamApplication
    let warning: String?
    let isBusy: Bool
    let onPay: () -> Void

    var body: some View {
        TeamCardPage(title: tr("네 명이 모두\n동의했어요!"), team: application.other,
                     caption: [application.terms.whenText ?? "", application.terms.whereAndWhat].joined(separator: "\n"),
                     status: tr("\(application.deadline.nearText)까지 네 명이 10,000원씩 맡기면 확정돼요"), warning: warning) {
            OnboardingPrimaryButton(title: tr("10,000원 맡기기"), showsArrow: false, isBusy: isBusy, action: onPay)
            Text(Self.note)
                .font(.footnote.weight(.medium))
                .multilineTextAlignment(.center)
        }
    }

    private static var note: String {
        #if DEBUG || REEL_DEMO
        tr("만나면 전액 돌려받아요. 시연이라 실제로 결제되지 않아요.")
        #else
        tr("만나면 전액 돌려받아요.")
        #endif
    }
}

/// 상대 팀 카드 한 장이 주인공인 화면: 제목, 3D 카드, 안내 글, 아래 단추. 만나기로 한 팀(MeetingView)과 네 명이 모두 동의한 팀(AgreedView)이 함께 쓴다.
struct TeamCardPage<Footer: View>: View {
    let title: String
    let team: CandidateTeam
    let caption: String
    var status: String?
    var warning: String?
    /// 끝난 일이면 카드를 흑백으로 보여 준다.
    var isOver = false
    @ViewBuilder var footer: Footer

    var body: some View {
        TeamCardContent(title: title, team: team, caption: caption, status: status, warning: warning, isOver: isOver)
            .onboardingTopFade()
            .onboardingBottomBar { footer }
    }
}

/// 위 화면에서 아래 단추를 뺀 것. 신청 현황 창(ApplicationsView)은 이것을 옆으로 넘겨 본다.
struct TeamCardContent: View {
    let title: String
    let team: CandidateTeam
    let caption: String
    /// 안내 글의 마지막 줄(언제까지 답하는지 등). 실패하면 이 줄만 그 까닭으로 바뀐다.
    var status: String?
    var warning: String?
    var isOver = false
    /// 누가 동의했는지. 신청 현황 창에서만 안내 글 아래에 보인다.
    var consent: ConsentLine?
    /// 새 느낌의 화면에서 신청을 물을 때: 두 사람의 사진 아래에 만나는 때를 큰 글자로 세운다. guide는 제목 아래 한 줄이다.
    struct Asking { let terms: TeamPlan, guide: String }
    var asking: Asking?
    /// 손가락으로 끌어 돌릴 수 있는지. 옆으로 넘겨 보는 동안에는 끈다: 끄는 손짓이 겹친다.
    var allowsTurning = true
    var bake: @MainActor (CandidateTeam) -> ProfileCardInfo = { CandidateArt.info(for: $0) }
    /// 상대 팀을 아직 받고 있다. 카드는 다 받은 다음에 보여 준다.
    var isLoading = false
    /// 있으면 화면을 끌어 내려 새로 고칠 수 있다.
    var onRefresh: (@MainActor () async -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var info: ProfileCardInfo?
    /// 잰 제목과 안내 글의 높이. 그만큼을 뺀 나머지에 카드를 크게 놓는다.
    @State private var titleHeight: CGFloat = 56
    @State private var noteHeight: CGFloat = 40
    @Environment(\.vibe) private var vibe
    @Environment(\.topRow) private var topRow

    var body: some View {
        if vibe == nil { plain } else { vivid }
    }

    /// 새 느낌: 제목, 두 사람의 사진, 만나는 때. 한 화면을 꽉 채운다.
    private var vivid: some View {
        GeometryReader { proxy in
            let lines = caption.split(separator: "\n", maxSplits: 1).map(String.init)
            ScrollView {
                VStack(spacing: 14) {
                    VibeHeader(title: title.replacingOccurrences(of: "\n", with: " "), caption: warning ?? asking?.guide ?? status ?? "", isWarning: warning != nil,
                               minHeight: topRow > 0 ? 58 : 28, side: topRow > 0 ? 58 : 0)
                        .padding(.top, 6)
                    if let asking, !team.members.isEmpty {
                        VStack(spacing: 12) {
                            TalkingPair(members: team.members).frame(minHeight: 200, maxHeight: .infinity).rise(0.25, distance: 84)
                            VStack(spacing: 8) {
                                // 시간이 바뀌면 바뀐 글자만 새로 들어온다.
                                Letters(word: asking.terms.bigWhen, axis: .horizontal, isLive: true).frame(height: 96)
                                // 같은 요일이 두 번 있을 수 있어서 날짜를 함께 적는다.
                                Text([asking.terms.day?.formatted(.inApp.month().day()) ?? "", asking.terms.whereAndWhat].filter { !$0.isEmpty }.dotted())
                                    .font(.headline)
                                    .multilineTextAlignment(.center)
                                    .lineLimit(2)
                                    .minimumScaleFactor(0.8)
                                    .frame(maxWidth: .infinity)
                                    .rise(0.7)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel([asking.terms.whenText ?? "", asking.terms.whereAndWhat].joined(separator: ", "))
                        }
                        .animation(.smooth(duration: 0.6), value: asking.terms)
                    } else {
                    VStack(spacing: VibePageMetrics.gap) {
                        if isLoading || team.members.isEmpty {
                            VibeTile { if isLoading { ProgressView().accessibilityLabel(tr("불러오는 중")) } else { Image("ReelLogoWhite").resizable().scaledToFit().frame(width: 120) } }
                                .frame(minHeight: 260, maxHeight: .infinity)
                        } else {
                            TeamPoster(team: team, isOver: isOver).frame(minHeight: 270, maxHeight: .infinity).rise(0.25, distance: 84)
                        }
                        if let consent { consent.rise(0.7) }
                        if let first = lines.first { TextTile(title: first, detail: lines.count > 1 ? lines[1] : "", symbol: "").rise(0.85) }
                    }
                    }
                }
                .padding(.horizontal, VibePageMetrics.edge)
                .padding(.bottom, 18)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(onRefresh == nil ? .basedOnSize : .always)
            .scrollIndicators(.hidden)
            .modifier(SoftEnds(top: 6, bottom: 18))
            .modifier(Refreshes(action: onRefresh))
        }
    }

    private var plain: some View {
        GeometryReader { proxy in
            // 아주 큰 글씨에서는 카드를 줄이고 안내를 제목 바로 아래로 올린다: 꼭 읽어야 할 말이 화면 밖으로 밀리지 않게.
            let isLarge = typeSize.isAccessibilitySize
            // 3D 카드의 틀은 320×430 비율이다. 78은 위아래 여백과 아래 흐림이 닿는 자리다.
            let height = isLarge ? 250 : min(480, max(250, proxy.size.height - 78 - titleHeight - noteHeight))
            ScrollView {
                VStack(spacing: 0) {
                    OnboardingTitle(text: title)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if $0 > 0 { titleHeight = $0 } }
                    if isLarge { note.padding(.top, 10) }
                    ZStack {
                        if team.members.isEmpty {
                            // 상대를 아직 보여 줄 수 없으면(서버가 두 사람을 주지 않았으면) 엎어 둔 카드다.
                            TeamCardCover().frame(width: height * 0.52).shadow(color: .black.opacity(0.3), radius: 16, y: 10)
                        } else if let info {
                            ProfileCard(info: info, allowsTurning: allowsTurning, skipsEntrance: true)
                                .saturation(isOver ? 0 : 1)
                                .accessibilityHint(tr("카드를 눌러 뒷면도 볼 수 있어요."))
                        }
                    }
                    // 아예 감추면(0) 카드가 그리기를 시작하지 않는다.
                    .opacity(isLoading ? 0.02 : 1)
                    .allowsHitTesting(!isLoading)
                    .accessibilityHidden(isLoading)
                    .overlay { if isLoading { ProgressView().accessibilityLabel(tr("불러오는 중")) } }
                    .animation(.smooth(duration: 0.35), value: isLoading)
                    .frame(width: (height * 320 / 430).rounded(), height: height)
                    if !isLarge {
                        note.onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                            // 까닭이 한 줄 더 길어진 것은 아래 빈 곳에 들어간다. 그 때문에 카드 크기가 바뀌지는 않게 한다.
                            if $0 > 0, $0 < noteHeight || $0 > noteHeight + 32 || warning == nil { noteHeight = $0 }
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(onRefresh == nil ? .basedOnSize : .always)
            .scrollIndicators(.hidden)
            .modifier(Refreshes(action: onRefresh))
        }
        .task(id: team) { info = bake(team) }
    }

    /// 실패한 까닭은 마지막 줄 자리에 나온다. 언제 어디서 만나는지는 그때도 보여야 한다: "바뀐 내용을 보고" 답하라고 하기 때문이다.
    private var note: some View {
        VStack(spacing: 14) {
            VStack(spacing: 0) {
                if !caption.isEmpty { OnboardingCaption(text: caption) }
                ZStack(alignment: .top) {
                    if let status { OnboardingCaption(text: status).opacity(warning == nil ? 1 : 0).accessibilityHidden(warning != nil) }
                    if let warning { OnboardingCaption(text: warning, isWarning: true).transition(.opacity) }
                }
                .padding(.top, status == nil && warning == nil ? 0 : warning == nil ? 2 : 8)
            }
            if let consent { consent }
        }
        .animation(.rState, value: warning)
    }
}

private struct Refreshes: ViewModifier {
    let action: (@MainActor () async -> Void)?
    func body(content: Content) -> some View { if let action { content.refreshable { await action() } } else { content } }
}

/// 큰 단추 아래에 두는 조용한 글자 단추
struct QuietButton: View {
    let title: String
    /// "알림 켜기" 같은 글자 단추(WaitAction)와 나란히 놓일 때. 글자 크기와 옆 여백을 그 단추에 맞춘다.
    var isSmall = false
    let action: () -> Void
    @Environment(\.vibe) private var vibe

    var body: some View {
        Button(action: action) {
            Text(title)
                .font((isSmall && vibe == nil ? Font.footnote : .subheadline).weight(.semibold))
                .foregroundStyle(vibe == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white))
                .padding(.horizontal, isSmall ? 10 : 20)
                .frame(minHeight: 44)
                .contentShape(Capsule())
        }
        .buttonStyle(TapStyle())
    }
}

// MARK: - 올린 약속이 없는 팀

/// 올린 약속이 없는 팀의 메인: 약속을 내렸거나, 시간이 지났거나, 만남을 마쳤다. 할 일은 하나다: 새 약속을 올린다.
struct OpenTeamView: View {
    let idle: TeamIdle?
    let me: User
    let mate: User?
    let onPost: () -> Void

    private var title: String {
        switch idle {
        case .closed(let mate?): tr("\(mate) 님이\n약속을 내렸어요")
        case .closed: tr("약속을 내렸어요")
        case .expired: tr("약속한 시간이 지났어요")
        default: tr("다음엔 어떤 팀을\n만나 볼까요?")
        }
    }

    private var caption: String {
        switch idle {
        case .closed: tr("친구와의 약속은 그대로예요.\n다시 올리면 맞는 팀을 둘러볼 수 있어요.")
        case .expired, .met, nil: tr("친구와 잡은 약속을 올리면\n맞는 팀을 둘러볼 수 있어요.")
        }
    }

    var body: some View {
        TeamPage(title: title, subtitle: caption) {
            // 만나는 때가 비어 있는 화면이다. 약속을 올리면 이 자리에 날짜가 들어온다(PostedPlanView와 같은 뼈대).
            VStack(spacing: VibePageMetrics.gap) {
                Letters(word: poster("새약속"), axis: .horizontal, isClear: [false, false, false]).frame(height: 128)
                HStack(spacing: VibePageMetrics.gap) {
                    PersonTile(name: me.name, photo: me.photo).rise(0.4, distance: 92)
                    PersonTile(name: mate?.name ?? tr("팀원"), photo: mate?.photo).rise(0.55, distance: 92)
                }
                .frame(minHeight: 220, maxHeight: .infinity)
            }
            .accessibilityHidden(true)
        } footer: {
            OnboardingPrimaryButton(title: tr("약속 올리기"), action: onPost)
        }
    }
}

/// 약속을 올린 뒤의 화면 아래에 뜨는 줄: 보내고 받은 신청들의 소식 한마디. 누르면 신청 현황 창이 열린다.
struct ApplicationNewsRow: View {
    let news: (team: CandidateTeam, text: String, needsMe: Bool)
    let action: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                TeamAvatar(news.team, size: 40)
                Text(news.text)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
                    .minimumScaleFactor(0.8)
                    .contentTransition(.opacity)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .padding(.leading, 10)
            .padding(.trailing, 20)
            .padding(.vertical, 7)
            .frame(minHeight: 58)
            .contentShape(Capsule())
            .onboardingGlass(in: Capsule())
        }
        .buttonStyle(TapStyle(scale: 0.97))
        .accessibilityHint(tr("신청 현황을 봐요"))
        .transition(.opacity.combined(with: .scale(scale: 0.9)))
    }
}
