import SwiftUI

// Server-backed team condition (R2-E-1c / E1-6 condition half):
// write a new immutable version, peer approve/reject bound to the
// exact version, stale-version reload. `applied` is null until R4:
// an approved condition is never presented as matching start, and
// no escrow/round UI exists here. Fresh submissions enforce the Q2
// client minimum; a same-payload retry of an unconfirmed intent is
// never blocked by the clock (the server replays it).

struct ServerConditionView: View {
    @Bindable var store: FormationHomeStore
    let teamId: UUID
    let partnerNickname: String?

    @State private var notice: String?
    @State private var isEditing = false
    @State private var selectedDays: Set<String> = []
    @State private var hoursByDay: [String: Set<Int>] = [:]
    @State private var focusedDay: String?
    @State private var activities: [String] = []
    @State private var activityDraft = ""
    @State private var anywhere = false
    @State private var regionCode = ""
    @State private var payloadKnown = false
    @State private var asksReject = false

    private var flow: FormationFlowStore { store.flow }
    private var draft: FormationConditionDraft? { flow.conditionDraft(teamId: teamId) }
    private var saveSlot: String { FormationFlowStore.Slot.conditionSave(teamId) }
    private var decideSlot: String {
        FormationFlowStore.Slot.conditionDecide(
            draft?.conditionVersionId ?? teamId)
    }
    private var saveLocked: Bool {
        flow.hasUnknownOutcome(saveSlot) && payloadKnown
    }
    private var isMine: Bool {
        draft.map { $0.authorRef == store.accountId } ?? false
    }

    private var schedule: FormationConditionSchedule {
        FormationConditionSchedule(
            timezone: "Asia/Seoul",
            days: selectedDays.sorted().map {
                .init(date: $0, hourSlots: (hoursByDay[$0] ?? []).sorted())
            })
    }

    private var canonical: (schedule: FormationConditionSchedule,
                            activities: [String], regionCode: String?) {
        FormationFlowStore.canonicalCondition(
            schedule: schedule, activities: activities,
            regionCode: regionCode, anywhere: anywhere)
    }

    private var isSubmittable: Bool {
        let value = canonical
        return FormationConditionValidation.isSubmittable(
                schedule: value.schedule, activities: value.activities,
                regionCode: value.regionCode, anywhere: anywhere)
            && (anywhere || value.regionCode.map(
                FormationConditionValidation.isValidRegionCode) == true)
            && FormationConditionValidation.isWithinServerDateRange(
                schedule: value.schedule)
    }

