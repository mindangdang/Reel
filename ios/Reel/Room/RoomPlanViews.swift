import SwiftUI

// 약속 시트와 뭐 할지 고르기 (2026-12-20 처음, 2026-12-22 다시 짬).
// 날짜·시간·동네는 네 명이 동의할 때 이미 정해졌고, 방에서는 뭐 할지만 고른다. 누가 약속을 제안하고, 네 명이 동의하고, 크레딧을 맡기던 단계는 없앴다
// (2026-12-22 사용자: "우리가 이미 약속 시간까지 다 잡아주고 그냥 뭐 할지만 정하는 형식임").
//   뭐 할지 고르는 중 → 네 명이 다 고르면 가장 많이 고른 것으로 정해짐 → 만나는 날 체크인 → 맡긴 1만 원을 돌려받는다.
// 2026-12-25 새 기획에서 크레딧 대신 한 사람에 1만 원을 맡긴다. 맡긴 크레딧(heldCredits)은 늘 0이라, 남아 있는 크레딧 정리 코드는 아무 일도 하지 않는다.

// MARK: - 약속 단계와 받아 오기

/// 약속이 어디까지 왔는지. 약속 시트와 방 위쪽, "나" 화면의 팀 줄이 함께 쓴다.
enum PlanStep { case choosing, chosen, today, missedDay, done }

extension MeetRoom {
    var planStep: PlanStep {
        if isMeetingDone { return .done }
        let left = plan.daysLeft
        if left == 0 { return .today }
        if left < 0 { return .missedDay }
        return plan.activity == nil ? .choosing : .chosen
    }

    /// 뭐 할지 고를 수 있는지: 만나는 날 전까지. 만나는 날인데도 정해지지 않았으면 그날도 고른다.
    var canChoose: Bool { closed == nil && ([.choosing, .chosen].contains(planStep) || (planStep == .today && plan.activity == nil)) }

    /// 뭐 할지 고른 사람 수
    var pickers: Int { everyone.filter { plan.picks[$0]?.isEmpty == false }.count }

    /// 방 머리줄의 이름 아래와 "나" 화면의 팀 줄에 쓰는 짧은 한 줄: 며칠 뒤에 만나는지.
    var shortStatus: String {
        if closed != nil { return tr("방이 닫혔어요") }
        switch planStep {
        case .done: return tr("만남 완료")
        case .missedDay: return tr("약속한 날이 지났어요")
        case .choosing, .chosen, .today:
            let days = plan.daysLeft
            return days == 0 ? tr("오늘 \(plan.timeText)에 만나요") : days == 1 ? tr("내일 \(plan.timeText)에 만나요") : tr("\(days)일 뒤 만나요")
        }
    }

    /// 내 차례가 남았는지(뭐 할지 고르기, 만나는 날의 체크인). 방이 닫혔으면 아니다.
    var awaitsMe: Bool {
        guard closed == nil else { return false }
        switch planStep {
        case .choosing: return plan.picks[Self.me]?.isEmpty != false
        case .today: return !plan.checkedIn.contains(Self.me)
        default: return false
        }
    }
}

extension MeetPlan {
    /// "12월 24일 목요일 오후 7시". 분이 있으면 "오후 7:30".
    var whenText: String { text(.dateTime.month().day().weekday(.wide).hour()) }
    var timeText: String { text(.dateTime.hour()) }

    private func text(_ style: Date.FormatStyle) -> String {
        // 시만 적으면 숫자 하나("19")만 나오는 말(영국 영어·스페인어·태국어)에서는 "19:00"으로 적는다.
        let isBare = date.formatted(.dateTime.hour()).allSatisfy(\.isNumber)
        return date.formatted(minute == 0 && !isBare ? style : style.minute())
    }

    /// "성동구 근처에서 만나요", 뭐 할지 정해졌으면 "성동구 · 성수 카페 투어"
    var whereText: String {
        guard let activity else { return tr("\(place) 근처에서 만나요") }
        return [place, activity].filter { !$0.isEmpty }.dotted()
    }
}

