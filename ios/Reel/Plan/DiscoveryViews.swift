import SwiftUI

// S1-C Discovery: scrollable opponent-team cards for one basis Plan.
// Hard filters are server-enforced; the client only narrows by the
// activity/region chips the user picks and renders the projection.
// AI-generated photos always carry a visible label (PP-OD-14-S2).

struct ServerDiscoveryView: View {
    @Bindable var store: FormationHomeStore
    let basisPlan: PlanSummary
    @State private var filter = DiscoveryFilter.none
    @State private var profileCard: DiscoveryCard?
    @State private var notice: String?

    private var flow: PlanFlowStore { store.planFlow }
    private var discovery: PlanFlowStore.DiscoveryState { flow.discovery }
    /// Contract discovery has no filter parameters; chips narrow
    /// the already-loaded cards locally.
    private var visibleCards: [DiscoveryCard] {
        discovery.cards.filter { card in
            (filter.activityCode.map { card.activityCodes.contains($0) } ?? true)
                && (filter.regionLabel.map { card.regionLabel == $0 } ?? true)
        }
    }

    var body: some View {
        FormationScreen {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            basisCard
            filterChips
            content
        }
        .navigationTitle(tr("상대 팀 둘러보기"))
        .task {
            // Always re-read on entry: blocked or photo-withdrawn
            // teams must not linger from an earlier projection.
            filter = .none
            await flow.loadDiscovery(basisPlanId: basisPlan.id, filter: .none)
        }
        .refreshable {
            await flow.loadDiscovery(basisPlanId: basisPlan.id, filter: filter)
        }
        .sheet(item: $profileCard) { card in
            NavigationStack {
                DiscoveryTeamProfileView(store: store, basisPlan: basisPlan, card: card)
            }
        }
        .announcesWarning(notice)
    }

