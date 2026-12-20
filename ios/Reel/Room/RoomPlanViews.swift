import SwiftUI

// 방 위쪽의 약속 카드와 약속을 제안하는 창 (2026-12-20, 민준님 명세 2.3의 5번).
//   약속 없음 → 누가 제안 → 네 명 동의 → 각자 크레딧 20 맡기기(확정) → 만나는 날 체크인 → 맡긴 크레딧을 돌려받고 참석 크레딧을 받는다.
// 누가 약속을 고치면 동의를 처음부터 다시 받는다. 실제 돈은 쓰지 않는다.

struct RoomPlanCard: View {
    let room: MeetRoom
    let onPropose: () -> Void
    /// 만남을 마치고 방을 닫을 때
    let onClosed: () -> Void
    @Environment(AppStore.self) private var store
    @AppStorage("reel.showDemoButtons") private var showDemoButtons = true
    @State private var isBusy = false
    @State private var warning: String?

    private enum Step { case none, agreeing, depositing, waitingDay, today, missedDay, done }

    private var plan: MeetPlan? { room.plan }
    private var everyone: [String] { room.everyone }

    private var step: Step {
        guard let plan else { return .none }
        if room.isMeetingDone { return .done }
        if !Set(everyone).isSubset(of: plan.agreed) { return .agreeing }
        if !Set(everyone).isSubset(of: plan.deposited) { return .depositing }
        if Calendar.current.isDateInToday(plan.day) { return .today }
        return plan.day < Calendar.current.startOfDay(for: .now) ? .missedDay : .waitingDay
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(tr("약속")).font(.caption.weight(.bold)).foregroundStyle(ReelBrand.accent)
                Spacer()
                Text(progressText).font(.caption.weight(.semibold)).foregroundStyle(.secondary).contentTransition(.numericText())
            }
            if let plan {
                VStack(alignment: .leading, spacing: 3) {
                    Text(plan.date.formatted(.dateTime.month().day().weekday(.abbreviated).hour().minute())).font(.headline)
                    Text([plan.place, plan.activity].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                if step != .done { faces(plan) }
            }
            Text(warning ?? note)
                .font(.footnote)
                .foregroundStyle(warning == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(ReelBrand.warning))
                .fixedSize(horizontal: false, vertical: true)
            actions
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .animation(.rState, value: room.plan)
        .task(id: room.id + "-\(plan?.version ?? 0)") { await watch() }
        .onChange(of: room.isMeetingDone, initial: true) { _, done in if done { settle() } }
        // 내가 크레딧을 맡긴 뒤에 약속이 고쳐지면(새 판), 맡긴 것은 돌려받고 새 약속에 다시 맡긴다. 두 번 빠지지 않게 한다.
        .onChange(of: room.plan) { old, new in
            guard let old, old.deposited.contains(MeetRoom.me), !room.isSettled else { return }
            let isReplaced = new.map { $0.version != old.version && !$0.deposited.contains(MeetRoom.me) } ?? true
            if isReplaced { store.addCredits(MeetPlan.deposit, title: tr("약속이 바뀌어 돌려받음")) }
        }
    }

    /// 지금 단계에서 네 명 중 몇 명이 했는지
    private var progressText: String {
        guard let plan else { return "" }
        switch step {
        case .agreeing: return tr("\(plan.agreed.count)/\(everyone.count) 동의")
        case .depositing: return tr("\(plan.deposited.count)/\(everyone.count) 맡김")
        case .today: return tr("\(plan.checkedIn.count)/\(everyone.count) 도착")
        case .waitingDay:
            let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: .now), to: plan.day).day ?? 0
            return tr("\(days)일 남음")
        case .done: return tr("만남 완료")
        case .none, .missedDay: return ""
        }
    }

    private var note: String {
        guard let plan else { return tr("넷이 되는 날과 장소를 정해요. 누구든 먼저 제안할 수 있어요.") }
        let mine = MeetRoom.me
        switch step {
        case .agreeing:
            return plan.agreed.contains(mine) ? tr("다른 사람의 동의를 기다리고 있어요.") : tr("네 명이 모두 동의하면 다음으로 넘어가요.")
        case .depositing:
            return plan.deposited.contains(mine) ? tr("다른 사람이 크레딧을 맡기면 약속이 확정돼요.")
                : tr("모두 동의했어요. 크레딧 \(MeetPlan.deposit)을 맡기면 약속이 확정되고, 만나서 체크인하면 돌려받아요.")
        case .waitingDay: return tr("약속이 확정됐어요. 만나는 날 약속 장소에서 체크인해요.")
        case .today:
            return plan.checkedIn.contains(mine) ? tr("체크인했어요. 다른 사람을 기다리고 있어요.") : tr("오늘이에요! 약속 장소에 도착하면 체크인해요.")
        case .missedDay: return tr("약속한 날이 지났어요.")
        case .done: return tr("맡긴 크레딧 \(MeetPlan.deposit)을 돌려받고, 참석 크레딧 \(MeetPlan.reward)을 받았어요.")
        case .none: return ""
        }
    }

    /// 네 사람의 얼굴. 지금 단계를 마친 사람은 강조색 테두리가 켜진다.
    private func faces(_ plan: MeetPlan) -> some View {
        let done: Set<String> = switch step {
        case .agreeing: plan.agreed
        case .depositing: plan.deposited
        case .today: plan.checkedIn
        default: Set(everyone)
        }
        return HStack(spacing: 8) {
            ForEach(everyone, id: \.self) { id in
                TeamFace(photo: photo(of: id), size: 28)
                    .saturation(done.contains(id) ? 1 : 0.1)
                    .opacity(done.contains(id) ? 1 : 0.45)
                    .padding(2.5)
                    .overlay { Circle().strokeBorder(done.contains(id) ? ReelBrand.accent : Color.primary.opacity(0.12), lineWidth: 2) }
            }
        }
        .accessibilityHidden(true)
    }

    private func photo(of id: String) -> UIImage? {
        switch id {
        case MeetRoom.me: store.me.photo
        case MeetRoom.mate: store.inviter?.photo
        default: room.other.members.first { $0.id == id }?.photo
        }
    }

    @ViewBuilder private var actions: some View {
        let mine = MeetRoom.me
        if room.closed != nil {
            // 닫힌 방은 여기서 정리하고 다음 팀을 찾으러 간다. 맡겨 둔 크레딧이 있으면 돌려받는다.
            pill(tr("방 닫기"), isMain: true) {
                if plan?.deposited.contains(mine) == true, !room.isSettled {
                    store.match.room?.isSettled = true
                    store.addCredits(MeetPlan.deposit, title: tr("맡긴 크레딧 돌려받음"))
                }
                onClosed()
            }
        } else if let plan {
            switch step {
            case .agreeing:
                HStack(spacing: 8) {
                    if !plan.agreed.contains(mine) { pill(tr("동의하기"), isMain: true, action: agree) }
                    pill(tr("고치기"), isMain: false, action: onPropose)
                }
            case .depositing:
                if !plan.deposited.contains(mine) { pill(tr("크레딧 \(MeetPlan.deposit) 맡기기"), isMain: true, action: deposit) }
            case .today:
                if !plan.checkedIn.contains(mine) { pill(tr("도착했어요"), isMain: true, action: checkIn) }
            case .waitingDay:
                #if DEBUG || REEL_DEMO
                if showDemoButtons { pill("시연: 만나는 날로 넘기기", isMain: false, action: demoJumpToDay) }
                #endif
            case .done:
                HStack(spacing: 8) {
                    pill(room.wantsAgain ? tr("또 만나요 켬") : tr("또 만나요"), isMain: room.wantsAgain, action: toggleAgain)
                    pill(tr("모임 마치기"), isMain: !room.wantsAgain, action: close)
                }
            case .missedDay:
                // 약속한 날이 지났다. 맡긴 크레딧을 어떻게 할지는 서버가 정하고, 화면은 방을 정리할 길만 준다.
                pill(tr("모임 마치기"), isMain: true, action: close)
            case .none:
                EmptyView()
            }
        } else {
            pill(tr("약속 제안하기"), isMain: true, action: onPropose)
        }
    }

    private func pill(_ title: String, isMain: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Text(title).lineLimit(1).minimumScaleFactor(0.8).opacity(isBusy && isMain ? 0 : 1)
                if isBusy, isMain { ProgressView().controlSize(.small).tint(.white) }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isMain ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .contentShape(Capsule())
            .onboardingGlass(in: Capsule(), selected: isMain)
        }
        .buttonStyle(TapStyle())
        .disabled(isBusy)
    }

    // MARK: 하는 일

    private func apply(_ plan: MeetPlan) {
        guard store.match.room?.id == room.id else { return }
        withAnimation(.rState) { store.match.room?.plan = plan }
    }

    private func run(_ fallback: String, _ work: @escaping () async throws -> MeetPlan, then: @escaping () -> Void = {}) {
        guard !isBusy else { return }
        isBusy = true
        warning = nil
        Task {
            do {
                let plan = try await work()
                isBusy = false
                Haptic.success()
                apply(plan)
                then()
            } catch {
                isBusy = false
                Haptic.warning()
                warning = error.meetMessage(fallback)
            }
        }
    }

    private func agree() {
        run(tr("동의하지 못했어요. 다시 눌러 주세요.")) { try await store.meet.agree(room: room.id) }
    }

    private func deposit() {
        guard store.credits >= MeetPlan.deposit else {
            Haptic.warning()
            warning = tr("크레딧이 모자라요. 지금 \(store.credits) 있어요.")
            return
        }
        run(tr("맡기지 못했어요. 다시 눌러 주세요.")) { try await store.meet.deposit(room: room.id) } then: {
            store.addCredits(-MeetPlan.deposit, title: tr("약속 크레딧 맡김"))
        }
    }

    /// 지금 위치를 얻어 체크인한다. 위치를 얻지 못해도 요청은 보내고, 통과시킬지는 서버가 정한다.
    private func checkIn() {
        run(tr("체크인하지 못했어요. 약속 장소 근처에서 다시 눌러 주세요.")) {
            let spot = try? await RegionLocator().current()
            return try await store.meet.checkIn(room: room.id, latitude: spot?.coordinate.latitude, longitude: spot?.coordinate.longitude)
        }
    }

    /// 다른 사람이 동의·예치·체크인한 것을 받아 온다.
    private func watch() async {
        while !Task.isCancelled {
            guard let now = store.match.room, now.id == room.id, now.closed == nil, !now.isMeetingDone else { return }
            do {
                let plan = try await store.meet.nextPlanChange(room: room.id)
                guard !Task.isCancelled else { return }
                apply(plan)
            } catch is CancellationError {
                // 시연 서비스가 "아직 바뀐 것이 없다"고 알린 것이다. 잠깐 쉬고 다시 묻는다(쉬지 않으면 끝없이 도는 반복이 된다).
                guard !Task.isCancelled else { return }
                try? await Task.sleep(for: .seconds(1))
            } catch {
                guard !Task.isCancelled, error.onboardingFailure != .notConnected else { return }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// 네 명이 모두 체크인했을 때 한 번: 맡긴 크레딧을 돌려받고 참석 크레딧을 받는다.
    private func settle() {
        guard store.match.room?.id == room.id, store.match.room?.isSettled == false else { return }
        store.match.room?.isSettled = true
        store.addCredits(MeetPlan.deposit, title: tr("맡긴 크레딧 돌려받음"))
        store.addCredits(MeetPlan.reward, title: tr("만남 참석"))
        Haptic.success()
    }

    private func toggleAgain() {
        let wants = !room.wantsAgain
        Haptic.select()
        withAnimation(.rState) { store.match.room?.wantsAgain = wants }
        Task { try? await store.meet.setWantsAgain(wants, room: room.id) }
    }

    /// 모임을 나의 모임에 남기고 방을 닫는다.
    private func close() {
        guard let plan else { return }
        store.archive.insert(MeetRecord(id: room.id, teamName: room.other.name, names: room.other.members.map(\.name), date: plan.date,
                                        place: plan.place, activity: plan.activity, wantsAgain: room.wantsAgain), at: 0)
        onClosed()
    }

    #if DEBUG || REEL_DEMO
    /// 시연: 약속 날짜를 오늘로 바꿔 체크인까지 눌러 볼 수 있게 한다.
    private func demoJumpToDay() {
        guard var plan else { return }
        plan.day = Calendar.current.startOfDay(for: .now)
        apply(plan)
        if let room = store.match.room { (store.meet as? DemoMeetService)?.adopt(room) }
    }
    #endif
}

// MARK: - 약속 제안

/// 약속을 제안하거나 고치는 창: 날짜(두 팀이 모두 되는 날), 시간, 장소, 할 것.
struct PlanSheet: View {
    let room: MeetRoom
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var day: Date?
    @State private var time = Calendar.current.date(bySettingHour: 19, minute: 0, second: 0, of: .now) ?? .now
    @State private var place = ""
    @State private var activity = ""
    @State private var typed = ""
    @State private var isBusy = false
    @State private var warning: String?
    @State private var didLoad = false

    /// 고를 수 있는 날: 두 팀이 모두 되는 날 중 오늘부터. 없으면 앞으로 일주일.
    private var days: [Date] {
        let today = Calendar.current.startOfDay(for: .now)
        let shared = room.other.days.filter { $0 >= today }.sorted()
        if !shared.isEmpty { return shared }
        return (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
    }

    /// 두 팀이 하고 싶다고 적은 것들
    private var ideas: [String] {
        var seen: Set<String> = []
        return (room.other.activities + (store.plan?.activities.map(\.title) ?? [])).filter { seen.insert($0).inserted }
    }

    private var chosenActivity: String {
        let own = typed.trimmingCharacters(in: .whitespaces)
        return own.isEmpty ? activity : own
    }

    private var isReady: Bool { day != nil && !place.trimmingCharacters(in: .whitespaces).isEmpty && !chosenActivity.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("날짜")) {
                    Picker(tr("날짜"), selection: $day) {
                        ForEach(days, id: \.self) { date in
                            Text(date.formatted(.dateTime.month().day().weekday(.wide))).tag(Optional(date))
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section(tr("시간")) {
                    DatePicker(tr("만나는 시간"), selection: $time, displayedComponents: .hourAndMinute)
                }
                Section {
                    TextField(tr("예: 성수역 3번 출구"), text: $place)
                        .onChange(of: place) { _, new in if new.count > MeetPlan.placeLimit { place = String(new.prefix(MeetPlan.placeLimit)) } }
                } header: {
                    Text(tr("장소"))
                } footer: {
                    Text(tr("만나서 체크인할 곳이에요. 넷이 찾기 쉬운 곳으로 적어요."))
                }
                Section(tr("할 것")) {
                    if !ideas.isEmpty {
                        Picker(tr("할 것"), selection: $activity) {
                            ForEach(ideas, id: \.self) { Text($0).tag($0) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }
                    TextField(tr("직접 적기"), text: $typed)
                        .onChange(of: typed) { _, new in if new.count > TeamPlan.activityLength { typed = String(new.prefix(TeamPlan.activityLength)) } }
                }
                if let warning {
                    Section { Text(warning).font(.footnote).foregroundStyle(ReelBrand.warning) }
                }
            }
            .navigationTitle(room.plan == nil ? tr("약속 제안") : tr("약속 고치기"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("취소")) { dismiss() }.disabled(isBusy) }
                ToolbarItem(placement: .confirmationAction) {
                    if isBusy { ProgressView() } else { Button(tr("제안하기"), action: propose).disabled(!isReady) }
                }
            }
            .interactiveDismissDisabled(isBusy)
            .tint(ReelBrand.accent)
        }
        .onAppear(perform: load)
    }

    /// 이미 약속이 있으면 그 값에서 시작하고, 없으면 가장 이른 날과 상대 팀의 동네·첫 활동을 미리 넣는다.
    private func load() {
        guard !didLoad else { return }
        didLoad = true
        if let plan = room.plan {
            day = days.contains(plan.day) ? plan.day : days.first
            time = plan.date
            place = plan.place
            if ideas.contains(plan.activity) { activity = plan.activity } else { typed = plan.activity }
        } else {
            day = days.first
            activity = ideas.first ?? ""
        }
        if activity.isEmpty { activity = ideas.first ?? "" }
    }

    private func propose() {
        guard let day, isReady, !isBusy else { return }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
        var plan = MeetPlan(day: day, place: place.trimmingCharacters(in: .whitespaces), activity: chosenActivity, proposer: MeetRoom.me)
        plan.hour = parts.hour ?? 19
        plan.minute = parts.minute ?? 0
        isBusy = true
        warning = nil
        Task {
            do {
                let made = try await store.meet.propose(plan, room: room.id)
                isBusy = false
                Haptic.success()
                if store.match.room?.id == room.id { store.match.room?.plan = made }
                dismiss()
            } catch {
                isBusy = false
                Haptic.warning()
                warning = error.meetMessage(tr("제안하지 못했어요. 연결을 확인하고 다시 눌러 주세요."))
            }
        }
    }
}

// MARK: - 신고와 차단

/// 신고하는 창: 누구를, 왜. 신고해도 상대에게 알리지 않는다.
struct ReportSheet: View {
    let people: [MatchPerson]
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var person: String?
    @State private var reason: ReportReason?
    @State private var detail = ""
    @State private var isBusy = false
    @State private var warning: String?
    @State private var didSend = false

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("누구를 신고할까요?")) {
                    Picker(tr("신고할 사람"), selection: $person) {
                        ForEach(people) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section(tr("무슨 일이 있었나요?")) {
                    Picker(tr("신고하는 까닭"), selection: $reason) {
                        ForEach(ReportReason.allCases) { Text($0.title).tag(Optional($0)) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section {
                    TextField(tr("자세한 내용 (선택)"), text: $detail, axis: .vertical)
                        .lineLimit(3...6)
                        .onChange(of: detail) { _, new in if new.count > 300 { detail = String(new.prefix(300)) } }
                } footer: {
                    Text(warning ?? tr("신고해도 상대에게 알리지 않아요. 확인한 뒤 필요한 조치를 해요."))
                        .foregroundStyle(warning == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(ReelBrand.warning))
                }
            }
            .navigationTitle(tr("신고하기"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("취소")) { dismiss() }.disabled(isBusy) }
                ToolbarItem(placement: .confirmationAction) {
                    if isBusy { ProgressView() } else { Button(tr("보내기"), action: send).disabled(person == nil || reason == nil) }
                }
            }
            .interactiveDismissDisabled(isBusy)
            .tint(ReelBrand.accent)
            .alert(tr("신고를 접수했어요"), isPresented: $didSend) {
                Button(tr("확인")) { dismiss() }
            } message: {
                Text(tr("알려 주셔서 고마워요. 이 사람을 다시 만나고 싶지 않으면 차단할 수 있어요."))
            }
        }
        .onAppear { if person == nil, people.count == 1 { person = people.first?.id } }
    }

    private func send() {
        guard let person, let reason, !isBusy else { return }
        isBusy = true
        warning = nil
        Task {
            do {
                try await store.meet.report(person: person, reason: reason, detail: detail.trimmingCharacters(in: .whitespacesAndNewlines))
                isBusy = false
                didSend = true
            } catch {
                isBusy = false
                Haptic.warning()
                warning = error.meetMessage(tr("보내지 못했어요. 연결을 확인하고 다시 눌러 주세요."))
            }
        }
    }
}

/// 차단하는 창. 차단하면 서로 다시 후보로 만나지 않고, 지금 방에서도 나간다.
struct BlockSheet: View {
    let people: [MatchPerson]
    /// 차단한 뒤. 방에서 나가는 일을 맡는다.
    let onBlocked: () -> Void
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var asking: MatchPerson?
    @State private var isBusy = false
    @State private var warning: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(people) { person in
                        Button {
                            asking = person
                        } label: {
                            HStack(spacing: 12) {
                                TeamFace(photo: person.photo, size: 36)
                                Text(person.name).foregroundStyle(.primary)
                                Spacer()
                                Text(tr("차단")).foregroundStyle(.red)
                            }
                        }
                        .disabled(isBusy)
                    }
                } footer: {
                    Text(warning ?? tr("차단하면 서로 다시 만나지 않아요. 지금 방에서도 팀원과 함께 나가요. 상대에게 알리지 않아요."))
                        .foregroundStyle(warning == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(ReelBrand.warning))
                }
            }
            .navigationTitle(tr("차단하기"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("닫기")) { dismiss() }.disabled(isBusy) }
            }
            .interactiveDismissDisabled(isBusy)
            .alert(tr("\(asking?.name ?? "") 님을 차단할까요?"), isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { person in
                Button(tr("차단하기"), role: .destructive) { block(person) }
                Button(tr("취소"), role: .cancel) {}
            } message: { _ in
                Text(tr("나중에 내 정보에서 차단을 풀 수 있어요."))
            }
        }
        .presentationDetents([.medium])
    }

    private func block(_ person: MatchPerson) {
        guard !isBusy else { return }
        isBusy = true
        warning = nil
        Task {
            do {
                try await store.meet.block(person: person.id)
                isBusy = false
                if !store.blocked.contains(where: { $0.id == person.id }) { store.blocked.append(person) }
                Haptic.success()
                dismiss()
                onBlocked()
            } catch {
                isBusy = false
                Haptic.warning()
                warning = error.meetMessage(tr("차단하지 못했어요. 다시 눌러 주세요."))
            }
        }
    }
}