    var body: some View {
        FormationScreen {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            if flow.conditionFailure[teamId] == .unavailable {
                ContentUnavailableView {
                    Label(tr("더 이상 이용할 수 없어요"), systemImage: "person.2.slash")
                } description: {
                    Text(tr("이 팀은 마무리됐어요."))
                }
            } else if !flow.hasLoadedCondition(teamId: teamId) {
                if flow.conditionFailure[teamId] != nil {
                    ContentUnavailableView {
                        Label(tr("조건을 불러오지 못했어요"),
                              systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(tr("연결을 확인하고 다시 시도해 주세요."))
                    } actions: {
                        Button(tr("다시 시도")) { Task { await load() } }
                            .buttonStyle(.bordered)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
                }
            } else {
                statusCard
                if let draft, !isEditing { summaryCard(draft) }
                if let draft, canDecide(draft) { decideCard(draft) }
                if let draft, !canDecide(draft),
                   flow.hasUnknownOutcome(decideSlot) {
                    // Applied-but-unconfirmed decide: the projection
                    // already moved on, but the journal intent still
                    // needs its same-key confirmation path.
                    formationCard {
                        FormationUnknownNotice(
                            flow: flow, slot: decideSlot,
                            retryTitle: tr("같은 결정으로 다시 확인")) {
                            Task { await retryDecide(draft) }
                        }
                    }
                }
                if isEditing || draft == nil { editorCard }
            }
        }
        .navigationTitle(tr("약속 조건"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog(tr("이 조건을 반려할까요?"), isPresented: $asksReject,
                            titleVisibility: .visible) {
            Button(tr("반려하기"), role: .destructive) {
                if let draft { Task { await decide(draft, approve: false) } }
            }
            Button(tr("취소"), role: .cancel) {}
        } message: {
            Text(tr("반려하면 새 조건을 다시 정해야 해요."))
        }
        .announcesWarning(notice)
    }

    private func canDecide(_ draft: FormationConditionDraft) -> Bool {
        draft.state == .awaitingPeer && !isMine && draft.myDecision == nil
    }

    @ViewBuilder private var statusCard: some View {
        formationCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(statusTitle).font(.headline)
                Text(statusDetail)
                    .font(.subheadline).foregroundStyle(.secondary)
                if draft?.state == .approved {
                    Text(tr("조건 승인은 매칭 시작이 아니에요."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if draft != nil, !isEditing {
                    WaitAction(symbol: "", title: tr("조건 새로 정하기")) {
                        beginEditing()
                    }
                    .disabled(flow.isBusy(saveSlot))
                }
            }
        }
    }

    private var statusTitle: String {
        switch draft?.state {
        case .none: tr("아직 약속 조건을 정하지 않았어요")
        case .awaitingPeer:
            isMine ? tr("상대 승인을 기다리고 있어요") : tr("조건을 확인해 주세요")
        case .approved: tr("약속 조건이 정해졌어요")
        case .rejected: tr("조건이 반려됐어요")
        case .unknown: tr("상태를 확인하고 있어요")
        }
    }

    private var statusDetail: String {
        switch draft?.state {
        case .none:
            tr("되는 날과 시간, 하고 싶은 것, 지역을 정해 보세요.")
        case .awaitingPeer:
            isMine
                ? tr("작성한 조건은 내 승인이 된 상태예요. 상대가 승인하면 정해져요.")
                : tr("상대가 정한 조건이에요. 승인하거나 반려할 수 있어요.")
        case .approved:
            tr("둘 다 승인한 조건이에요. 조건을 바꾸면 승인은 다시 받아야 해요.")
        case .rejected:
            tr("새 조건을 정하면 이전 승인은 효력이 없어요.")
        case .unknown:
            tr("최신 상태를 다시 불러와 주세요.")
        }
    }

    @ViewBuilder private func summaryCard(_ draft: FormationConditionDraft) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(draft.schedule.days, id: \.date) { day in
                    HStack(alignment: .top, spacing: 10) {
                        Text(verbatim: dayLabel(day.date))
                            .font(.subheadline.weight(.semibold))
                        Text(verbatim: day.hourSlots
                            .map { tr("\($0)시") }.joined(separator: ", "))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if !draft.activities.isEmpty {
                    Text(verbatim: draft.activities.joined(separator: " · "))
                        .font(.subheadline)
                }
                Text(draft.anywhere
                     ? tr("지역은 어디든 가능해요")
                     : tr("\(draft.regionCode ?? "")에서 만나요"))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func decideCard(_ draft: FormationConditionDraft) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 8) {
                FormationUnknownNotice(
                    flow: flow, slot: decideSlot,
                    retryTitle: tr("같은 결정으로 다시 확인")) {
                    Task { await retryDecide(draft) }
                }
                HStack(spacing: 4) {
                    WaitAction(symbol: "", title: tr("승인하기")) {
                        Task { await decide(draft, approve: true) }
                    }
                    .accessibilityIdentifier("foundation-condition-approve")
                    WaitAction(symbol: "", title: tr("반려하기")) {
                        asksReject = true
                    }
                    .accessibilityIdentifier("foundation-condition-reject")
                }
                .disabled(flow.isBusy(decideSlot)
                          || flow.hasUnknownOutcome(decideSlot))
            }
        }
    }

    @ViewBuilder private var editorCard: some View {
        formationCard {
            VStack(alignment: .leading, spacing: 14) {
                Text(draft == nil ? tr("조건 정하기") : tr("새 조건 정하기"))
                    .font(.headline)
                dayPicker
                hourPicker
                activityEditor
                regionEditor
                if !isSubmittable, !flow.hasUnknownOutcome(saveSlot) {
                    Text(tr("미래 날짜 하루 이상과 시간 하나 이상을 골라 주세요."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                FormationUnknownNotice(
                    flow: flow, slot: saveSlot,
                    retryTitle: tr("같은 내용으로 다시 확인")) {
                    Task { await save() }
                }
                HStack(spacing: 4) {
                    WaitAction(symbol: "", title: tr("조건 저장")) {
                        Task { await save() }
                    }
                    .disabled(flow.isBusy(saveSlot)
                              || (!isSubmittable
                                  && !flow.hasUnknownOutcome(saveSlot)))
                    .accessibilityIdentifier("foundation-condition-save")
                    if draft != nil {
                        WaitAction(symbol: "", title: tr("취소")) {
                            isEditing = false
                        }
                        .disabled(flow.hasUnknownOutcome(saveSlot))
                    }
                }
            }
        }
    }

    private var dayChoices: [String] {
        Self.dayChoices(
            today: Date(),
            // An unconfirmed save must stay re-enterable identically
            // after its slots pass or beyond the fresh horizon:
            // the server replays the receipt regardless of the
            // clock, but only for the exact original payload. A
            // picker limited to the next 31 days would deadlock
            // the slot once the original date leaves that window.
            includeOutOfHorizon: flow.hasUnknownOutcome(saveSlot),
            extraDays: Array(selectedDays)
                + (draft?.schedule.days.map(\.date) ?? []))
    }

    static func dayChoices(today: Date, includeOutOfHorizon: Bool,
                           extraDays: [String]) -> [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul") ?? .current
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let start = calendar.startOfDay(for: today)
        let offsets = includeOutOfHorizon ? Array(-366...366) : Array(0..<31)
        var days = Set(offsets.compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: start)
                .map { formatter.string(from: $0) }
        })
        days.formUnion(extraDays)
        return days.sorted()
    }

    @ViewBuilder private var dayPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("되는 날")).font(.subheadline.weight(.semibold))
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(dayChoices, id: \.self) { day in
                        let isOn = selectedDays.contains(day)
                        Button {
                            Haptic.select()
                            if isOn {
                                selectedDays.remove(day)
                                hoursByDay[day] = nil
                                if focusedDay == day {
                                    focusedDay = selectedDays.sorted().first
                                }
                            } else {
                                selectedDays.insert(day)
                                focusedDay = day
                            }
                        } label: {
                            VStack(spacing: 2) {
                                Text(verbatim: weekdayLabel(day))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(verbatim: dayNumberLabel(day))
                                    .font(.body.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(isOn
                                        ? Color(uiColor: .systemBackground)
                                        : .primary)
                                    .frame(width: 42, height: 42)
                                    .contentShape(Circle())
                                    .onboardingGlass(in: Circle(), selected: isOn,
                                                     tint: .primary)
                            }
                        }
                        .buttonStyle(TapStyle(scale: 0.9))
                        .disabled(saveLocked)
                        .accessibilityLabel(dayLabel(day))
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    @ViewBuilder private var hourPicker: some View {
        if let focusedDay, selectedDays.contains(focusedDay) {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("\(dayLabel(focusedDay)) 되는 시간"))
                    .font(.subheadline.weight(.semibold))
                if selectedDays.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(selectedDays.sorted(), id: \.self) { day in
                                Button(dayLabel(day)) { self.focusedDay = day }
                                    .font(.footnote.weight(
                                        day == focusedDay ? .bold : .regular))
                                    .frame(minHeight: 44)
                                    .disabled(saveLocked)
                            }
                        }
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6),
                                         count: 6), spacing: 8) {
                    ForEach(0...23, id: \.self) { hour in
                        let isOn = hoursByDay[focusedDay]?.contains(hour) == true
                        Button {
                            Haptic.select()
                            if isOn { hoursByDay[focusedDay]?.remove(hour) }
                            else { hoursByDay[focusedDay, default: []].insert(hour) }
                        } label: {
                            Text(verbatim: "\(hour)")
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(isOn
                                    ? Color(uiColor: .systemBackground) : .primary)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(RoundedRectangle(
                                    cornerRadius: 12, style: .continuous))
                                .onboardingGlass(
                                    in: RoundedRectangle(cornerRadius: 12,
                                                         style: .continuous),
                                    selected: isOn, tint: .primary)
                        }
                        .buttonStyle(TapStyle(scale: 0.92))
                        .disabled(saveLocked)
                        .accessibilityLabel(tr("\(hour)시"))
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
            }
        }
    }

    @ViewBuilder private var activityEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("하고 싶은 것 (선택, 최대 5개)"))
                .font(.subheadline.weight(.semibold))
            if !activities.isEmpty {
                ChipFlowLayout(spacing: 8) {
                    ForEach(activities, id: \.self) { activity in
                        Button {
                            Haptic.select()
                            activities.removeAll { $0 == activity }
                        } label: {
                            HStack(spacing: 7) {
                                Text(verbatim: activity).fixedSize()
                                Image(systemName: "xmark")
                                    .font(.caption.weight(.bold)).opacity(0.8)
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .contentShape(Capsule())
                            .onboardingGlass(in: Capsule(), selected: true)
                        }
                        .buttonStyle(TapStyle())
                        .disabled(saveLocked)
                        .accessibilityLabel(activity)
                        .accessibilityHint(tr("누르면 빠져요"))
                    }
                }
            }
            HStack(spacing: 8) {
                TextField(tr("예: 성수에서 저녁"), text: $activityDraft)
                    .accessibilityIdentifier("foundation-condition-activity-input")
                    .disabled(saveLocked || activities.count >= 5)
                    .padding(12)
                    .background(Color.primary.opacity(0.05),
                                in: RoundedRectangle(cornerRadius: 14,
                                                     style: .continuous))
                    .submitLabel(.done)
                    .onSubmit { addActivity() }
                Button(tr("추가")) { addActivity() }
                    .frame(minHeight: 44)
                    .disabled(saveLocked || activities.count >= 5
                              || activityDraft.trimmingCharacters(
                                  in: .whitespaces).isEmpty)
            }
        }
    }