    private var basisCard: some View {
        formationCard {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("우리 약속과 맞는 팀")).font(.headline)
                Text(verbatim: "\(basisPlan.activityTitles.joined(separator: " · ")) · "
                     + PlanFormat.range(basisPlan.startsAt, basisPlan.endsAt)
                     + " · \(basisPlan.regionLabel)")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: tr("전체"), selected: filter == .none) {
                    filter = .none
                }
                ForEach(basisPlan.activityCodes.indices, id: \.self) { index in
                    let code = basisPlan.activityCodes[index]
                    let title = index < basisPlan.activityTitles.count
                        ? basisPlan.activityTitles[index] : code
                    chip(title: title, selected: filter.activityCode == code) {
                        filter = DiscoveryFilter(activityCode: code, regionLabel: nil)
                    }
                }
                chip(title: basisPlan.regionLabel,
                     selected: filter.regionLabel == basisPlan.regionLabel) {
                    filter = DiscoveryFilter(activityCode: nil,
                                             regionLabel: basisPlan.regionLabel)
                }
            }
            .padding(.horizontal, 2)
        }
    }

    private func chip(title: String, selected: Bool,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? AnyShapeStyle(.white)
                                 : AnyShapeStyle(.primary))
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(selected ? AnyShapeStyle(ReelBrand.accent)
                            : AnyShapeStyle(Color.primary.opacity(0.07)),
                            in: Capsule())
        }
        .buttonStyle(TapStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var content: some View {
        if discovery.isLoading, discovery.cards.isEmpty {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
            OnboardingCaption(text: tr("맞는 팀을 찾고 있어요"))
        } else if visibleCards.isEmpty, discovery.hasLoaded, filter != .none {
            ContentUnavailableView {
                Label(tr("이 조건의 팀이 아직 없어요"), systemImage: "person.2")
            } description: {
                Text(tr("불러온 팀 안에서 골라 보는 중이에요. 전체를 보거나 팀을 더 불러와 보세요."))
            }
        } else if discovery.cards.isEmpty {
            if discovery.failure != nil {
                ContentUnavailableView {
                    Label(tr("상대 팀을 불러오지 못했어요"),
                          systemImage: "wifi.exclamationmark")
                } description: {
                    Text(tr("연결을 확인하고 다시 시도해 주세요."))
                } actions: {
                    Button(tr("다시 시도")) {
                        Task {
                            await flow.loadDiscovery(basisPlanId: basisPlan.id, filter: filter)
                        }
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                ContentUnavailableView {
                    Label(tr("아직 맞는 팀이 없어요"), systemImage: "person.2")
                } description: {
                    Text(tr("조건이 맞는 팀이 약속을 올리면 여기에 보여요."))
                }
            }
        } else {
            ForEach(visibleCards) { card in
                DiscoveryCardView(card: card) { profileCard = card }
            }
            if discovery.failure != nil {
                failureRow { Task { await flow.loadMoreDiscovery() } }
            } else if discovery.hasMore {
                if discovery.isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 12)
                } else {
                    WaitAction(symbol: "", title: tr("팀 더 보기")) {
                        Task { await flow.loadMoreDiscovery() }
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                OnboardingCaption(text: tr("여기까지예요. 새 팀이 오면 알려 드릴게요."))
            }
        }
    }
}

private struct DiscoveryCardView: View {
    let card: DiscoveryCard
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    FacePair(size: 60) {
                        MemberFace(member: card.members.first, size: $0)
                    } front: { size in
                        MemberFace(member: card.members.dropFirst().first, size: size)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(card.teamName).font(.headline).lineLimit(1)
                        Text(card.members.map(\.nickname).joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        if let intro = card.teamIntro, !intro.isEmpty {
                            Text(intro).font(.footnote).foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                    PlanStatusPill(text: card.activityTitles.joined(separator: " · "))
                    PlanStatusPill(text: card.regionLabel)
                }
                Text(verbatim: PlanFormat.range(card.startsAt, card.endsAt))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .background(Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .accessibilityElement(children: .combine)
        .accessibilityHint(tr("팀 프로필 보기"))
    }
}

/// Member avatar with the mandatory AI label when any projected
/// photo is AI-generated. Photo bytes arrive through the
/// re-authorizing photo path once the backend contract lands; until
/// then the placeholder face renders and the label still shows.
struct MemberFace: View {
    let member: DiscoveryMember?
    let size: CGFloat

    var body: some View {
        TeamFace(photo: nil, size: size)
            .overlay(alignment: .bottom) {
                if member?.photos.contains(where: { $0.kind.requiresAILabel }) == true {
                    Text(tr("AI 포함"))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.65), in: Capsule())
                        .offset(y: 6)
                        .accessibilityLabel(tr("AI로 생성된 사진이 포함돼 있어요"))
                }
            }
    }
}

// MARK: - 팀·개인 프로필 + 신청

struct DiscoveryTeamProfileView: View {
    @Bindable var store: FormationHomeStore
    let basisPlan: PlanSummary
    let card: DiscoveryCard
    @State private var notice: String?
    @State private var applied: ApplicationDetail?
    @Environment(\.dismiss) private var dismiss

    private var flow: PlanFlowStore { store.planFlow }
    private var applySlot: String {
        PlanFlowStore.Slot.apply(basisPlanId: basisPlan.id, targetPlanId: card.planId)
    }
    /// Server-derived terms preview; its digest is submitted with
    /// the application as the applicant's consent (OD-2/OD-5).
    private var overlapIsEnough: Bool {
        card.termsPreview.endsAt.timeIntervalSince(card.termsPreview.startsAt) >= 3600
    }

    var body: some View {
        FormationScreen {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            formationCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text(card.teamName).font(.title3.weight(.bold))
                    if let intro = card.teamIntro, !intro.isEmpty {
                        Text(intro).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Label(card.activityTitles.joined(separator: " · "),
                          systemImage: "sparkles").font(.subheadline)
                    Label(PlanFormat.range(card.startsAt, card.endsAt),
                          systemImage: "calendar").font(.subheadline)
                    Label(card.regionLabel, systemImage: "mappin.and.ellipse")
                        .font(.subheadline)
                }
            }
            ForEach(card.members) { member in
                memberCard(member)
            }
            if let applied {
                formationCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(tr("신청했어요")).font(.headline)
                        Text(tr("양 팀 네 명 모두 동의하면 임시 예약이 잡혀요. 아직 미팅이 확정된 건 아니에요."))
                            .font(.subheadline).foregroundStyle(.secondary)
                        NavigationLink {
                            ServerApplicationDetailView(store: store,
                                                        teamId: basisPlan.teamId,
                                                        applicationId: applied.id)
                        } label: {
                            Text(tr("신청 상태 보기"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                    }
                }
            } else {
                termsPreview
                if flow.hasUnknownOutcome(applySlot) {
                    OnboardingCaption(
                        text: tr("이전 요청의 결과를 확인하지 못했어요. 같은 내용으로 다시 확인해 주세요."),
                        isWarning: true)
                }
                OnboardingPrimaryButton(
                    title: flow.hasUnknownOutcome(applySlot)
                        ? tr("같은 요청으로 다시 확인") : tr("이 팀에게 미팅 신청하기"),
                    isWide: true, showsArrow: false,
                    isBusy: flow.isBusy(applySlot)
                ) {
                    Task { await apply() }
                }
                .disabled(flow.isBusy(applySlot) || !overlapIsEnough)
                OnboardingCaption(
                    text: tr("신청하면 위 조건에 동의한 것으로 기록되고 상대 팀에게 우리 팀 프로필이 보여요. 조건이 바뀌면 다시 동의가 필요해요. 거절·철회 결과만 상대에게 알려지고, 누가 거절했는지는 공개되지 않아요."))
            }
        }
        .navigationTitle(tr("팀 프로필"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(tr("닫기")) { dismiss() }
            }
        }
        .announcesWarning(notice)
    }

    private var termsPreview: some View {
        formationCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("신청하면 동의하게 되는 조건")).font(.headline)
                if overlapIsEnough {
                    Label(PlanFormat.range(card.termsPreview.startsAt,
                                           card.termsPreview.endsAt),
                          systemImage: "calendar").font(.subheadline)
                } else {
                    OnboardingCaption(
                        text: tr("겹치는 시간이 1시간보다 짧아 신청할 수 없어요."),
                        isWarning: true)
                }
                Label(card.termsPreview.regionLabel, systemImage: "mappin.and.ellipse")
                    .font(.subheadline)
                Label(tr("방지금 1인 \(card.termsPreview.depositAmountKRW)원 · 전원 동의 후 결제하면 확정"),
                      systemImage: "won.circle").font(.subheadline)
            }
        }
    }

    private func memberCard(_ member: DiscoveryMember) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    MemberFace(member: member, size: 60)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(member.nickname).font(.headline)
                        Text(memberMeta(member))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                if let intro = member.intro, !intro.isEmpty {
                    Text(intro).font(.subheadline)
                }
                if !member.interestLabels.isEmpty {
                    Text(member.interestLabels.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(member.photos) { photo in
                    HStack(spacing: 8) {
                        Image(systemName: photo.kind.requiresAILabel
                              ? "wand.and.stars" : "person.crop.rectangle")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text(photoLabel(photo.kind))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func photoLabel(_ kind: DiscoveryPhotoKind) -> String {
        switch kind {
        case .real: tr("실제 사진")
        case .aiGenerated: tr("AI로 생성된 사진")
        case .unknown: tr("사진")
        }
    }

    private func memberMeta(_ member: DiscoveryMember) -> String {
        var parts: [String] = []
        if let age = member.age { parts.append(tr("\(age)세")) }
        if let gender = member.genderLabel { parts.append(gender) }
        return parts.joined(separator: " · ")
    }

    private func apply() async {
        notice = nil
        do {
            applied = try await flow.apply(basisPlan: basisPlan, target: card)
            Haptic.success()
        } catch FormationFlowError.payloadMismatch {
            notice = tr("이전 요청과 같은 내용으로 확인해 주세요.")
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(applySlot) ? nil : failure.userMessage
            if failure == .duplicate || failure.requiresRefresh {
                await flow.loadDiscovery(basisPlanId: basisPlan.id,
                                         filter: flow.discovery.filter)
            }
        } catch { notice = FormationFailure.generic.userMessage }
    }
}
