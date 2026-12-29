import SwiftUI

// S1-C Discovery: scrollable opponent-team cards for one basis Plan.
// Hard filters are server-enforced; activity/region chips are the
// server `p_filter` narrowing (cursor restarts on change).
// AI-generated photos always carry a visible label (PP-OD-14-S2).

struct ServerDiscoveryView: View {
    @Bindable var store: FormationHomeStore
    let basisPlan: PlanSummary
    @State private var filter = DiscoveryFilter.none
    @State private var profileCard: DiscoveryCard?
    @State private var notice: String?
    @Environment(\.scenePhase) private var scenePhase

    private var flow: PlanFlowStore { store.planFlow }
    private var discovery: PlanFlowStore.DiscoveryState { flow.discovery }
    private var visibleCards: [DiscoveryCard] { discovery.cards }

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
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task {
                    await flow.refreshDiscovery()
                    await flow.revalidateDiscoveryPhotos()
                }
            }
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
                    applyFilter(.none)
                }
                ForEach(basisPlan.activityCodes.indices, id: \.self) { index in
                    let code = basisPlan.activityCodes[index]
                    let title = index < basisPlan.activityTitles.count
                        ? basisPlan.activityTitles[index] : code
                    chip(title: title, selected: filter.activityCode == code) {
                        applyFilter(DiscoveryFilter(activityCode: code, regionLabel: nil))
                    }
                }
                if !basisPlan.anywhere {
                    chip(title: basisPlan.regionLabel,
                         selected: filter.regionLabel == basisPlan.regionLabel) {
                        applyFilter(DiscoveryFilter(activityCode: nil,
                                                    regionLabel: basisPlan.regionLabel))
                    }
                }
            }
            .padding(.horizontal, 2)
        }
    }

    private func applyFilter(_ newFilter: DiscoveryFilter) {
        filter = newFilter
        Task { await flow.loadDiscovery(basisPlanId: basisPlan.id, filter: newFilter) }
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

    private func eligibilityText(_ eligibility: DiscoveryEligibility) -> String {
        var lines: [String] = []
        for reason in eligibility.myReasons {
            let line: String = switch reason {
            case "PASS_REQUIRED": tr("본인인증을 마치면 탐색할 수 있어요.")
            case "FACE_VERIFICATION_REQUIRED": tr("얼굴 확인을 마치면 탐색할 수 있어요.")
            case "PHOTO_DISCLOSURE_OFF": tr("미팅 상대에게 프로필 사진 공개를 켜면 탐색할 수 있어요.")
            case "REAL_PHOTO_REQUIRED": tr("실제 사진이 한 장 이상 필요해요.")
            case "UNDERAGE", "AGE_UNVERIFIED": tr("만 19세 이상만 탐색할 수 있어요.")
            case "ACCOUNT_RESTRICTED": tr("계정 이용이 제한돼 탐색할 수 없어요.")
            default: tr("프로필을 마저 채우면 탐색할 수 있어요.")
            }
            lines.append(line)
        }
        if !eligibility.teammateEligible {
            lines.append(tr("팀원도 탐색 준비를 마쳐야 해요."))
        }
        for reason in eligibility.basisReasons {
            let line: String = switch reason {
            case "BASIS_PLAN_NOT_PUBLISHED": tr("약속이 공개되면 탐색할 수 있어요.")
            case "BASIS_PLAN_EXPIRED": tr("약속 시간이 지나 탐색할 수 없어요.")
            default: tr("팀 상태 때문에 탐색할 수 없어요.")
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    @ViewBuilder private var content: some View {
        if discovery.isLoading, discovery.cards.isEmpty {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
            OnboardingCaption(text: tr("맞는 팀을 찾고 있어요"))
        } else if visibleCards.isEmpty, discovery.hasLoaded,
                  filter != .none, discovery.failure == nil {
            // A failed load is never disguised as an empty
            // filter result; the failure branch below wins.
            ContentUnavailableView {
                Label(tr("이 조건의 팀이 아직 없어요"), systemImage: "person.2")
            } description: {
                Text(tr("다른 조건으로 둘러보거나 전체를 보세요."))
            }
        } else if discovery.cards.isEmpty {
            if discovery.failure?.isDefinitiveDenial == true {
                // Definitive denial is not a connection error:
                // no retry, and stale eligibility copy must not
                // imply discovery is merely unprepared.
                ContentUnavailableView {
                    Label(tr("더 이상 이용할 수 없어요"),
                          systemImage: "person.2.slash")
                } description: {
                    Text(tr("이 약속으로는 더 이상 상대 팀을 둘러볼 수 없어요."))
                }
            } else if discovery.failure != nil {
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
            } else if let eligibility = discovery.eligibility, !eligibility.eligible {
                ContentUnavailableView {
                    Label(tr("탐색을 시작할 준비가 필요해요"), systemImage: "person.crop.circle.badge.checkmark")
                } description: {
                    Text(eligibilityText(eligibility))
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
                DiscoveryCardView(store: store, basisPlanId: basisPlan.id,
                                  card: card) { profileCard = card }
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
                    .accessibilityIdentifier("foundation-discovery-more")
                }
            } else {
                OnboardingCaption(text: tr("여기까지예요. 새 팀이 오면 알려 드릴게요."))
            }
        }
    }
}

private struct DiscoveryCardView: View {
    @Bindable var store: FormationHomeStore
    let basisPlanId: UUID
    let card: DiscoveryCard
    let onOpen: () -> Void

    private func facePhoto(_ member: DiscoveryMember?) -> UIImage? {
        guard let photoId = member?.photos.first?.id,
              let data = store.planFlow.cachedPhoto(photoId: photoId,
                                                     basisPlanId: basisPlanId,
                                                     opponentPlanId: card.planId) else { return nil }
        return UIImage(data: data)
    }

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    FacePair(size: 60) {
                        MemberFace(member: card.members.first, size: $0,
                                   photo: facePhoto(card.members.first))
                    } front: { size in
                        MemberFace(member: card.members.dropFirst().first, size: size,
                                   photo: facePhoto(card.members.dropFirst().first))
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
        .accessibilityIdentifier("foundation-discovery-card")
        .task {
            for member in card.members {
                if let photoId = member.photos.first?.id {
                    await store.planFlow.loadPhoto(
                        photoId: photoId, basisPlanId: basisPlanId,
                        opponentPlanId: card.planId)
                }
            }
        }
    }
}

/// Member avatar with the mandatory AI label when any projected
/// photo is AI-generated. Bytes come through the re-authorizing
/// Edge path; the placeholder renders until they arrive.
struct MemberFace: View {
    let member: DiscoveryMember?
    let size: CGFloat
    var photo: UIImage? = nil

    var body: some View {
        TeamFace(photo: photo, size: size)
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
    @Environment(\.scenePhase) private var scenePhase

    private var flow: PlanFlowStore { store.planFlow }
    /// The latest projection of this card; the sheet must
    /// not keep showing (or applying to) a team that a
    /// refresh removed (blocked, withdrawn, ended). After a
    /// successful application the applied state stays.
    private var latestCard: DiscoveryCard? {
        flow.discovery.cards.first { $0.planId == card.planId }
    }
    private var isGone: Bool {
        applied == nil && latestCard == nil
            && flow.discovery.hasLoaded && !flow.discovery.isLoading
            && flow.discovery.basisPlanId == basisPlan.id
    }
    private var current: DiscoveryCard { latestCard ?? card }
    private var applySlot: String {
        PlanFlowStore.Slot.apply(basisPlanId: basisPlan.id, targetPlanId: current.planId)
    }
    /// Server-derived terms preview; its digest is submitted with
    /// the application as the applicant's consent (OD-2/OD-5).
    private var overlapIsEnough: Bool {
        current.termsPreview.endsAt.timeIntervalSince(current.termsPreview.startsAt) >= 3600
    }

    var body: some View {
        FormationScreen {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            if isGone {
                ContentUnavailableView {
                    Label(tr("더 이상 이용할 수 없어요"),
                          systemImage: "person.2.slash")
                } description: {
                    Text(tr("이 팀은 더 이상 둘러볼 수 없어요."))
                } actions: {
                    Button(tr("닫기")) { dismiss() }
                        .buttonStyle(.bordered)
                }
            } else {
            formationCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text(current.teamName).font(.title3.weight(.bold))
                    if let intro = current.teamIntro, !intro.isEmpty {
                        Text(intro).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Label(current.activityTitles.joined(separator: " · "),
                          systemImage: "sparkles").font(.subheadline)
                    Label(PlanFormat.range(current.startsAt, current.endsAt),
                          systemImage: "calendar").font(.subheadline)
                    Label(current.regionLabel, systemImage: "mappin.and.ellipse")
                        .font(.subheadline)
                }
            }
            ForEach(current.members) { member in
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
                .accessibilityIdentifier("foundation-discovery-apply")
                OnboardingCaption(
                    text: tr("신청하면 위 조건에 동의한 것으로 기록되고 상대 팀에게 우리 팀 프로필이 보여요. 조건이 바뀌면 다시 동의가 필요해요. 거절·철회 결과만 상대에게 알려지고, 누가 거절했는지는 공개되지 않아요."))
            }
            }
        }
        .navigationTitle(tr("팀 프로필"))
        .task {
            await flow.refreshDiscovery()
            await flow.revalidateDiscoveryPhotos()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task {
                    await flow.refreshDiscovery()
                    await flow.revalidateDiscoveryPhotos()
                }
            }
        }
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
                    Label(PlanFormat.range(current.termsPreview.startsAt,
                                           current.termsPreview.endsAt),
                          systemImage: "calendar").font(.subheadline)
                } else {
                    OnboardingCaption(
                        text: tr("겹치는 시간이 1시간보다 짧아 신청할 수 없어요."),
                        isWarning: true)
                }
                Label(current.termsPreview.regionLabel, systemImage: "mappin.and.ellipse")
                    .font(.subheadline)
                Label(tr("방지금 1인 \(current.termsPreview.depositAmountKRW)원 · 전원 동의 후 결제하면 확정"),
                      systemImage: "won.circle").font(.subheadline)
            }
        }
    }

    private func memberCard(_ member: DiscoveryMember) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    MemberFace(member: member, size: 60,
                               photo: member.photos.first.flatMap {
                                   flow.cachedPhoto(photoId: $0.id,
                                                    basisPlanId: basisPlan.id,
                                                    opponentPlanId: current.planId)
                                   .flatMap(UIImage.init(data:))
                               })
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
                    HStack(spacing: 10) {
                        if let data = flow.cachedPhoto(photoId: photo.id,
                                               basisPlanId: basisPlan.id,
                                               opponentPlanId: current.planId),
                           let image = UIImage(data: data) {
                            Image(uiImage: image)
                                .resizable().scaledToFill()
                                .frame(width: 56, height: 56)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .accessibilityHidden(true)
                        } else {
                            Image(systemName: photo.kind.requiresAILabel
                                  ? "wand.and.stars" : "person.crop.rectangle")
                                .foregroundStyle(.secondary)
                                .frame(width: 56, height: 56)
                                .accessibilityHidden(true)
                        }
                        Text(photoLabel(photo.kind))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .task {
                        await flow.loadPhoto(photoId: photo.id,
                                             basisPlanId: basisPlan.id,
                                             opponentPlanId: current.planId)
                    }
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
            applied = try await flow.apply(basisPlan: basisPlan, target: current)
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
