import SwiftUI

// Server-backed team detail (R2-E-1b + E1c entry points): partner
// projection, team profile CAS edit, condition write/approve/reject,
// block/report for the authorized Team partner, and leave. The team
// screen never claims a match or escrow state that does not exist
// yet (`applied` is null until R4).

struct ServerTeamDetailView: View {
    @Bindable var store: FormationHomeStore
    let teamId: UUID
    let myPhoto: UIImage?

    @State private var team: FormationTeam?
    @State private var loadFailure: FormationFailure?
    @State private var notice: String?
    @State private var profileName = ""
    @State private var profileIntro = ""
    @State private var profileRevision = 0
    @State private var profileLoaded = false
    @State private var asksLeave = false
    @State private var asksBlock = false
    @State private var showsReport = false
    /// See ServerInviteCreateView: after relaunch the unconfirmed
    /// payload exists only as a journal digest, so fields accept
    /// re-entry of the identical values (journal refuses changes).
    @State private var profilePayloadKnown = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    private var flow: FormationFlowStore { store.flow }
    private var profileSlot: String { FormationFlowStore.Slot.teamProfile(teamId) }
    private var leaveSlot: String { FormationFlowStore.Slot.leaveTeam(teamId) }
    private var profileLocked: Bool { flow.hasUnknownOutcome(profileSlot) && profilePayloadKnown }
    private var partner: FormationProfileSummary? {
        team?.partnerProfileSummary
            ?? store.activeTeams.first { $0.teamId == teamId }?.partnerSummary
    }

