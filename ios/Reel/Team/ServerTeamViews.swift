import SwiftUI

// Server-backed team detail (R2-E-1b): partner projection, team
// profile CAS edit, and leave. Condition editing/approval and
// safety (block/report) entry points are E1c and intentionally
// absent here; the condition state is shown read-only from the
// server projection so the team screen does not claim a match or
// escrow state that does not exist yet.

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
    /// See ServerInviteCreateView: after relaunch the unconfirmed
    /// payload exists only as a journal digest, so fields accept
    /// re-entry of the identical values (journal refuses changes).
    @State private var profilePayloadKnown = false
    @Environment(\.dismiss) private var dismiss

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
            if loadFailure == .unavailable {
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
                conditionCard(team)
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
        .confirmationDialog(tr("팀에서 나갈까요?"), isPresented: $asksLeave,
                            titleVisibility: .visible) {
            Button(tr("팀 나가기"), role: .destructive) { Task { await leave() } }
            Button(tr("취소"), role: .cancel) {}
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
                    .disabled(profileLocked)
                    .padding(12)
                    .background(Color.primary.opacity(0.05),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                TextField(tr("팀 소개 (최대 30자)"), text: $profileIntro)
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
            }
        }
    }

    @ViewBuilder private func conditionCard(_ team: FormationTeam) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("약속 조건")).font(.headline)
                Text(conditionStatus(team))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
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
            if failure == .unavailable {
                team = nil
                flow.purgePhotos()
                await store.refresh()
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
