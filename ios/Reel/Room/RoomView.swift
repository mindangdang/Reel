import PhotosUI
import SwiftUI

// 두 팀 네 명의 방 (2026-12-20, 민준님 명세 2.3의 5번).
//   위: 방 이름과 남은 시간, 메뉴(프로필·신고·차단·나가기)
//   그 아래: 약속 카드(제안 → 네 명 동의 → 크레딧 맡기기 → 만나는 날 체크인). RoomPlanViews.swift에 있다.
//   가운데: 대화 / 일상(하루 한 장) 전환. 대화 맨 위에는 "오늘의 질문"이 있다.
// 방의 값은 AppStore.match.room에 있고, 서버 일은 AppStore.meet(MeetService)이 맡는다.

struct RoomView: View {
    /// 만남을 마치고 방을 닫았거나 방에서 나갔을 때
    let onClosed: () -> Void
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tab = Tab.chat
    @State private var draft = ""
    @State private var warning: String?
    @State private var isSending = false
    @State private var profile: MatchPerson?
    @State private var sheet: RoomSheet?
    @State private var asksLeave = false
    @State private var isLeaving = false
    @FocusState private var isTyping: Bool

    enum Tab: String, CaseIterable { case chat, moments }

    private var room: MeetRoom? { store.match.room }

    var body: some View {
        if let room {
            VStack(spacing: 0) {
                header(room)
                // 작은 화면에서 자판이 올라오면 대화가 보일 자리가 없어서, 적는 동안에는 약속 카드를 접는다.
                RoomPlanCard(room: room, onPropose: { sheet = .plan }, onClosed: finish)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .frame(maxHeight: isTyping && isCompact ? 0 : nil, alignment: .top)
                    .clipped()
                    .opacity(isTyping && isCompact ? 0 : 1)
                    .accessibilityHidden(isTyping && isCompact)
                    .animation(.rState, value: isTyping)
                Picker(tr("보기"), selection: $tab) {
                    Text(tr("대화")).tag(Tab.chat)
                    Text(tr("일상")).tag(Tab.moments)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 4)

                ZStack {
                    switch tab {
                    case .chat: chat(room).transition(.opacity)
                    case .moments: RoomMomentsView(room: room, people: people(room)).transition(.opacity)
                    }
                }
                .animation(.rState, value: tab)
            }
            .background(ReelBrand.background.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if tab == .chat { inputBar(room) }
            }
            .task(id: room.id) { await watchMessages(room.id) }
            .task(id: room.closesAt) { await watchExpiry(room.id, at: room.closesAt) }
            .background {
                Color.clear
                    .ignoresSafeArea(.keyboard)
                    .onGeometryChange(for: Bool.self) { $0.size.height < 700 } action: { isCompact = $0 }
            }
            .sheet(item: $profile) { person in
                MyCardSheet(info: ProfileCardInfo(photo: person.photo, name: person.name, detail: tr("만 \(person.age)세") + " · " + room.other.area,
                                                  bio: person.bio, tags: person.tags, facts: []))
            }
            .sheet(item: $sheet) { which in
                switch which {
                case .plan: PlanSheet(room: room)
                case .report: ReportSheet(people: room.other.members)
                case .block: BlockSheet(people: room.other.members) { leave() }
                }
            }
            .alert(tr("방에서 나갈까요?"), isPresented: $asksLeave) {
                Button(tr("나가기"), role: .destructive) { leave() }
                Button(tr("취소"), role: .cancel) {}
            } message: {
                Text(room.plan?.deposited.contains(MeetRoom.me) == true
                     ? tr("팀원도 함께 나가고 방이 닫혀요. 맡긴 크레딧은 돌려받지 못할 수 있어요.")
                     : tr("팀원도 함께 나가고 방이 닫혀요. 되돌릴 수 없어요."))
            }
        }
    }

    // MARK: 위쪽

