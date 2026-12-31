import SwiftUI

// 팀들의 소식을 받는다 (2026-12-23 독립 검토에서 찾음).
// "내 팀" 화면(TeamFlowView)은 보고 있는 팀 하나만, 그것도 그 탭이 앞에 있을 때만 서버에 묻는다. 그래서 탐색이나 다른 팀을 보는 동안에는
// 팀원의 확인·신청의 답·들어온 신청을 알 수 없었고, 탭의 숫자도 붙지 않았다. 나머지 팀은 모두 여기서 묻는다.
// 신청이 오가는 것은 보고 있는 팀까지 모두 여기서 받는다(2026-12-26): 어느 탭에 있든 같은 목록이어야 한다.
// 받은 답은 그 팀의 자리(TeamSlot)에 적기만 한다. 화면은 그 팀을 열 때 자리의 값을 보고 맞는 곳에서 시작한다(TeamSlot.stage).

struct TeamWatchers: View {
    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var onboarding

    private var all: [TeamSlot] {
        #if DEBUG
        // 확인용: 상태를 모두 늘어놓고 볼 때는 저절로 바뀌지 않게 한다.
        if UserDefaults.standard.bool(forKey: "homestates") { return [] }
        #endif
        return store.slots
    }
    /// 보고 있지 않은 팀들
    private var slots: [TeamSlot] { all.filter { $0.id != store.activeID || store.tab != .team } }

    var body: some View {
        ZStack {
            ForEach(slots) { slot in
                Color.clear
                    .task(id: slot.waiting) { if let waiting = slot.waiting { await wait(for: waiting, of: slot.id) } }
                    .task(id: slot.waiting == .answers) { if slot.waiting == .answers { await watchDeclines(of: slot.id) } }
                    .task(id: slot.sharesNews) { if slot.sharesNews { await store.watchMate(of: slot.id) } }
            }
            ForEach(all) { slot in
                Color.clear
                    .task(id: slot.isPublic) { if slot.isPublic { await store.watchApplications(of: slot.id) } }
            }
        }
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        // 약속의 시간이 다 되면 접는다. 앱이 쉬는 동안 지났으면 돌아오는 순간 접힌다.
        .task(id: store.nextPlanEnd) {
            guard let end = store.nextPlanEnd else { return }
            let left = end.timeIntervalSinceNow
            if left > 0, (try? await Task.sleep(for: .seconds(left))) == nil { return }
            withAnimation(.rState) { store.expirePlans(at: max(.now, end)) }
        }
    }

    /// 이 팀이 기다리는 답을 받아 적는다. 답이 와서 기다리는 것이 바뀌면 끝나고, 바뀐 것으로 다시 불린다.
    private func wait(for waiting: TeamSlot.Waiting, of id: UUID) async {
        /// 이 팀이 부르지 않은 번호. 다시 받지 않는다.
        var strangers: Set<String> = []
        while !Task.isCancelled, let slot = store.slot(id), slot.waiting == waiting {
            do {
                switch waiting {
                case .answers:
                    let known = Set(slot.invited.filter { $0.hasAccepted || $0.hasDeclined }.map(\.id)).union(strangers)
                    let phone = try await onboarding.service.nextAcceptance(excluding: known)
                    guard !Task.isCancelled else { return }
                    if slot.invited.contains(where: { $0.id == phone }) {
                        mark(phone, of: id) { $0.hasAccepted = true }
                    } else {
                        strangers.insert(phone)
                        try? await Task.sleep(for: .seconds(1))
                    }
                case .choice:
                    guard let inviter = slot.acceptedInvite else { return }
                    let mate = try await onboarding.service.waitForInviterChoice(token: inviter.token)
                    guard !Task.isCancelled else { return }
                    store.join(mate, invitedBy: inviter, in: id)
                case .hostPlan:
                    let posted = try await onboarding.service.waitForHostPlan()
                    guard !Task.isCancelled else { return }
                    store.take(posted, of: id)
                }
            } catch {
                let failure = error.onboardingFailure
                guard !Task.isCancelled, failure != .notConnected else { return }
                if waiting == .choice, let inviter = slot.acceptedInvite, let reason = failure.endsInvite {
                    store.end(slot: id, with: TeamEnding(reason: reason, name: inviter.name, photo: inviter.photo))
                } else if waiting == .answers, case .inviteEnded = failure {
                    store.end(slot: id, with: TeamEnding(reason: .sentExpired))
                } else {
                    try? await Task.sleep(for: .seconds(5))
                }
            }
        }
    }