    var body: some View {
        FormationScreen {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            if loadFailure?.isDefinitiveDenial == true {
                // Disbanded / blocked / non-member are indistinguishable
                // (contract §3): generic unavailable, no retry into a
                // stale relation.
                ContentUnavailableView {
                    Label(tr("더 이상 이용할 수 없어요"), systemImage: "person.2.slash")
                } description: {
                    Text(tr("이 팀은 마무리됐어요."))
                }
            } else if let team {
                partnerCard(team)
                profileCard(team)
                // Real backend path (ServerPlanService); the mock
                // fixture never reaches Release.
                planCard(team)
                conditionCard(team)
                if partnerUserRef(team) != nil { safetyCard(team) }
                leaveCard
            } else if loadFailure != nil {
                ContentUnavailableView {
                    Label(tr("팀을 불러오지 못했어요"), systemImage: "wifi.exclamationmark")
                } description: {
                    Text(tr("연결을 확인하고 다시 시도해 주세요."))
                } actions: {
                    Button(tr("다시 시도")) { Task { await load() } }
                        .buttonStyle(.bordered)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
            }
        }
        .navigationTitle(tr("팀"))
        .task { await load() }
        .refreshable { await load() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await load() } }
        }
        .confirmationDialog(tr("팀에서 나갈까요?"), isPresented: $asksLeave,
                            titleVisibility: .visible) {
            Button(tr("팀 나가기"), role: .destructive) { Task { await leave() } }
            Button(tr("취소"), role: .cancel) {}
        }
        .confirmationDialog(
            partner?.nickname.map { tr("\($0) 님을 차단할까요?") }
                ?? tr("팀원을 차단할까요?"),
            isPresented: $asksBlock, titleVisibility: .visible) {
            Button(tr("차단하기"), role: .destructive) {
                Task { await block() }
            }
            Button(tr("취소"), role: .cancel) {}
        } message: {
            Text(tr("차단하면 팀이 해체되고 서로 다시 만나지 않아요."))
        }
        .sheet(isPresented: $showsReport) {
            if let target = team.flatMap(partnerUserRef) {
                ServerReportSheet(store: store, targetUserRef: target,
                                  teamId: teamId, nickname: partner?.nickname)
            }
        }
        .announcesWarning(notice)
    }

    @ViewBuilder private func partnerCard(_ team: FormationTeam) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    FacePair(size: 64) { TeamFace(photo: myPhoto, size: $0) } front: { size in
                        TeamFace(photo: partner.flatMap { flow.photo(for: $0) }
                            .flatMap(UIImage.init(data:)), size: size)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(partnerTitle).font(.headline)
                        if let region = partner?.region {
                            Text(region).font(.subheadline).foregroundStyle(.secondary)
                        }
                        if let age = partner?.age {
                            Text(tr("\(age)세")).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                if let intro = partner?.intro, !intro.isEmpty {
                    Text(intro).font(.subheadline)
                }
                if let interests = partner?.interestIds, !interests.isEmpty {
                    Text(interests.map(InterestCategory.label(for:))
                        .joined(separator: " · "))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private func profileCard(_ team: FormationTeam) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("팀 프로필")).font(.headline)
                TextField(tr("팀 이름 (최대 12자)"), text: $profileName)
                    .accessibilityIdentifier("foundation-team-profile-name")
                    .disabled(profileLocked)
                    .padding(12)
                    .background(Color.primary.opacity(0.05),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                TextField(tr("팀 소개 (최대 30자)"), text: $profileIntro)
                    .accessibilityIdentifier("foundation-team-profile-intro")
                    .disabled(profileLocked)
                    .padding(12)
                    .background(Color.primary.opacity(0.05),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                if let updated = team.teamProfile?.updatedAt {
                    Text(tr("\(updated.formatted(date: .abbreviated, time: .shortened))에 수정됐어요"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                FormationUnknownNotice(flow: flow, slot: profileSlot,
                                       retryTitle: tr("같은 내용으로 다시 확인")) {
                    Task { await saveProfile() }
                }
                WaitAction(symbol: "", title: tr("팀 프로필 저장")) {
                    Task { await saveProfile() }
                }
                .disabled(flow.isBusy(profileSlot)
                          || profileName.trimmingCharacters(in: .whitespaces).isEmpty
                          || profileName.count > 12 || profileIntro.count > 30)
                .accessibilityIdentifier("foundation-team-profile-save")
            }
        }
    }

    /// Sprint 1 S1-C/E entry: Plan list (create/publish/discovery)
    /// and received/sent applications for this team. The legacy
    /// condition card below stays until the backend contract
    /// supersedes it (SD-01); new journeys start from Plan.
    @ViewBuilder private func planCard(_ team: FormationTeam) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("약속과 미팅")).font(.headline)
                Text(tr("친구와의 약속을 올려 상대 팀을 만나요."))
                    .font(.subheadline).foregroundStyle(.secondary)
                NavigationLink {
                    ServerPlanListView(store: store, teamId: teamId)
                } label: {
                    planEntryLabel(tr("우리 팀 약속"))
                }
                .accessibilityIdentifier("foundation-team-plans")
                NavigationLink {
                    ServerApplicationListView(store: store, teamId: teamId)
                } label: {
                    planEntryLabel(tr("받은·보낸 신청"))
                }
                .accessibilityIdentifier("foundation-team-applications")
            }
        }
    }

    private func planEntryLabel(_ title: String) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    @ViewBuilder private func conditionCard(_ team: FormationTeam) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("약속 조건")).font(.headline)
                Text(conditionStatus(team))
                    .font(.subheadline).foregroundStyle(.secondary)
                NavigationLink {
                    ServerConditionView(store: store, teamId: teamId,
                                        partnerNickname: partner?.nickname)
                } label: {
                    HStack(spacing: 4) {
                        Text(tr("조건 정하기·확인하기"))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.primary)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("foundation-team-condition")
            }
        }
    }

    /// Block/report entry for the server-authorized Team partner
    /// only (Q5). The target userRef comes from the team projection;
    /// no search or arbitrary identifier can reach this card.
    @ViewBuilder private func safetyCard(_ team: FormationTeam) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("안전")).font(.headline)
                if let target = partnerUserRef(team) {
                    FormationUnknownNotice(
                        flow: flow, slot: FormationFlowStore.Slot.block(target),
                        retryTitle: tr("차단 같은 요청으로 다시 확인")) {
                        Task { await block() }
                    }
                }
                HStack(spacing: 4) {
                    WaitAction(symbol: "", title: tr("신고하기")) {
                        showsReport = true
                    }
                    WaitAction(symbol: "", title: tr("차단하기")) {
                        asksBlock = true
                    }
                    .disabled(partnerUserRef(team).map {
                        flow.isBusy(FormationFlowStore.Slot.block($0))
                            || flow.hasUnknownOutcome(
                                FormationFlowStore.Slot.block($0))
                    } ?? true)
                }
                Text(tr("신고와 차단은 별개예요. 신고해도 상대에게 알려지지 않아요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func partnerUserRef(_ team: FormationTeam) -> UUID? {
        team.members?.first { !$0.isMe }?.userRef
            ?? store.activeTeams.first { $0.teamId == teamId }?.partnerUserRef
    }

    private func block() async {
        guard let team, let target = partnerUserRef(team) else { return }
        notice = nil
        do {
            _ = try await flow.blockUser(targetUserRef: target, teamId: teamId)
            Haptic.success()
            dismiss()
        } catch let failure as FormationFailure {
            let slot = FormationFlowStore.Slot.block(target)
            notice = flow.hasUnknownOutcome(slot) ? nil : failure.userMessage
            if failure.requiresRefresh { await load() }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private var leaveCard: some View {
        formationCard {
            VStack(alignment: .leading, spacing: 8) {
                FormationUnknownNotice(flow: flow, slot: leaveSlot,
                                       retryTitle: tr("같은 요청으로 다시 확인")) {
                    Task { await leave() }
                }
                WaitAction(symbol: "", title: tr("팀 나가기")) { asksLeave = true }
                    .disabled(flow.isBusy(leaveSlot) || flow.hasUnknownOutcome(leaveSlot))
                    .accessibilityIdentifier("foundation-team-leave")
                Text(tr("나가면 팀이 해체돼요. 상대 동의는 필요하지 않아요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var partnerTitle: String {
        if let nickname = partner?.nickname, !nickname.isEmpty {
            return tr("\(nickname) 님과의 팀")
        }
        return tr("내 팀")
    }

    private func conditionStatus(_ team: FormationTeam) -> String {
        switch team.teamCondition?.state {
        case .none: tr("아직 약속 조건을 정하지 않았어요")
        case .awaitingPeer: tr("조건 승인을 기다리고 있어요")
        case .approved: tr("약속 조건이 정해졌어요")
        case .rejected: tr("약속 조건을 다시 정해야 해요")
        case .unknown: tr("상태를 확인하고 있어요")
        }
    }

    private func load() async {
        do {
            let loaded = try await flow.teamDetail(teamId: teamId)
            team = loaded
            loadFailure = nil
            // Always track the current server revision: after a
            // relaunch it bounds the digest search for the original
            // expected revision. Field values are only overwritten
            // when no unconfirmed intent is waiting on them.
            profileRevision = loaded.teamProfile?.revision ?? 0
            if !flow.hasUnknownOutcome(profileSlot) {
                profileName = loaded.teamProfile?.name ?? ""
                profileIntro = loaded.teamProfile?.intro ?? ""
            }
            profileLoaded = true
        } catch let failure as FormationFailure {
            loadFailure = failure
            if failure.isDefinitiveDenial {
                team = nil
                flow.purgePhotos()
                await store.refresh()
            }
            if failure.isSessionFailure {
                store.noteChildSessionFailure(failure)
            }
        } catch { loadFailure = .generic }
    }

    private func saveProfile() async {
        notice = nil
        profilePayloadKnown = true
        let name = profileName.trimmingCharacters(in: .whitespaces)
        let intro = profileIntro.trimmingCharacters(in: .whitespaces)
        do {
            let saved = try await flow.saveTeamProfile(
                teamId: teamId, name: name, intro: intro.isEmpty ? nil : intro,
                expectedRevision: profileRevision)
            team = saved
            profileName = saved.teamProfile?.name ?? name
            profileIntro = saved.teamProfile?.intro ?? intro
            profileRevision = saved.teamProfile?.revision ?? profileRevision
        } catch FormationFlowError.payloadMismatch {
            profilePayloadKnown = false
            notice = tr("이전 요청과 같은 내용으로 입력해 주세요.")
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(profileSlot) ? nil : failure.userMessage
            if failure == .versionConflict {
                // CAS reconciliation: if the reload proves the
                // original intent can no longer apply, its journal
                // finishes; the fields then take the server values.
                if let reloaded = try? await flow.reconcileTeamProfile(
                    teamId: teamId, name: name, intro: intro.isEmpty ? nil : intro,
                    expectedRevision: profileRevision) {
                    team = reloaded
                    profileRevision = reloaded.teamProfile?.revision ?? 0
                    if !flow.hasUnknownOutcome(profileSlot) {
                        profileName = reloaded.teamProfile?.name ?? ""
                        profileIntro = reloaded.teamProfile?.intro ?? ""
                    }
                }
            } else if failure.requiresRefresh {
                await load()
            }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func leave() async {
        notice = nil
        do {
            _ = try await flow.leaveTeam(teamId: teamId)
            dismiss()
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(leaveSlot) ? nil : failure.userMessage
            if failure.requiresRefresh { await load() }
        } catch { notice = FormationFailure.generic.userMessage }
    }
}