    private func header(_ room: MeetRoom) -> some View {
        HStack(spacing: 12) {
            // 나가는 중에 다른 팀으로 옮기면, 응답이 왔을 때 옮겨 간 팀의 진행을 지우게 된다. 그동안은 홈으로 가지 않는다.
            HomeButton(photo: store.me.photo) { if !isLeaving { store.showsHome = true } }

            VStack(spacing: 2) {
                Text(room.other.name).font(.headline).lineLimit(1)
                Text(status(room)).font(.caption.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Menu {
                Section(tr("프로필 보기")) {
                    ForEach(room.other.members) { person in
                        Button(person.name) { profile = person }
                    }
                }
                Button(tr("신고하기"), systemImage: "exclamationmark.bubble") { sheet = .report }
                Button(tr("차단하기"), systemImage: "hand.raised") { sheet = .block }
                Button(tr("방 나가기"), systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { asksLeave = true }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                    .onboardingGlass(in: Circle())
            }
            .accessibilityLabel(tr("방 메뉴"))
            .disabled(isLeaving)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    /// 방 이름 아래 한 줄: 닫혔으면 까닭, 약속이 확정됐으면 그렇다고, 아니면 약속을 정할 수 있는 남은 시간.
    private func status(_ room: MeetRoom) -> String {
        if let closed = room.closed { return closed == .expired ? tr("시간이 다 돼서 방이 닫혔어요") : tr("상대 팀이 나가서 방이 닫혔어요") }
        if let plan = room.plan, plan.deposited.count >= room.everyone.count { return tr("약속이 확정됐어요") }
        let hours = max(0, Int(room.closesAt.timeIntervalSinceNow / 3_600))
        return hours < 1 ? tr("약속을 정할 시간이 1시간도 남지 않았어요") : tr("약속을 정할 시간 \(hours)시간 남음")
    }

    /// 방의 네 사람: id → 이름과 사진
    private func people(_ room: MeetRoom) -> [String: RoomPerson] {
        var all: [String: RoomPerson] = [
            MeetRoom.me: RoomPerson(name: store.me.name, photo: store.me.photo),
            MeetRoom.mate: RoomPerson(name: store.inviter?.name ?? tr("팀원"), photo: store.inviter?.photo)
        ]
        for person in room.other.members { all[person.id] = RoomPerson(name: person.name, photo: person.photo) }
        return all
    }

    // MARK: 대화

    private func chat(_ room: MeetRoom) -> some View {
        let people = people(room)
        return ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(spacing: 10) {
                if let question = room.question, !question.text.isEmpty {
                    DailyQuestionCard(question: question, people: people, everyone: room.everyone)
                        .padding(.bottom, 6)
                }
                if room.messages.isEmpty {
                    Text(tr("먼저 인사를 건네 보세요."))
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 18)
                }
                ForEach(room.messages) { message in
                    MessageRow(message: message, person: people[message.sender], isMine: message.sender == MeetRoom.me) {
                        if let person = room.other.members.first(where: { $0.id == message.sender }) { profile = person }
                    }
                    .transition(reduceMotion ? AnyTransition.opacity : .opacity.combined(with: .offset(y: 10)))
                }
                if let warning {
                    OnboardingCaption(text: warning, isWarning: true).padding(.top, 4)
                }
                Color.clear.frame(height: 1).id(Self.chatEnd)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .modifier(ChatAnchor())
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
        // 새 말이 오거나, 위의 약속 카드 높이가 바뀌어 대화 칸이 줄어들면 맨 아래 말이 입력칸에 가려지지 않게 끝으로 내린다.
        .onChange(of: room.messages.count) {
            withAnimation(.smooth(duration: 0.3)) { proxy.scrollTo(Self.chatEnd, anchor: .bottom) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { new in
            let old = chatHeight
            chatHeight = new
            guard new < old, room.messages.count > 3 else { return }
            proxy.scrollTo(Self.chatEnd, anchor: .bottom)
        }
        }
    }

    private static let chatEnd = "chat-end"
    /// 작은 화면(아이폰 SE 등)
    @State private var isCompact = false

    /// 방이 열려 있는 시간이 끝났는데 약속이 확정되지 않았으면 닫힌 방으로 바꾼다. 서버가 붙으면 서버가 알려 주는 값이 정본이다.
    private func watchExpiry(_ id: String, at end: Date) async {
        let left = end.timeIntervalSinceNow
        if left > 0 { try? await Task.sleep(for: .seconds(left)) }
        guard !Task.isCancelled, let room = store.match.room, room.id == id, room.closed == nil else { return }
        let isConfirmed = room.plan.map { Set(room.everyone).isSubset(of: $0.deposited) } ?? false
        if !isConfirmed { withAnimation(.rState) { store.match.room?.closed = .expired } }
    }
    /// 대화 칸의 지금 높이. 줄어든 순간을 알아채려고 둔다.
    @State private var chatHeight: CGFloat = 0

    private func inputBar(_ room: MeetRoom) -> some View {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(alignment: .bottom, spacing: 8) {
            TextField(room.closed == nil ? tr("메시지") : tr("닫힌 방이에요"), text: $draft, axis: .vertical)
                .lineLimit(1...4)
                .focused($isTyping)
                .tint(ReelBrand.accent)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .frame(minHeight: 44)
                .onboardingGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .disabled(room.closed != nil)
            Button { send(text, to: room.id) } label: {
                Image(systemName: "arrow.up")
                    .font(.body.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                    .onboardingGlass(in: Circle(), selected: true, isFaded: text.isEmpty)
            }
            .buttonStyle(TapStyle())
            .disabled(text.isEmpty || isSending || room.closed != nil)
            .accessibilityLabel(tr("보내기"))
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background { EdgeFade(edge: .bottom).padding(.top, -40).ignoresSafeArea(.container, edges: .bottom) }
    }

    private func send(_ text: String, to id: String) {
        guard !text.isEmpty, !isSending else { return }
        isSending = true
        warning = nil
        draft = ""
        Task {
            do {
                let message = try await store.meet.send(text, room: id)
                isSending = false
                append(message, to: id)
            } catch {
                isSending = false
                // 보내지 못한 말은 입력칸에 되돌려 놓는다.
                if draft.isEmpty { draft = text }
                Haptic.warning()
                warning = error.meetMessage(tr("보내지 못했어요. 연결을 확인하고 다시 눌러 주세요."))
            }
        }
    }

    /// 다른 사람이 올린 말을 받아 붙인다. 연결이 끊기면 잠시 뒤 다시 묻는다.
    private func watchMessages(_ id: String) async {
        while !Task.isCancelled {
            guard let room = store.match.room, room.id == id, room.closed == nil else { return }
            do {
                let message = try await store.meet.nextMessage(room: id, known: Set(room.messages.map(\.id)))
                guard !Task.isCancelled else { return }
                UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.6)
                append(message, to: id)
            } catch {
                guard !Task.isCancelled, error.onboardingFailure != .notConnected else { return }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func append(_ message: RoomMessage, to id: String) {
        guard store.match.room?.id == id, store.match.room?.messages.contains(where: { $0.id == message.id }) == false else { return }
        withAnimation(.smooth(duration: 0.3)) { store.match.room?.messages.append(message) }
    }

    // MARK: 나가기

    private func leave() {
        guard let id = room?.id, !isLeaving else { return }
        isLeaving = true
        Task {
            do {
                try await store.meet.leaveRoom(id)
                isLeaving = false
                finish()
            } catch {
                isLeaving = false
                Haptic.warning()
                warning = error.meetMessage(tr("나가지 못했어요. 다시 눌러 주세요."))
            }
        }
    }

    private func finish() {
        isTyping = false
        onClosed()
    }
}

/// 대화 목록의 자리 잡기: 말이 적을 때는 위에서부터 채우고(오늘의 질문이 맨 위), 길어지면 새 말이 보이게 아래에 붙는다.
private struct ChatAnchor: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
                .defaultScrollAnchor(.top, for: .alignment)
        } else {
            content.defaultScrollAnchor(.bottom)
        }
    }
}

/// 방에서 여는 창
enum RoomSheet: String, Identifiable {
    case plan, report, block
    var id: String { rawValue }
}

/// 방에 있는 사람의 이름과 사진
struct RoomPerson: Equatable {
    var name: String
    var photo: UIImage?
}

// MARK: - 말 한 줄

private struct MessageRow: View {
    let message: RoomMessage
    let person: RoomPerson?
    let isMine: Bool
    let onFace: () -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if isMine { Spacer(minLength: 48) } else {
                // 얼굴은 32지만 누르는 곳은 44로 넓힌다(자리는 그대로).
                Button(action: onFace) { TeamFace(photo: person?.photo, size: 32).padding(6).contentShape(Rectangle()).padding(-6) }
                    .buttonStyle(TapStyle(hasHaptic: false))
                    .accessibilityLabel(tr("\(person?.name ?? "") 님 프로필 보기"))
            }
            VStack(alignment: isMine ? .trailing : .leading, spacing: 3) {
                if !isMine, let name = person?.name {
                    Text(name).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 4)
                }
                Text(message.text)
                    .font(.body)
                    .foregroundStyle(isMine ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(isMine ? AnyShapeStyle(ReelBrand.accent) : AnyShapeStyle(Color.primary.opacity(0.07)),
                                in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            if !isMine { Spacer(minLength: 48) }
        }
        .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isMine ? tr("나: \(message.text)") : "\(person?.name ?? ""): \(message.text)")
    }
}

// MARK: - 오늘의 질문

/// 방의 "오늘의 질문". 내가 답하기 전에는 다른 사람의 답이 가려져 있고, 네 명이 모두 답하면 서로의 답이 보인다.
/// 만나기 전에 서로를 조금 알게 해 주는 장치다 (민준님 저장소 이슈 49의 화면 시안).
private struct DailyQuestionCard: View {
    let question: DailyQuestion
    let people: [String: RoomPerson]
    let everyone: [String]
    @Environment(AppStore.self) private var store
    @State private var text = ""
    @State private var isBusy = false
    @State private var warning: String?
    @FocusState private var isFocused: Bool
    private let limit = 40

    private var mine: String? { question.answers[MeetRoom.me] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("오늘의 질문")).font(.caption.weight(.bold)).foregroundStyle(ReelBrand.accent)
            Text(question.text).font(.headline).fixedSize(horizontal: false, vertical: true)
            if mine == nil {
                HStack(spacing: 8) {
                    TextField(tr("내 답 적기"), text: $text)
                        .focused($isFocused)
                        .tint(ReelBrand.accent)
                        .submitLabel(.send)
                        .onSubmit(send)
                        .onChange(of: text) { _, new in if new.count > limit { text = String(new.prefix(limit)) } }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                    Button(action: send) {
                        ZStack {
                            Text(tr("답하기")).opacity(isBusy ? 0 : 1)
                            if isBusy { ProgressView().controlSize(.small) }
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(TapStyle())
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || isBusy)
                }
                Text(warning ?? tr("네 명이 모두 답하면 서로의 답이 보여요."))
                    .font(.caption)
                    .foregroundStyle(warning == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(ReelBrand.warning))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(everyone, id: \.self) { id in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(id == MeetRoom.me ? tr("나") : people[id]?.name ?? "")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 58, alignment: .leading)
                                .lineLimit(1)
                            Text(question.answers[id] ?? tr("아직 답하지 않았어요"))
                                .font(.subheadline)
                                .foregroundStyle(question.answers[id] == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .transition(.opacity)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func send() {
        let answer = text.trimmingCharacters(in: .whitespaces)
        guard !answer.isEmpty, !isBusy, let id = store.match.room?.id else { return }
        isBusy = true
        warning = nil
        Task {
            do {
                let updated = try await store.meet.answer(answer, room: id)
                isBusy = false
                isFocused = false
                Haptic.success()
                guard store.match.room?.id == id else { return }
                withAnimation(.rState) { store.match.room?.question = updated }
            } catch {
                isBusy = false
                Haptic.warning()
                warning = error.meetMessage(tr("보내지 못했어요. 연결을 확인하고 다시 눌러 주세요."))
            }
        }
    }
}

// MARK: - 일상

/// 하루에 한 장씩 올리는 "오늘의 일상". 내 것을 올려야 다른 사람의 오늘이 보인다.
private struct RoomMomentsView: View {
    let room: MeetRoom
    let people: [String: RoomPerson]
    @Environment(AppStore.self) private var store
    @State private var picked: PhotosPickerItem?
    @State private var isBusy = false
    @State private var warning: String?

    private var didPost: Bool { room.moments.contains { $0.person == MeetRoom.me } }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                OnboardingCaption(text: warning ?? (didPost ? tr("오늘의 일상이에요. 내일 또 올릴 수 있어요.") : tr("오늘 사진을 한 장 올리면\n다른 사람의 오늘도 볼 수 있어요.")),
                                  isWarning: warning != nil)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(room.everyone, id: \.self) { id in
                        tile(for: id)
                    }
                }
            }
            .padding(16)
        }
        .scrollIndicators(.hidden)
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task { await post(item) }
        }
    }

    @ViewBuilder
    private func tile(for id: String) -> some View {
        let moment = room.moments.first { $0.person == id }
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        let name = id == MeetRoom.me ? tr("나") : people[id]?.name ?? ""
        ZStack(alignment: .bottomLeading) {
            if let photo = moment?.photo {
                Color.clear.overlay { Image(uiImage: photo).resizable().scaledToFill() }
            } else {
                PersonPalette.color(at: abs(id.hashValue) % 8).opacity(moment == nil ? 0.1 : 0.28)
            }
            if id == MeetRoom.me, moment == nil {
                PhotosPicker(selection: $picked, matching: .images) {
                    VStack(spacing: 8) {
                        if isBusy { ProgressView() } else { Image(systemName: "plus").font(.title2.weight(.semibold)) }
                        Text(tr("오늘의 사진 올리기")).font(.footnote.weight(.semibold))
                    }
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(shape)
                }
                .disabled(isBusy)
            } else if moment == nil {
                Image(systemName: didPost ? "hourglass" : "lock.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.footnote.weight(.bold))
                if let caption = moment?.caption, !caption.isEmpty {
                    Text(caption).font(.caption).lineLimit(2)
                } else if moment == nil, id != MeetRoom.me {
                    Text(didPost ? tr("아직 올리지 않았어요") : tr("내 사진을 올리면 보여요")).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .allowsHitTesting(false)
        }
        .aspectRatio(0.82, contentMode: .fit)
        .clipShape(shape)
        .accessibilityElement(children: .combine)
    }

    private func post(_ item: PhotosPickerItem) async {
        guard !isBusy, let id = store.match.room?.id else { return }
        isBusy = true
        warning = nil
        defer { picked = nil }
        do {
            guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { throw OnboardingFailure.failed }
            let moments = try await store.meet.postMoment(image, room: id)
            isBusy = false
            Haptic.success()
            guard store.match.room?.id == id else { return }
            withAnimation(.rState) { store.match.room?.moments = moments }
        } catch {
            isBusy = false
            Haptic.warning()
            warning = error.meetMessage(tr("올리지 못했어요. 다시 골라 주세요."))
        }
    }
}