    /// 거절했거나 수락을 취소한 친구를 표시한다.
    private func watchDeclines(of id: UUID) async {
        var strangers: Set<String> = []
        while !Task.isCancelled, let slot = store.slot(id), slot.waiting == .answers {
            do {
                let phone = try await onboarding.service.nextDecline(excluding: Set(slot.invited.filter(\.hasDeclined).map(\.id)).union(strangers))
                guard !Task.isCancelled else { return }
                if !slot.invited.contains(where: { $0.id == phone }) { strangers.insert(phone) }
                mark(phone, of: id) { friend in
                    friend.hasAccepted = false
                    friend.hasDeclined = true
                }
            } catch {
                guard !Task.isCancelled, error.onboardingFailure != .notConnected else { return }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func mark(_ phone: String, of id: UUID, _ change: (inout InvitedFriend) -> Void) {
        store.edit(slot: id) { slot in
            if let index = slot.invited.firstIndex(where: { $0.id == phone }) { change(&slot.invited[index]) }
        }
    }
}

extension TeamSlot {
    /// 이 팀이 서버에서 기다리는 답
    enum Waiting: Hashable { case answers, choice, hostPlan }

    var waiting: Waiting? {
        switch stage {
        case .waiting: invited.contains { !$0.hasDeclined } ? .answers : nil
        case .pending: .choice
        case .hosted: .hostPlan
        default: nil
        }
    }

    /// 팀원이 있는 팀. 팀원이 자기 휴대폰에서 한 일이 이 팀을 바꿀 수 있다.
    var sharesNews: Bool { inviter != nil && ending == nil }
}

extension OnboardingFailure {
    /// 내가 수락한 초대가 이 실패로 끝났으면 그 까닭. taken은 예전 서버의 답(다른 친구를 골랐음)이라 마감으로 본다: 새 규칙에서는 초대가 끝날 때만 알린다.
    var endsInvite: TeamEnding.Reason? {
        switch self {
        case .inviteEnded(let end): end.receivedReason
        case .taken: .inviteClosed
        default: nil
        }
    }
}

// 받은 답을 그 팀의 자리에 적는 일. 팀 화면(TeamFlowView)과 위의 TeamWatchers가 함께 쓴다.
extension AppStore {
    private func teammate(_ mate: OnboardingTeammate, name: String, photo: UIImage?) -> User {
        User(id: "friend", name: mate.name.isEmpty ? name : mate.name, age: me.age, gender: me.gender, colorIndex: mate.colorIndex, photo: mate.photo ?? photo)
    }

    /// 수락한 친구 가운데 내가 고른 친구와 팀이 됐다. 초대를 보낸 내가 호스트다. 그 사이 초대가 끝났으면 적지 않는다.
    func makeTeam(_ mate: OnboardingTeammate, with friend: InvitedFriend, in id: UUID) {
        let made = teammate(mate, name: friend.name, photo: friend.photo)
        edit(slot: id) { slot in
            guard slot.ending == nil, slot.inviter == nil else { return }
            slot.isHost = true
            slot.inviter = made
        }
    }

    /// 내가 수락한 초대의 친구가 나를 골라 팀이 됐다. 초대한 친구가 호스트다.
    func join(_ mate: OnboardingTeammate, invitedBy inviter: OnboardingInviter, in id: UUID) {
        let made = teammate(mate, name: inviter.name, photo: inviter.photo)
        edit(slot: id) { slot in
            guard slot.ending == nil, slot.acceptedInvite?.token == inviter.token else { return }
            slot.acceptedInvite = nil
            slot.isHost = false
            slot.inviter = made
        }
    }

    /// 호스트가 팀 이름을 짓고 첫 약속을 올렸다. 내가 확인하면 공개된다.
    func take(_ posted: HostPlan, of id: UUID) {
        edit(slot: id) { if $0.ending == nil { $0.team = posted.team } }
        place(posted.plan, in: id, approval: .needsMe)
    }

    /// 팀원이 한 일. 이미 방이 열린 팀에는 나간 것만 적는다: 늦게 온 다른 소식이 방을 지우면 안 된다.
    func take(_ change: TeamChange, of id: UUID) {
        guard let old = slot(id), old.ending == nil else { return }
        if case .left = change {
            // 방이 열려 있으면 약속은 그대로다(민준님 R2 Q3). 진행 중이던 신청은 팀과 함께 끝난다.
            edit(slot: id) { $0.applications = [] }
            return end(slot: id, with: TeamEnding(reason: .teamLeft, name: old.inviter?.name ?? "", photo: old.inviter?.photo))
        }
        guard old.match.room == nil else { return }
        switch change {
        // 올렸거나 고친 팀원은 이미 확인한 것이라, 내가 확인할 차례다.
        // 호스트의 첫 약속은 팀 이름과 함께 따로 온다(take(_: HostPlan)). 그 전에 이 소식이 먼저 오면 이름이 빈 채로 남아서 기다린다.
        case .planned(let plan): if old.team != nil { place(plan, in: id, approval: .needsMe) }
        case .approved(let plan): publish(plan, of: id)
        case .planClosed: endPlan(of: id, because: .closed(by: old.inviter?.name))
        case .opened(let room): openRoom(room, of: id)
        case .left: break
        }
    }

    /// 약속을 공개한 팀의 신청들을 서버와 맞춘다: 새로 들어온 신청, 누가 동의한 것, 네 명이 모두 동의한 것, 끝난 것.
    func watchApplications(of id: UUID) async {
        while !Task.isCancelled, let old = slot(id), old.isPublic {
            do {
                let list = try await meet.nextApplications(team: id.uuidString, known: old.applications)
                guard !Task.isCancelled, let before = slot(id), before.isPublic else { return }
                withAnimation(.rState) { edit(slot: id) { $0.applications = list } }
                announce(since: before)
                // 서버가 같은 목록을 곧바로 다시 주더라도 쉬지 않고 묻지는 않는다.
                try? await Task.sleep(for: .seconds(0.5))
            } catch {
                guard !Task.isCancelled, error.onboardingFailure != .notConnected else { return }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// 앱을 보고 있을 때 온 큰 소식은 진동과 소리로도 알린다: 내가 답할 신청이 새로 생겼거나, 네 명이 모두 동의했다.
    private func announce(since old: TeamSlot) {
        guard let now = slot(old.id) else { return }
        if let agreed = now.agreed, old.agreed == nil {
            Haptic.success()
            AccessibilityNotification.Announcement(tr("\(agreed.other.name) 팀과 네 명이 모두 동의했어요")).post()
        } else if now.applications.filter(\.needsMe).count > old.applications.filter(\.needsMe).count, let news = now.applicationNews {
            Haptic.success()
            AccessibilityNotification.Announcement(news.text).post()
        }
    }

    /// 팀원이 자기 휴대폰에서 한 일을 받아 적는다. 화면은 자리의 값이 바뀐 것을 보고 스스로 맞춘다(TeamFlowView.catchUp).
    func watchMate(of id: UUID, isShown: Bool = false) async {
        while !Task.isCancelled, slot(id)?.sharesNews == true {
            do {
                let change = try await meet.nextTeamChange(team: id.uuidString)
                guard !Task.isCancelled else { return }
                let was = slot(id)?.approval
                withAnimation(.rState) { take(change, of: id) }
                guard isShown else { continue }
                if was != .published, slot(id)?.approval == .published {
                    Haptic.success()
                    AccessibilityNotification.Announcement(tr("약속이 공개됐어요")).post()
                } else {
                    Haptic.light()
                }
            } catch {
                guard !Task.isCancelled, error.onboardingFailure != .notConnected else { return }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }
}