    @ViewBuilder private var regionEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(tr("지역은 어디든 가능해요"), isOn: $anywhere)
                .accessibilityIdentifier("foundation-condition-anywhere")
                .tint(ReelBrand.accent)
                .disabled(saveLocked)
            if !anywhere {
                TextField(tr("지역 (예: 강남구)"), text: $regionCode)
                    .accessibilityIdentifier("foundation-condition-region-input")
                    .disabled(saveLocked)
                    .padding(12)
                    .background(Color.primary.opacity(0.05),
                                in: RoundedRectangle(cornerRadius: 14,
                                                     style: .continuous))
                if !regionCode.isEmpty,
                   !FormationConditionValidation.isValidRegionCode(regionCode) {
                    Text(tr("구·시·군 단위 지역을 적어 주세요."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func addActivity() {
        let value = activityDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 20,
              !activities.contains(value), activities.count < 5 else {
            if !value.isEmpty { Haptic.warning() }
            return
        }
        Haptic.light()
        activities.append(value)
        activityDraft = ""
    }

    private func beginEditing() {
        if let draft {
            // Keep every draft day: dayChoices always includes the
            // selected/draft days, so past or beyond-horizon days
            // stay visible and deselectable instead of being
            // silently dropped (which would also make an
            // unconfirmed save's identical payload unrecoverable).
            selectedDays = Set(draft.schedule.days.map(\.date))
            hoursByDay = Dictionary(uniqueKeysWithValues:
                draft.schedule.days.map { ($0.date, Set($0.hourSlots)) })
            focusedDay = draft.schedule.days.first?.date
            activities = draft.activities
            anywhere = draft.anywhere
            regionCode = draft.regionCode ?? ""
        }
        isEditing = true
    }

    private func load() async {
        do {
            _ = try await flow.loadCondition(teamId: teamId)
            if draft == nil, !isEditing { isEditing = true }
        } catch {
            // Failure state renders from conditionFailure.
        }
    }

    private func save() async {
        notice = nil
        payloadKnown = true
        let value = canonical
        do {
            _ = try await flow.saveCondition(
                teamId: teamId, expectedBaseVersion: draft?.version ?? 0,
                schedule: value.schedule, activities: value.activities,
                regionCode: value.regionCode, anywhere: anywhere)
            Haptic.success()
            isEditing = false
        } catch FormationFlowError.payloadMismatch {
            payloadKnown = false
            notice = tr("이전 요청과 같은 내용으로 입력해 주세요.")
        } catch FormationClientError.validation {
            notice = tr("입력값을 확인해 주세요")
        } catch let failure as FormationFailure {
            if failure == .versionConflict {
                notice = flow.hasUnknownOutcome(saveSlot)
                    ? nil
                    : tr("조건이 바뀌었어요. 최신 내용을 확인하고 다시 정해 주세요.")
                if !flow.hasUnknownOutcome(saveSlot) { isEditing = false }
            } else {
                notice = flow.hasUnknownOutcome(saveSlot)
                    ? nil : failure.userMessage
            }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func decide(_ draft: FormationConditionDraft, approve: Bool) async {
        notice = nil
        do {
            _ = try await flow.decideCondition(
                teamId: teamId, draft: draft, approve: approve)
            Haptic.success()
        } catch let failure as FormationFailure {
            if failure == .versionConflict {
                notice = flow.hasUnknownOutcome(decideSlot)
                    ? nil
                    : tr("조건이 바뀌었어요. 최신 내용을 확인해 주세요.")
            } else {
                notice = flow.hasUnknownOutcome(decideSlot)
                    ? nil : failure.userMessage
            }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func retryDecide(_ draft: FormationConditionDraft) async {
        notice = nil
        do {
            if try await flow.retryDecideCondition(
                teamId: teamId, draft: draft) != nil {
                Haptic.success()
            }
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(decideSlot)
                ? nil : failure.userMessage
        } catch { notice = FormationFailure.generic.userMessage }
    }

    // MARK: Date labels (Asia/Seoul)

    private func parsedDay(_ value: String) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul") ?? .current
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.date(from: value)
    }

    private func dayLabel(_ value: String) -> String {
        guard let date = parsedDay(value) else { return value }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul") ?? .current
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "M월 d일 EEEE"
        return formatter.string(from: date)
    }

    private func weekdayLabel(_ value: String) -> String {
        guard let date = parsedDay(value) else { return "" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul") ?? .current
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "EEEEE"
        return formatter.string(from: date)
    }

    private func dayNumberLabel(_ value: String) -> String {
        value.split(separator: "-").last.map { String(Int($0) ?? 0) } ?? value
    }
}