extension MeetRoom {
    /// 지금 약속을 취소하면(방 나가기, 차단하기) 맡긴 1만 원이 어떻게 되는지 한 문장. 닫힌 방이거나 약속한 때가 지났으면 취소할 약속이 없어 nil이다.
    /// 노션 새 기획: 시작 6시간 전까지는 전액 돌려주고, 그 뒤에는 까닭을 보고 정한다. 정본은 서버다.
    var refundText: String? {
        let left = plan.date.timeIntervalSinceNow
        guard closed == nil, !isMeetingDone, left > 0 else { return nil }
        return left >= 6 * 3_600 ? tr("맡긴 1만 원은 전액 돌려받아요.") : tr("만날 때까지 6시간이 남지 않아서 맡긴 1만 원을 돌려받지 못할 수 있어요.")
    }
}

/// 다른 사람이 고르거나 체크인한 것을 받아 오고, 만남을 마치면 크레딧을 정리한다.
/// 방 화면에 한 번만 붙인다: 약속 시트가 닫혀 있는 동안에도 받아 와야 하고, 두 곳에 붙이면 같은 크레딧이 두 번 돌아온다.
struct RoomPlanSync: ViewModifier {
    let room: MeetRoom
    @Environment(AppStore.self) private var store

    func body(content: Content) -> some View {
        content
            .task(id: room.id) { await watch() }
            .onChange(of: room.isMeetingDone, initial: true) { _, done in if done { settle() } }
            // 마지막 사람이 골라 뭐 할지 정해진 순간. 머리줄과 대화 맨 위의 글이 함께 바뀐다.
            .onChange(of: room.plan.activity) { old, new in if old == nil, new != nil { Haptic.success() } }
    }

    private func watch() async {
        while !Task.isCancelled {
            guard let now = store.match.room, now.id == room.id, now.closed == nil, !now.isMeetingDone else { return }
            do {
                let plan = try await store.meet.nextPlanChange(room: room.id)
                guard !Task.isCancelled else { return }
                withAnimation(.rState) { store.updateRoom(room.id) { $0.plan = plan } }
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

    /// 네 명이 모두 체크인했을 때 한 번: 맡긴 크레딧을 돌려받고 참석 크레딧을 받는다. 이미 돌려받았으면 아무 일도 하지 않는다.
    private func settle() {
        guard store.match.room?.id == room.id, store.releaseCredits(of: store.activeID) else { return }
        store.addCredits(MeetPlan.reward, title: tr("만남 참석"))
        Haptic.success()
    }
}

/// 내가 고른 것. 누르는 대로 바로 보이고 서버에는 뒤에서 이어 보낸다. 방 화면이 들고 있어서, 시트를 닫아도 보내던 것은 끝까지 간다.
@MainActor
@Observable
final class ActivityChoice {
    private(set) var mine: Set<String> = []
    /// 마지막에 누른 것을 보내지 못해 되돌렸다.
    private(set) var hasFailed = false
    /// 서버가 알고 있는 내 선택
    @ObservationIgnored private var sent: Set<String> = []
    @ObservationIgnored private var isSaving = false

    /// 방의 약속에 적힌 내 선택으로 맞춘다. 보내는 중이면 방금 누른 것을 지우지 않는다.
    func sync(_ picks: Set<String>) {
        guard !isSaving else { return }
        sent = picks
        if mine != picks { mine = picks }
    }

    func toggle(_ option: String, save: @escaping (Set<String>) async throws -> Void) {
        mine.formSymmetricDifference([option])
        hasFailed = false
        guard !isSaving else { return }
        isSaving = true
        Task {
            // 보내는 사이에 더 눌렀으면 가장 나중 것을 이어 보낸다.
            while mine != sent {
                let now = mine
                do {
                    try await save(now)
                    sent = now
                } catch {
                    Haptic.warning()
                    mine = sent
                    hasFailed = true
                }
            }
            isSaving = false
        }
    }
}

// MARK: - 약속 시트

/// 약속 시트: 언제·어디서(앱이 잡아 준 것)와 "만나서 뭐 할까요?"(네 명이 고르는 것). 만나는 날에는 도착했는지 알리는 단추가 그 자리에 온다.
/// 방 머리줄의 달력 단추, 입력창의 더하기, 만나는 날의 약속 막대에서 연다.
struct RoomPlanSheet: View {
    let people: [String: RoomPerson]
    let choice: ActivityChoice
    /// 만남을 마치거나 닫힌 방을 정리할 때
    let onClosed: () -> Void
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.chatTheme) private var theme
    @Environment(\.vibe) private var vibe
    @AppStorage("reel.showDemoButtons") private var showDemoButtons = true
    @State private var typed = ""
    /// 직접 적는 것의 가장 긴 글자 수
    private static let optionLength = 20
    @State private var warning: String?
    @FocusState private var isTyping: Bool

    var body: some View {
        NavigationStack {
            Group {
                if let room = store.match.room { list(room) }
            }
            .navigationTitle(tr("약속"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { VibeBarButton(tr("완료")) { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func list(_ room: MeetRoom) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: vibe == nil ? 3 : 12) {
                    if vibe == nil {
                        Text(room.plan.whenText).font(.title2.weight(.bold))
                    } else {
                        WordBanner(word: room.plan.date.bigWhen, height: 96)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(room.plan.whenText)
                    }
                    Text(vibe == nil ? room.plan.whereText : room.plan.date.formatted(.dateTime.month().day().weekday(.wide)) + " · " + room.plan.whereText)
                        .font(.subheadline.weight(vibe == nil ? .regular : .semibold))
                        .foregroundStyle(vibe == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white))
                        .contentTransition(.opacity)
                        .padding(.leading, vibe == nil ? 0 : 8)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .listRowBackground(Color.clear)
                // 아래 묶음의 제목·그림과 같은 줄에서 시작한다.
                .listRowInsets(EdgeInsets(top: vibe == nil ? 0 : 12, leading: vibe == nil ? 16 : 6, bottom: vibe == nil ? 0 : 12, trailing: vibe == nil ? 16 : 6))
                .accessibilityElement(children: .combine)
            }
            if room.canChoose { chooser(room) }
            if room.closed != nil || ![.choosing, .chosen].contains(room.planStep) { meeting(room) }
            #if DEBUG || REEL_DEMO
            if showDemoButtons, room.closed == nil, room.planStep == .chosen {
                Button("시연: 만나는 날로 넘기기") { demoJumpToDay(room) }.font(.footnote)
            }
            #endif
        }
        .modifier(VibeList())
        .listRowSpacing(vibe == nil ? nil : VibePageMetrics.gap)
        // 제목 막대와 날짜 사이의 넓은 빈틈을 줄여, 반 높이 시트에서도 보기와 안내가 다 보이게 한다.
        .contentMargins(.top, 8, for: .scrollContent)
        .tint(vibe?.ink ?? theme.accent)
        .animation(.rState, value: room.plan)
        .animation(.rState, value: choice.mine)
        .onChange(of: room.plan.picks[MeetRoom.me], initial: true) { _, picks in choice.sync(picks ?? []) }
    }

    // MARK: 뭐 할지

    private func chooser(_ room: MeetRoom) -> some View {
        // 방금 적은 것은 서버 답이 오기 전에도 보기에 보인다.
        let options = room.plan.options + choice.mine.subtracting(room.plan.options).sorted()
        return Section {
            ForEach(options, id: \.self) { option in
                row(option, room).listRowBackground(vibe.map { choice.mine.contains(option) ? $0.ink : $0.row })
            }
            if options.count < MeetPlan.optionLimit { field(room).listRowBackground(vibe?.row) }
        } header: {
            Text(tr("만나서 뭐 할까요?"))
        } footer: {
            Text(chooserNote(room)).foregroundStyle(choice.hasFailed && vibe == nil ? ReelBrand.warning : vibe == nil ? Color.secondary : .white)
                .announcesWarning(choice.hasFailed ? chooserNote(room) : nil)
        }
    }

    private func chooserNote(_ room: MeetRoom) -> String {
        if choice.hasFailed { return tr("저장하지 못했어요. 연결을 확인하고 다시 눌러 주세요.") }
        return room.plan.activity == nil ? tr("여러 개 골라도 돼요. 가장 많이 고른 것으로 정해져요.")
            : tr("가장 많이 고른 것으로 정했어요. 전날까지 바꿀 수 있어요.")
    }

    /// 보기 하나: 왼쪽에 내가 골랐는지, 오른쪽에 고른 사람들의 얼굴. 정해진 것은 굵게 보인다.
    private func row(_ option: String, _ room: MeetRoom) -> some View {
        let isMine = choice.mine.contains(option)
        let isDecided = room.plan.activity == option
        let fans = room.everyone.filter { $0 == MeetRoom.me ? isMine : room.plan.picks[$0]?.contains(option) == true }
        return Button { pick(option, room.id) } label: {
            HStack(spacing: 12) {
                // 단추 안에서 .primary·.tertiary는 단추 색(강조색)의 옅은 정도가 된다. 글과 빈 동그라미는 색을 정해 준다.
                Image(systemName: isMine ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(vibe.map { isMine ? $0.deep : .white.opacity(0.6) } ?? (isMine ? theme.accent : Color(.tertiaryLabel)))
                Text(option)
                    .font(vibe == nil ? .body.weight(isDecided ? .bold : .regular) : .headline.weight(isDecided ? .heavy : .semibold))
                    .foregroundStyle(vibe.map { isMine ? $0.deep : .white } ?? Color.primary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    ForEach(fans, id: \.self) { TeamFace(photo: people[$0]?.photo, size: 24).transition(.opacity) }
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(option)
        .accessibilityValue(fans.compactMap { $0 == MeetRoom.me ? tr("나 (사람)") : people[$0]?.name }.joined(separator: ", "))
        .accessibilityAddTraits(isMine ? .isSelected : [])
    }

    private func field(_ room: MeetRoom) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "plus.circle")
                .font(.title3)
                .foregroundStyle(vibe == nil ? Color(.tertiaryLabel) : .white.opacity(0.6))
                .accessibilityHidden(true)
            TextField("", text: $typed, prompt: Text(tr("직접 적기")).foregroundStyle(vibe == nil ? Color(.placeholderText) : .white.opacity(0.75)))
                .accessibilityLabel(tr("직접 적기"))
                .focused($isTyping)
                .submitLabel(.done)
                .onSubmit { add(room) }
                .onChange(of: typed) { _, new in if new.count > Self.optionLength { typed = String(new.prefix(Self.optionLength)) } }
            if !typed.trimmingCharacters(in: .whitespaces).isEmpty {
                Button(tr("추가")) { add(room) }
                    .font(.subheadline.weight(.semibold))
                    .transition(.opacity)
            }
        }
    }

    private func pick(_ option: String, _ id: String) {
        Haptic.select()
        choice.toggle(option) { picks in
            let plan = try await store.meet.pickActivities(picks, room: id)
            withAnimation(.rState) { store.updateRoom(id) { $0.plan = plan } }
        }
    }

    /// 적은 것을 보기에 더하고 고른다. 이미 있는 보기를 적었으면 그것을 고른다.
    private func add(_ room: MeetRoom) {
        let new = typed.trimmingCharacters(in: .whitespaces)
        guard !new.isEmpty else { return }
        typed = ""
        let option = room.plan.options.first { $0.caseInsensitiveCompare(new) == .orderedSame } ?? new
        if !choice.mine.contains(option) { pick(option, room.id) }
    }

    // MARK: 만나는 날

    /// 서버 답을 기다리는 중. 시트를 닫았다 열어도 이어지게 앱 상태에 둔다(AppStore.busyRooms).
    private func isBusy(_ room: MeetRoom) -> Bool { store.busyRooms.contains(room.id) }

    private func meeting(_ room: MeetRoom) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                if room.planStep == .today, room.closed == nil {
                    HStack(spacing: 8) {
                        ForEach(room.everyone, id: \.self) { face($0, isHere: room.plan.checkedIn.contains($0)) }
                        Spacer()
                        Text(tr("\(room.plan.checkedIn.count)/\(room.everyone.count) 도착"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(vibe == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white))
                            .contentTransition(.numericText())
                    }
                    .accessibilityElement(children: .combine)
                }
                if let note = warning ?? meetingNote(room) {
                    Text(note)
                        .font(.subheadline)
                        .foregroundStyle(vibe != nil ? .white : warning == nil ? Color.secondary : ReelBrand.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                actions(room)
            }
            .padding(.vertical, 6)
            .announcesWarning(warning)
        }
        .listRowBackground(vibe?.row)
    }

    private func meetingNote(_ room: MeetRoom) -> String? {
        if room.closed != nil { return tr("상대 팀이 나가서 방이 닫혔어요") }
        return switch room.planStep {
        case .today: room.plan.checkedIn.contains(MeetRoom.me) ? tr("다른 사람을 기다리고 있어요.") : nil
        case .missedDay: tr("약속한 날이 지났어요")
        case .done: tr("모두 만났어요. 맡긴 1만 원은 전액 돌려받아요.")
        case .choosing, .chosen: nil
        }
    }

    /// 도착한 사람은 강조색 테두리가 켜진다.
    private func face(_ id: String, isHere: Bool) -> some View {
        TeamFace(photo: people[id]?.photo, size: 28)
            .saturation(isHere ? 1 : 0.1)
            .opacity(isHere ? 1 : 0.45)
            .padding(2.5)
            .overlay { Circle().strokeBorder(isHere ? vibe?.ink ?? theme.accent : Color.primary.opacity(0.12), lineWidth: 2) }
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func actions(_ room: MeetRoom) -> some View {
        if room.closed != nil {
            // 닫힌 방은 여기서 정리하고 다음 팀을 찾으러 간다.
            pill(tr("방 닫기"), isMain: true, room) {
                store.releaseCredits(of: store.activeID)
                onClosed()
            }
        } else {
            switch room.planStep {
            case .today:
                if !room.plan.checkedIn.contains(MeetRoom.me) { pill(tr("도착했어요"), isMain: true, room) { checkIn(room) } }
            case .done:
                HStack(spacing: 8) {
                    pill(room.wantsAgain ? tr("또 만나요 켬") : tr("또 만나요"), isMain: room.wantsAgain, room) { toggleAgain(room) }
                    pill(tr("모임 마치기"), isMain: !room.wantsAgain, room) { close(room) }
                }
            case .missedDay:
                // 넷이 다 체크인하지 않은 채 약속한 날이 지났다. 맡긴 1만 원을 어떻게 할지는 서버가 정한다.
                pill(tr("모임 마치기"), isMain: true, room) {
                    store.releaseCredits(room.plan.refund(), of: store.activeID)
                    close(room)
                }
            case .choosing, .chosen:
                EmptyView()
            }
        }
    }

    /// 유리 대신 색을 채운다: iOS 26의 반쯤 높이 시트는 그 자체가 유리라 유리 위에 유리가 된다.
    private func pill(_ title: String, isMain: Bool, _ room: MeetRoom, action: @escaping () -> Void) -> some View {
        let isBusy = isBusy(room)
        return Button(action: action) {
            ZStack {
                Text(title).lineLimit(1).minimumScaleFactor(0.8).opacity(isBusy && isMain ? 0 : 1)
                if isBusy, isMain { ProgressView().controlSize(.small).tint(vibe?.deep ?? theme.onColor) }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isMain ? AnyShapeStyle(vibe?.deep ?? theme.onColor) : AnyShapeStyle(.primary))
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(isMain ? vibe.map { AnyShapeStyle($0.ink) } ?? AnyShapeStyle(theme.tint) : AnyShapeStyle(Color.primary.opacity(vibe == nil ? 0.08 : 0.16)), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(TapStyle())
        .disabled(isBusy)
        // 기다리는 동안 다른 단추도 막혀 있음을 보인다(누름 효과가 흐리게 하지 않는다).
        .opacity(isBusy && !isMain ? 0.5 : 1)
    }

    /// 지금 위치를 얻어 체크인한다. 위치를 얻지 못해도 요청은 보내고, 통과시킬지는 서버가 정한다.
    private func checkIn(_ room: MeetRoom) {
        let id = room.id
        guard !store.busyRooms.contains(id) else { return }
        store.busyRooms.insert(id)
        warning = nil
        Task {
            do {
                let spot = try? await RegionLocator().current()
                let plan = try await store.meet.checkIn(room: id, latitude: spot?.coordinate.latitude, longitude: spot?.coordinate.longitude)
                store.busyRooms.remove(id)
                Haptic.success()
                withAnimation(.rState) { store.updateRoom(id) { $0.plan = plan } }
            } catch {
                store.busyRooms.remove(id)
                Haptic.warning()
                warning = error.meetMessage(tr("체크인하지 못했어요. 약속 장소 근처에서 다시 눌러 주세요."))
            }
        }
    }

    private func toggleAgain(_ room: MeetRoom) {
        let wants = !room.wantsAgain
        Haptic.select()
        withAnimation(.rState) { store.match.room?.wantsAgain = wants }
        Task { try? await store.meet.setWantsAgain(wants, room: room.id) }
    }

    /// 모임을 나의 모임에 남기고 방을 닫는다.
    private func close(_ room: MeetRoom) {
        // 시트가 닫히는 사이에 다시 눌러도 같은 모임을 두 번 남기지 않는다.
        if !store.archive.contains(where: { $0.id == room.id }) {
            store.archive.insert(MeetRecord(id: room.id, teamName: room.other.name, names: room.other.members.map(\.name), date: room.plan.date,
                                            place: room.plan.place, activity: room.plan.activity ?? "", wantsAgain: room.wantsAgain), at: 0)
        }
        onClosed()
    }

    #if DEBUG || REEL_DEMO
    /// 시연: 약속 날짜를 오늘로 바꿔 체크인까지 눌러 볼 수 있게 한다.
    private func demoJumpToDay(_ room: MeetRoom) {
        withAnimation(.rState) { store.match.room?.plan.day = Calendar.current.startOfDay(for: .now) }
        if let room = store.match.room { (store.meet as? DemoMeetService)?.adopt(room) }
    }
    #endif
}

// MARK: - 신고와 차단

/// 신고하는 창: 누구를, 왜. 신고해도 상대에게 알리지 않는다.
struct ReportSheet: View {
    let people: [MatchPerson]
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.vibe) private var vibe
    @State private var person: String?
    @State private var reason: ReportReason?
    @State private var detail = ""
    @State private var isBusy = false
    @State private var warning: String?
    @State private var didSend = false

    var body: some View {
        NavigationStack {
            Form {
                Group {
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
                    TextField("", text: $detail, prompt: Text(tr("자세한 내용 (선택)")).foregroundStyle(vibe == nil ? Color(.placeholderText) : .white.opacity(0.75)), axis: .vertical)
                        .accessibilityLabel(tr("자세한 내용 (선택)"))
                        .lineLimit(3...6)
                        .onChange(of: detail) { _, new in if new.count > 300 { detail = String(new.prefix(300)) } }
                } footer: {
                    Text(warning ?? tr("신고해도 상대에게 알리지 않아요. 확인한 뒤 필요한 조치를 해요."))
                        .foregroundStyle(vibe != nil ? .white : warning == nil ? Color.secondary : ReelBrand.warning)
                }
                }
                .listRowBackground(vibe?.row)
            }
            .modifier(VibeList())
            // 고른 표시와 커서만 강조색이다. 위쪽 단추는 다른 창처럼 검정으로 둔다.
            .tint(vibe?.ink ?? ReelBrand.accent)
            .navigationTitle(tr("신고하기"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { VibeBarButton(tr("취소")) { dismiss() }.disabled(isBusy) }
                ToolbarItem(placement: .confirmationAction) {
                    if isBusy { ProgressView() } else { VibeBarButton(tr("보내기"), action: send).disabled(person == nil || reason == nil) }
                }
            }
            .interactiveDismissDisabled(isBusy)
            .announcesWarning(warning)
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

/// 차단하는 창. 차단하면 서로 둘러보기에 다시 나오지 않고, 지금 방에서도 나간다.
struct BlockSheet: View {
    let people: [MatchPerson]
    /// 차단하면 약속도 취소된다. 맡긴 1만 원이 어떻게 되는지 한 문장(취소할 약속이 없으면 비어 있다).
    let refundText: String
    /// 차단한 뒤. 방에서 나가는 일을 맡는다.
    let onBlocked: () -> Void
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.vibe) private var vibe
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
                                Text(tr("차단")).fontWeight(vibe == nil ? .regular : .bold).foregroundStyle(vibe?.ink ?? .red)
                            }
                        }
                        .disabled(isBusy)
                    }
                } footer: {
                    Text(warning ?? [tr("차단하면 서로 다시 만나지 않아요. 지금 방에서도 팀원과 함께 나가요. 상대에게 알리지 않아요."), refundText]
                        .filter { !$0.isEmpty }.joined(separator: "\n"))
                        .foregroundStyle(vibe != nil ? .white : warning == nil ? Color.secondary : ReelBrand.warning)
                }
                .listRowBackground(vibe?.row)
            }
            .modifier(VibeList())
            .navigationTitle(tr("차단하기"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { VibeBarButton(tr("닫기")) { dismiss() }.disabled(isBusy) }
            }
            .interactiveDismissDisabled(isBusy)
            .announcesWarning(warning)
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
                store.block(person)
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
