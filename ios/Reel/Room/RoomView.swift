import AVFoundation
import PhotosUI
import SwiftUI

// 두 팀 네 명의 방 (2026-12-20, 민준님 명세 2.3의 5번).
// 2026-12-22 인스타그램 DM 형식으로 다시 짰다 (사용자: "지금 채팅방 디자인은 완전히 변경해 답답해. 인스타그램 DM형식으로", 캡처에 주석으로 짚은 곳을 반영).
//   위(떠 있는 유리): 뒤로(만나기로 한 팀 화면, MeetingView) · 가운데에 동그란 사진과 그 아래 이름 알약(누르면 방 정보: 멤버·테마·신고·차단·나가기) ·
//                    오른쪽 캡슐에 우리 용도의 단추 둘(약속, 오늘의 일상). 인스타그램의 전화·태그 자리다.
//   약속(날짜·시간·동네)은 방이 열릴 때 이미 잡혀 있고 여기서는 뭐 할지만 고른다(RoomPlanViews.swift). 만나는 날에만 머리줄 아래에 약속 막대가 나온다.
//   가운데: 대화. 맨 위에는 인스타그램 DM의 첫 화면처럼 상대 팀(사진·이름·짧은 글·단추 둘·안내 한마디)이 있고(ChatIntro.swift), 그 아래는 모두 말풍선이다.
//          보낸 말은 오른쪽 그러데이션, 받은 말은 왼쪽 회색과 얼굴. 같은 사람이 잇달아 보낸 말은 한 묶음이고, 시간이 벌어지면 가운데에 날짜·시각.
//   아래: 메시지 앱과 같은 입력창(더하기 · 글칸 · 음성, ChatComposer.swift). 닫힌 방이면 입력창 대신 "다음 팀 만나기".
//         보내는 일은 ChatOutbox.swift(방마다 하나씩 앱이 들고 있는 보내기함), 사진과 음성은 ChatMedia.swift.
//   위아래 유리(ChatGlass.swift)의 뒤는 덮지 않는다. 대화가 그 뒤로 비치며 점점 흐려진다(ChatEdge.swift).
// 테마(말풍선 색·바탕)는 ChatTheme.swift. 방의 값은 AppStore.match.room에 있고, 서버 일은 AppStore.meet(MeetService)이 맡는다.

struct RoomView: View {
    /// 뒤로 단추를 눌렀을 때
    let onBack: () -> Void
    /// 만남을 마치고 방을 닫았거나 방에서 나갔을 때
    let onClosed: () -> Void
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    /// 뭐 할지 내가 고른 것
    @State private var choice = ActivityChoice()
    @State private var warning: String?
    @State private var recorder = VoiceRecorder()
    @State private var player = VoicePlayer()
    @State private var picked: [PhotosPickerItem] = []
    @State private var showsPhotos = false
    @State private var showsCamera = false
    /// 크게 보고 있는 사진
    @State private var viewing: ViewedPhoto?
    @Namespace private var photoSpace
    /// 권한이 꺼져 있어 설정으로 안내한다. 창이 닫히는 동안 글이 비지 않게, 띄울지와 무엇인지를 따로 둔다.
    @State private var asksSettings = false
    @State private var blocked = BlockedTool.camera
    @State private var sheet: RoomSheet?
    /// 지금 떠 있는 시트가 다 닫힌 뒤에 할 일. 닫히는 중에 다음 시트를 띄우거나 화면을 바꾸면 유리가 안 그려진다(APPLE_DESIGN.md 1장).
    @State private var afterSheet: AfterSheet?
    /// 시트가 화면에 있다(닫히는 중 포함). 뜰 때 켜고 다 닫히면 끈다.
    /// 닫히는 중에 다른 시트를 띄우라고 하면 SwiftUI가 무시하고 값만 남아서, 다음 한 번의 누름이 씹혔다(2026-12-22 시뮬레이터에서 확인).
    @State private var isSheetUp = false
    @State private var isLeaving = false
    /// 방을 닫고 다음 화면으로 넘겼다. 두 곳의 "방 닫기"가 겹쳐도 한 번만 넘긴다.
    @State private var isFinished = false
    /// 이 화면에서 고른 테마. 고르기 전에는 이 방에 저장해 둔 테마를 쓴다.
    @State private var chosenTheme: ChatTheme?
    /// 방 화면의 크기(자판이 올라와도 그대로). 보낸 말풍선의 그러데이션이 이 높이에 걸친다.
    @State private var area = CGSize(width: 402, height: 874)
    /// 작은 화면(아이폰 SE 등)
    @State private var isCompact = false
    @State private var trail = ChatTrail()
    /// 아래 입력창에 적고 있는지
    @FocusState private var isTyping: Bool

    private var room: MeetRoom? { store.match.room }
    private static let chatEnd = "chat-end"

    var body: some View {
        if let room {
            let theme = theme(for: room)
            let outbox = store.outbox(for: room.id)
            chat(room, outbox: outbox, theme: theme)
                .modifier(RoomBars(color: theme.background) {
                    top(room, theme: theme)
                } bottom: { lift in
                    bottom(room, outbox: outbox, theme: theme, lift: lift)
                })
                .background(theme.background.ignoresSafeArea())
                .background {
                    // 재는 자리는 안쪽이어야 한다: `ignoresSafeArea` 바깥에서 재면 자판만큼 줄어든 크기가 나온다(2026-12-22 확인).
                    Color.clear
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                            area = size
                            isCompact = size.height < 700
                        }
                        .ignoresSafeArea(.keyboard)
                }
                .coordinateSpace(.named(ChatTheme.space))
                .modifier(EdgeBack(action: isLeaving ? nil : onBack))
                .modifier(RoomPlanSync(room: room))
                .task(id: room.id) { await watchMessages(room.id) }
                .onChange(of: room.id) {
                    chosenTheme = nil
                    choice = ActivityChoice()
                    warning = nil
                    recorder.cancel()
                    player.stop()
                }
                .onChange(of: room.closed) { _, closed in if closed != nil { recorder.cancel() } }
                .onDisappear {
                    recorder.cancel()
                    player.stop()
                }
                .sheet(item: $sheet, onDismiss: runAfterSheet) { which in
                    dressed(which, room: room).onAppear { isSheetUp = true }
                }
                .photosPicker(isPresented: $showsPhotos, selection: $picked, maxSelectionCount: 10, selectionBehavior: .ordered, matching: .images)
                .onChange(of: picked) { _, items in
                    guard !items.isEmpty else { return }
                    picked = []
                    warning = nil
                    outbox.post(items.map { .picked($0) })
                }
                .fullScreenCover(isPresented: $showsCamera) {
                    ChatCamera { image in
                        showsCamera = false
                        guard let image else { return }
                        Task { outbox.post([.attachment(.photo(await image.fittedForChat()))]) }
                    }
                    .ignoresSafeArea()
                }
                .fullScreenCover(item: $viewing) { viewed in
                    ChatPhotoViewer(photo: viewed.photo).modifier(PhotoZoomTarget(id: viewed.id, space: photoSpace))
                }
                .alert(blocked.title, isPresented: $asksSettings) {
                    Button(tr("설정 열기")) {
                        if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
                    }
                    Button(tr("취소"), role: .cancel) {}
                } message: {
                    Text(blocked.message)
                }
                // 시트보다 바깥에 둬야 시트 안(약속 시트)도 방의 테마를 받는다.
                .environment(\.chatTheme, theme)
                // 방에서 여는 창과 부품도 방의 색을 따른다.
                .environment(\.vibe, theme.tone)
        }
    }

    // MARK: 테마

    private func theme(for room: MeetRoom) -> ChatTheme { chosenTheme ?? ChatTheme.saved(for: room.id) }

    private func themeBinding(_ room: MeetRoom) -> Binding<ChatTheme> {
        Binding(get: { theme(for: room) }, set: { new in
            chosenTheme = new
            ChatTheme.save(new, for: room.id)
        })
    }

    // MARK: 위쪽

    private func top(_ room: MeetRoom, theme: ChatTheme) -> some View {
        VStack(spacing: 10) {
            header(room, theme: theme)
            // 약속 막대는 만나는 날과 그 뒤에만 둔다. 그 전의 위쪽은 인스타그램 DM과 똑같이 머리줄뿐이고, 언제 만나는지는 이름 아래 줄에 있다.
            // 작은 화면에서 자판이 올라오면 대화가 보일 자리가 없어서, 적는 동안에는 접는다.
            if hasPlanBar(room), !(isTyping && isCompact) {
                planBar(room, theme: theme)
                    .transition(.opacity)
            }
        }
        // 머리줄은 애플 기본 막대처럼 글자가 커지는 한도를 둔다: 아주 큰 글씨에서 아이콘이 캡슐 밖으로 나갔다(2026-12-22 확인).
        // 대신 단추마다 길게 누르면 크게 보여 준다(큰 글씨 미리보기). 대화와 입력칸은 끝까지 커진다.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        // 나가는 동안(서버 답을 기다리는 동안)은 머리줄을 막는다. 예전 방 화면도 메뉴 전체를 막았다.
        .disabled(isLeaving)
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .animation(.rState, value: hasPlanBar(room))
        .animation(.rState, value: isTyping && isCompact)
    }

    /// 인스타그램 DM과 같은 구성: 왼쪽에 뒤로, 가운데에 동그란 사진 한 장과 그 아래 이름 알약, 오른쪽 캡슐에 단추 둘
    /// (2026-12-22 사용자: "제발 그냥 똑같이 만들라고", 처음 보낸 화면의 이 세 곳에 동그라미를 쳤다).
    /// 자리와 크기는 그 화면을 재서 맞춘 값이다(402×874pt에서 단추 줄 66~110, 옆 여백 16, 사진 44, 알약 104~152). 눈대중으로 바꾸지 말 것.
    private func header(_ room: MeetRoom, theme: ChatTheme) -> some View {
        ZStack(alignment: .top) {
            HStack(spacing: 0) {
                backButton
                Spacer(minLength: 0)
                actions(room, theme: theme)
            }
            // 가운데는 양쪽 단추 자리(왼쪽 44, 오른쪽 88)를 비우고 화면 가운데에 맞춘다.
            teamButton(room).padding(.horizontal, 96)
        }
    }

    private var backButton: some View {
        // 나가는 중에 다른 팀으로 옮기면, 응답이 왔을 때 옮겨 간 팀의 진행을 지우게 된다. 그동안은 나가지 않는다.
        Button { if !isLeaving { onBack() } } label: {
            ChatIcon(.back)
                .foregroundStyle(Color.chatInk)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
                .modifier(ChatGlass(shape: Circle()))
        }
        .buttonStyle(TapStyle())
        .accessibilityLabel(tr("뒤로"))
        .accessibilityShowsLargeContentViewer { Label(tr("뒤로"), systemImage: "chevron.left") }
    }

    /// 가운데: 상대 팀의 동그라미와, 그 아래에 6pt 겹쳐 붙은 이름 알약. 누르면 방 정보가 열린다.
    /// 동그라미는 팀 사진이고, 없으면 두 사람의 얼굴이 인스타그램 단체방처럼 대각선으로 겹친다(2026-12-22 사용자, TeamAvatar).
    /// 두 얼굴을 옆으로 나란히 얹은 모양은 "너무 별론데", 한 줄 알약은 "저게 아니라"로 거절됐다.
    private func teamButton(_ room: MeetRoom) -> some View {
        Button { present(.info) } label: {
            VStack(spacing: -6) {
                TeamAvatar(room.other, size: 44).zIndex(1)
                VStack(spacing: 0) {
                    HStack(spacing: 7) {
                        // 가장 긴 팀 이름(12자)까지 다 보이게 글자가 살짝 줄어든다. 더 길면 끝을 줄임표로 자른다.
                        Text(room.other.name).font(.subheadline.weight(.bold)).minimumScaleFactor(0.85)
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color.chatQuiet)
                    }
                    Text(room.shortStatus).font(.caption2).foregroundStyle(Color.chatQuiet)
                }
                .lineLimit(1)
                .foregroundStyle(Color.chatInk)
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .modifier(ChatGlass(shape: RoundedRectangle(cornerRadius: 17, style: .continuous)))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(TapStyle(hasHaptic: false))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(room.other.name)
        .accessibilityValue(status(room))
        .accessibilityHint(tr("방 정보를 봐요"))
        .accessibilityAddTraits([.isHeader, .isButton])
        .accessibilityShowsLargeContentViewer { Text(room.other.name) }
    }

    /// 오른쪽 캡슐: 우리 용도의 단추 둘(인스타그램의 전화·태그 자리). 할 일이나 새 사진이 있으면 점이 켜진다.
    private func actions(_ room: MeetRoom, theme: ChatTheme) -> some View {
        let isOpen = room.closed == nil
        let didPost = room.moments.contains { $0.person == MeetRoom.me }
        let hasNewMoments = isOpen && !didPost && room.moments.contains { $0.person != MeetRoom.me }
        return HStack(spacing: 0) {
            // 상대 팀이 나간 방에는 약속도 없다.
            iconButton(.calendar, symbol: "calendar", title: tr("약속"), dot: room.awaitsMe, note: tr("할 일이 있어요"), theme: theme, isEnabled: isOpen) {
                present(.plan)
            }
            iconButton(.moments, symbol: "photo.on.rectangle.angled", title: tr("오늘의 일상"), dot: hasNewMoments, note: tr("새 사진이 있어요"), theme: theme) {
                present(.moments)
            }
        }
        .modifier(ChatGlass(shape: Capsule()))
    }

    /// symbol은 큰 글씨 미리보기(길게 누르면 크게 보이는 것)에 쓰는 애플 기본 그림이다.
    private func iconButton(_ glyph: ChatGlyph, symbol: String, title: String, dot: Bool, note: String, theme: ChatTheme, isEnabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ChatIcon(glyph)
                .foregroundStyle(Color.chatInk.opacity(isEnabled ? 1 : 0.3))
                .frame(width: 44, height: 44)
                .overlay(alignment: .topTrailing) {
                    if dot {
                        // 그림의 선에도, 캡슐의 둥근 끝에도 닿지 않는 자리다.
                        Circle().fill(theme.accent).frame(width: 7, height: 7).offset(x: -7.5, y: 6)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(TapStyle())
        .disabled(!isEnabled)
        .accessibilityLabel(title)
        .accessibilityValue(dot ? note : "")
        .accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
    }

    /// 방 상태를 다 쓴 한 줄(읽어 주기와 닫힌 방의 안내): 닫혔으면 까닭, 아니면 언제 어디서 만나는지.
    private func status(_ room: MeetRoom) -> String {
        room.closed != nil ? tr("상대 팀이 나가서 방이 닫혔어요") : room.plan.whenText + ", " + room.plan.whereText
    }

    /// 머리줄 아래의 약속 막대를 둘지: 도착했는지 알리거나 모임을 마칠 일이 남은 때(만나는 날과 그 뒤)만.
    private func hasPlanBar(_ room: MeetRoom) -> Bool {
        room.closed == nil && [.today, .missedDay, .done].contains(room.planStep)
    }

    /// 만나는 날의 얇은 약속 막대(인스타그램의 고정 메시지 자리). 지금 할 일 한 가지만 적는다: 언제 만나는지는 바로 위 이름 아래에, 어디서 뭐 하는지는
    /// 약속 시트에 있어서, 여기에도 적으면 같은 말이 되풀이된다. 누르면 약속 시트가 열린다.
    private func planBar(_ room: MeetRoom, theme: ChatTheme) -> some View {
        let isToday = room.planStep == .today
        let here = room.plan.checkedIn.count
        let count = tr("\(here)/\(room.everyone.count) 도착")
        return Button { present(.plan) } label: {
            HStack(spacing: 10) {
                Image(systemName: isToday ? "mappin.and.ellipse" : "checkmark.circle.fill")
                    .foregroundStyle(theme.accent)
                    .accessibilityHidden(true)
                Text(room.awaitsMe ? tr("도착하면 알려 주세요") : isToday ? count : tr("모임 마치기"))
                    .foregroundStyle(Color.chatInk)
                    .contentTransition(.numericText())
                Spacer(minLength: 0)
                if room.awaitsMe, here > 0 {
                    Text(count).fontWeight(.regular).foregroundStyle(Color.chatQuiet).contentTransition(.numericText())
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.chatQuiet)
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .padding(.leading, 16)
            .padding(.trailing, 14)
            .frame(minHeight: 44)
            .contentShape(Capsule())
            .modifier(ChatGlass(shape: Capsule(), endLine: 0.09))
        }
        .buttonStyle(TapStyle(hasHaptic: false))
        .accessibilityElement(children: .combine)
        .accessibilityHint(tr("약속을 자세히 봐요"))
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

    private func chat(_ room: MeetRoom, outbox: ChatOutbox, theme: ChatTheme) -> some View {
        let people = people(room)
        let lines = ChatLine.make(room.messages, outbox: outbox)
        let failures = outbox.items.filter(\.hasFailed).count
        // 최근 말(많아도 79개)은 높이를 정확히 재는 묶음에, 그 전의 말은 보일 때만 그리는 묶음에 둔다. 모두 보일 때만 그리면 안 보이는 줄의 높이를
        // 어림잡느라 대화의 길이가 흔들려서, 자판이 올라오는 사이에 새 말이 오면 마지막 말이 가려졌다(2026-12-22 시뮬레이터에서 재서 확인).
        let older = lines.prefix(trail.older(of: lines.count))
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ChatIntro(room: room, theme: theme) { present($0) }
                    if !older.isEmpty {
                        LazyVStack(spacing: 0) {
                            ForEach(older) { row($0, room: room, people: people, theme: theme) }
                        }
                    }
                    ForEach(lines.dropFirst(older.count)) { line in
                        row(line, room: room, people: people, theme: theme)
                            .transition(reduceMotion ? AnyTransition.opacity : .opacity.combined(with: .offset(y: 10)))
                    }
                    if let warning {
                        OnboardingCaption(text: warning, isWarning: true).padding(.horizontal, 16).padding(.top, 10)
                    }
                    // 마지막 말과 입력창 사이의 틈까지 끝에 넣는다. 밖에 두면 여기로 내렸을 때 그만큼 덜 내려간다.
                    Color.clear.frame(height: 9).id(Self.chatEnd)
                }
            }
            .modifier(ChatAnchor(proxy: proxy, end: Self.chatEnd, trail: trail, isTyping: isTyping))
            .scrollDismissesKeyboard(.interactively)
            // 새 말은 이미 끝 근처를 보고 있을 때만 따라 내려간다: 위쪽을 읽는 중에 끌어내리면 읽던 자리를 잃고,
            // 누르려던 손가락이 다른 것을 누른다(2026-12-22 시뮬레이터에서 확인). 내가 보낼 때는 늘 내려간다.
            .onChange(of: room.messages.count) { if trail.isNearEnd { goToEnd(proxy) } }
            .onChange(of: outbox.posts) { goToEnd(proxy) }
            .onChange(of: failures) { old, new in
                // 나가느라 스스로 멈춘 것은 실패로 알리지 않는다.
                guard new > old, !isLeaving else { return }
                Haptic.warning()
                AccessibilityNotification.Announcement(tr("보내지 못했어요")).post()
            }
            // 마지막 말 바로 위쯤을 보다가 적기 시작하면, 올라온 자판이 마지막 말들을 가린다. 끝 근처였으면 끝까지 내린다.
            .onChange(of: isTyping) { _, typing in if typing, trail.isNearEnd { goToEnd(proxy) } }
            .onChange(of: warning) { _, new in if new != nil { goToEnd(proxy) } }
            .announcesWarning(warning)
            .modifier(StillAtFirst())
        }
    }

    private func row(_ line: ChatLine, room: MeetRoom, people: [String: RoomPerson], theme: ChatTheme) -> some View {
        // 프로필 카드는 상대 팀 사람만 연다. 내 팀원의 얼굴은 단추가 아니다(눌러도 아무 일이 없었다).
        let member = room.other.members.first { $0.id == line.message.sender }
        return ChatRow(line: line, person: people[line.message.sender], isMine: line.message.sender == MeetRoom.me, theme: theme, area: area,
                       player: player, photoSpace: photoSpace, onFace: member.map { person in { present(.profile(person)) } }) { action in
            act(action, on: line, in: room)
        }
    }

    /// 대화의 끝으로 내린다. 이미 끝을 보고 있으면 시스템이 스스로 끝을 붙잡고 따라가므로(`ChatAnchor`) 그대로 둔다: 겹치면 화면이 튄다.
    /// 시스템이 드물게 놓칠 때가 있어서(새 말이 입력창 뒤에 남음, 2026-12-22 시뮬레이터에서 한 번 봄) 움직임이 끝난 뒤 한 번 더 보고, 끝이 아니면 그때 내린다.
    private func goToEnd(_ proxy: ScrollViewProxy) {
        if !trail.isAtEnd { scrollToEnd(proxy) }
        let start = Date.now
        trail.recheck?.cancel()
        trail.recheck = Task {
            try? await Task.sleep(for: .milliseconds(600))
            // 그사이 손가락으로 위를 읽기 시작했으면 끌어내리지 않는다.
            guard !Task.isCancelled, trail.gap != nil, !trail.isAtEnd, !trail.isHeld, trail.touched < start else { return }
            scrollToEnd(proxy)
        }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        withAnimation(.smooth(duration: 0.3)) { proxy.scrollTo(Self.chatEnd, anchor: .bottom) }
    }

    // MARK: 아래쪽

    /// lift는 입력창이 자판 위로 올라간 정도다(0: 자판 없음, 1: 자판 위. RoomBars가 건넨다).
    private func bottom(_ room: MeetRoom, outbox: ChatOutbox, theme: ChatTheme, lift: CGFloat) -> some View {
        Group {
            if room.closed != nil {
                closedBar(room).padding(.horizontal, 16).padding(.bottom, 8)
            } else {
                // 메시지 앱의 입력창 자리다: 자판 위에서는 옆과 아래가 16, 자판이 없으면 둥근 화면 모서리에 맞춰 옆과 화면 끝까지가 28(시뮬레이터에서 잰 값).
                // 홈 막대 자리가 34라서, 자판이 없을 때는 안전 영역보다 6 내려간다.
                inputBar(outbox, theme: theme).padding(.horizontal, 28 - 12 * lift).padding(.bottom, 22 * lift - 6)
            }
        }
        .padding(.top, 8)
        .disabled(isLeaving)
    }

    private func inputBar(_ outbox: ChatOutbox, theme: ChatTheme) -> some View {
        ChatComposer(draft: outbox.draft, isTyping: $isTyping, theme: theme, recorder: recorder) { action in
            switch action {
            case .send(let text):
                warning = nil
                outbox.draft.text = ""
                outbox.post([.text(text)])
            case .camera: openCamera()
            case .photos: open { show($showsPhotos) }
            case .record: Task { await record() }
            case .sendVoice: if let voice = recorder.take() { outbox.post([.attachment(.voice(voice))]) }
            case .dropVoice: recorder.cancel()
            case .plan: present(.plan)
            case .moments: present(.moments)
            case .theme: present(.theme)
            }
        }
    }

    /// 닫힌 방: 입력칸 대신 닫힌 까닭(과 맡긴 1만 원을 돌려받는다는 말)과 방을 정리하고 다음으로 가는 단추. 팀도 이미 끝났으면 다음 팀을 만날 수 없으니 "방 닫기"라고 한다.
    private func closedBar(_ room: MeetRoom) -> some View {
        VStack(spacing: 10) {
            // 글만 띄우면 뒤로 지나가는 대화와 겹쳐 읽히지 않아서(독립 리뷰, 2026-12-22) 머리줄과 같은 유리에 담는다.
            Text([status(room), room.isMeetingDone ? "" : tr("맡긴 1만 원은 전액 돌려받아요.")].filter { !$0.isEmpty }.joined(separator: "\n"))
                .font(.footnote.weight(.medium))
                .foregroundStyle(Color.chatInk)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .modifier(ChatGlass(shape: RoundedRectangle(cornerRadius: 18, style: .continuous), isInteractive: false, endLine: 0.09))
            OnboardingPrimaryButton(title: store.ending == nil ? tr("다음 팀 만나기") : tr("방 닫기"), isWide: true) {
                store.releaseCredits(of: store.activeID)
                finish()
            }
        }
    }

    // MARK: 말과 입력창에서 누른 것

    /// 말 한 줄에서 누른 것
    private func act(_ action: ChatRow.Action, on line: ChatLine, in room: MeetRoom) {
        switch action {
        case .photo(let photo): open { viewing = ViewedPhoto(id: line.id, photo: photo) }
        case .voice(let voice):
            // 녹음하는 동안 틀면 녹음이 끊긴다.
            guard recorder.phase != .recording else { return }
            Task {
                if await !player.toggle(voice, id: line.id) {
                    Haptic.warning()
                    warning = tr("음성을 재생하지 못했어요. 다시 눌러 주세요.")
                }
            }
        case .retry: if !isLeaving { store.outbox(for: room.id).retry(line.id) }
        case .delete: store.outbox(for: room.id).remove(line.id)
        }
    }

    private func openCamera() {
        // 카메라가 없는 기기(시뮬레이터)에서는 앨범에서 고르게 한다.
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { return open { show($showsPhotos) } }
        guard ![.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .video)) else {
            blocked = .camera
            asksSettings = true
            return
        }
        open { show($showsCamera) }
    }

    private func record() async {
        warning = nil
        player.stop()
        switch await recorder.start() {
        case .started: isTyping = false
        case .denied:
            blocked = .microphone
            asksSettings = true
        case .failed:
            Haptic.warning()
            warning = tr("녹음하지 못했어요. 다시 눌러 주세요.")
        case .cancelled: break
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
                withAnimation(.smooth(duration: 0.3)) {
                    store.updateRoom(id) { room in
                        if !room.messages.contains(where: { $0.id == message.id }) { room.messages.append(message) }
                    }
                }
            } catch {
                guard !Task.isCancelled, error.onboardingFailure != .notConnected else { return }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    // MARK: 시트

    /// 시트가 다 닫히면 방에서 나가거나 방을 닫기로 했다.
    private var isEnding: Bool {
        switch afterSheet {
        case .leave?, .close?: true
        default: false
        }
    }

    /// 시트를 띄운다. 다른 시트가 떠 있거나 닫히는 중이면 그것이 다 닫힌 뒤에 띄운다.
    private func present(_ next: RoomSheet) {
        // 나가는 중이거나 나가기·방 닫기를 기다리는 중이면 띄우지 않는다. 덮어쓰면 나가기가 사라지고, 떠나는 방에 요청이 간다(독립 리뷰).
        guard !isLeaving, !isEnding, !isFinished else { return }
        if isSheetUp {
            afterSheet = .open(next)
            if sheet != nil { sheet = nil }
        } else if sheet != nil {
            // 띄우라고 했는데 아직 뜨지 않았다. 같은 시트를 다시 넣으면 바뀐 것이 없어 그대로 멈추므로, 한 번 비우고 다시 넣는다.
            sheet = nil
            Task { @MainActor in sheet = next }
        } else {
            sheet = next
        }
    }

    /// 시트가 아닌 창(카메라, 사진 고르기, 사진 크게 보기)을 띄운다. 시트가 떠 있거나 닫히는 중이면 다 닫힌 뒤에 띄운다.
    private func open(_ window: @escaping () -> Void) {
        guard !isLeaving, !isEnding, !isFinished else { return }
        guard isSheetUp else { return window() }
        afterSheet = .run(window)
        if sheet != nil { sheet = nil }
    }

    /// 창을 켠다. 앞의 창이 닫히는 사이에 켜서 뜨지 못하고 값만 남았으면, 한 번 껐다가 다시 켠다.
    private func show(_ isShown: Binding<Bool>) {
        guard isShown.wrappedValue else { return isShown.wrappedValue = true }
        isShown.wrappedValue = false
        Task { @MainActor in isShown.wrappedValue = true }
    }

    private func runAfterSheet() {
        isSheetUp = false
        guard let next = afterSheet else { return }
        afterSheet = nil
        switch next {
        case .open(let which): sheet = which
        case .run(let window): window()
        case .leave:
            // 이미 닫힌 방(상대 팀이 나감)은 나가기 요청 대신 "방 닫기"와 같게 정리한다: 맡긴 크레딧을 돌려받는다.
            if let room, room.closed != nil {
                store.releaseCredits(of: store.activeID)
                finish()
            } else {
                leave()
            }
        case .close: finish()
        }
    }

    @ViewBuilder
    private func dressed(_ which: RoomSheet, room: MeetRoom) -> some View {
        switch which {
        // 스스로 색을 입히는 창들이다. 두 번 입히면 색이 또 돌아간다.
        case .team, .profile, .guidelines: sheetContent(which, room: room)
        default: sheetContent(which, room: room).modifier(VibeSheet())
        }
    }

    @ViewBuilder
    private func sheetContent(_ which: RoomSheet, room: MeetRoom) -> some View {
        switch which {
        case .info:
            RoomInfoSheet(room: room, mine: store.activeSlot, me: store.me.photo, theme: themeBinding(room),
                          onProfile: { present(.profile($0)) },
                          onTeam: { present(.team) },
                          onReport: { present(.report) },
                          onBlock: { present(.block) },
                          onLeave: {
                              afterSheet = .leave
                              sheet = nil
                          })
        case .plan:
            RoomPlanSheet(people: people(room), choice: choice, onClosed: {
                afterSheet = .close
                sheet = nil
            })
        case .moments:
            RoomMomentsSheet(people: people(room))
        case .theme:
            RoomThemeSheet(theme: themeBinding(room))
        case .guidelines:
            LegalSheet(document: .guidelines)
        case .report:
            ReportSheet(people: room.other.members)
        case .block:
            // 차단하면 시트가 스스로 닫힌다. 다 닫힌 뒤에 방에서 나간다.
            BlockSheet(people: room.other.members, refundText: room.refundText ?? "") {
                afterSheet = .leave
            }
        case .team:
            TeamEditSheet(slot: store.activeSlot)
        case .profile(let person):
            MemberCardsSheet(team: room.other, first: person.id)
        }
    }

    // MARK: 나가기

    private func leave() {
        guard let room, !isLeaving else { return }
        isLeaving = true
        // 나가기나 차단을 누른 뒤에는 아무것도 더 가지 않는다.
        store.outbox(for: room.id).stop()
        // 나가기를 누른 때에 남은 시간으로 셈한다. 기다리는 사이 다른 팀을 열 수 있으니 자리도 지금 적어 둔다.
        let refund = room.plan.refund()
        let slot = store.activeID
        Task {
            do {
                try await store.meet.leaveRoom(room.id)
                isLeaving = false
                store.releaseCredits(refund, of: slot)
                finish()
            } catch {
                isLeaving = false
                Haptic.warning()
                warning = error.meetMessage(tr("나가지 못했어요. 다시 눌러 주세요."))
            }
        }
    }

    private func finish() {
        guard !isFinished else { return }
        isFinished = true
        isTyping = false
        onClosed()
    }
}

/// 방에서 여는 창
enum RoomSheet: Identifiable {
    case info, plan, moments, theme, guidelines, report, block
    /// 우리 팀의 사진과 이름 고치기
    case team
    case profile(MatchPerson)

    var id: String {
        switch self {
        case .info: "info"
        case .plan: "plan"
        case .moments: "moments"
        case .theme: "theme"
        case .guidelines: "guidelines"
        case .report: "report"
        case .block: "block"
        case .team: "team"
        case .profile(let person): "profile-" + person.id
        }
    }
}

/// 시트가 다 닫힌 뒤에 할 일
private enum AfterSheet {
    case open(RoomSheet)
    case run(() -> Void)
    case leave
    case close
}

/// 크게 보고 있는 사진. id는 대화의 그 줄이다(그 자리에서 커지며 열린다).
private struct ViewedPhoto: Identifiable {
    let id: String
    let photo: UIImage
}

/// 설정에서 꺼져 있어 쓸 수 없는 것
private enum BlockedTool {
    case camera, microphone

    var title: String {
        switch self {
        case .camera: tr("카메라를 쓸 수 없어요")
        case .microphone: tr("마이크를 쓸 수 없어요")
        }
    }

    var message: String {
        switch self {
        case .camera: tr("설정에서 카메라를 켜면 사진을 찍어 보낼 수 있어요.")
        case .microphone: tr("설정에서 마이크를 켜면 음성 메시지를 보낼 수 있어요.")
        }
    }
}

/// 방에 있는 사람의 이름과 사진
struct RoomPerson: Equatable {
    var name: String
    var photo: UIImage?
}

/// 대화에서 지금 보고 있는 자리. 화면을 다시 그리지 않도록 값만 적어 둔다.
@MainActor
private final class ChatTrail {
    /// 대화의 끝까지 남은 거리. iOS 17은 스크롤 위치를 받을 수 없어 nil이다(늘 끝 근처로 보고 새 말마다 내려간다).
    var gap: CGFloat?
    var isNearEnd: Bool { gap.map { $0 < 160 } ?? true }
    var isAtEnd: Bool { gap.map { $0 < 2 } ?? false }
    /// 손가락으로 대화를 움직이고 있는지(떼고 나서 저절로 미끄러지는 동안도)와, 마지막으로 움직인 때
    var isHeld = false { didSet { touched = .now } }
    private(set) var touched = Date.distantPast
    /// 끝까지 내려갔는지 잠시 뒤 다시 보는 일
    var recheck: Task<Void, Never>?

    /// 보일 때만 그리는 옛 말의 수(40개씩). 끝 근처를 보고 있을 때만 늘린다: 위를 읽는 중에 늘리면 그 40줄을 새로 그려서 읽던 자리가 튄다.
    func older(of count: Int) -> Int {
        let new = max(count / 40 - 1, 0) * 40
        if isNearEnd || new < split { split = new }
        return split
    }
    private var split = 0
}

/// 대화 목록의 자리 잡기: 말이 적을 때는 위에서부터 채우고, 길어지면 끝에서 시작한다.
/// 끝을 보고 있는 동안에는 새 말이 오거나 자판·약속 막대로 대화 칸이 줄어도 끝을 붙잡고 있는다.
private struct ChatAnchor: ViewModifier {
    let proxy: ScrollViewProxy
    let end: String
    let trail: ChatTrail
    /// 아래 입력창에 적고 있는지
    let isTyping: Bool
    @State private var height: CGFloat = 0

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
                .defaultScrollAnchor(.top, for: .alignment)
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height + $0.contentInsets.bottom - $0.visibleRect.maxY } action: { _, gap in
                    trail.gap = gap
                }
                .onScrollPhaseChange { _, phase in
                    let isHeld = [.tracking, .interacting, .decelerating].contains(phase)
                    if isHeld != trail.isHeld { trail.isHeld = isHeld }
                }
        } else {
            // iOS 17은 기준을 하나만 줄 수 있어서, 아래로 주면 말이 적을 때 맨 위의 안내가 입력창 쪽에 붙는다(독립 리뷰). 기준은 두지 않고(위에서부터 채움)
            // 처음 열 때와, 입력창에 적느라 대화 칸이 줄 때 끝으로 내린다.
            content
                .task { proxy.scrollTo(end, anchor: .bottom) }
                .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { new in
                    let old = height
                    height = new
                    if new < old, isTyping { proxy.scrollTo(end, anchor: .bottom) }
                }
        }
    }
}

/// 방에 들어오는 순간에는 대화가 움직이지 않고 바로 제자리에 선다. 화면이 바뀌는 애니메이션에 목록의 첫 자리 잡기가 함께 휩쓸려,
/// 말들이 위쪽에 떠 있다가 아래로 미끄러졌다(2026-12-22 녹화로 확인).
private struct StillAtFirst: ViewModifier {
    @State private var hasSettled = false

    func body(content: Content) -> some View {
        content
            .transaction { if !hasSettled { $0.animation = nil } }
            .task {
                try? await Task.sleep(for: .milliseconds(500))
                hasSettled = true
            }
    }
}

/// 대화 위아래에 떠 있는 유리 막대를 붙인다. 막대 뒤는 덮지 않는다: 대화가 유리 뒤로 그대로 지나가고, 화면 끝으로 갈수록 점점 흐려진다(`ChatEdge`).
/// 아래 막대에는 자판 위로 올라간 정도(0: 자판 없음, 1: 자판 위이거나 홈 막대가 없는 기기)를 건넨다. 자리를 잡는 그 순간에 계산해야 한다:
/// 재서 상태에 담아 두면 한 박자 늦게 바뀌어, 자판이 올라올 때 마지막 말이 그만큼(22pt) 입력창에 가려졌다(2026-12-22 시뮬레이터에서 재서 확인).
private struct RoomBars<Top: View, Bottom: View>: ViewModifier {
    let color: Color
    @ViewBuilder let top: Top
    @ViewBuilder let bottom: (_ lift: CGFloat) -> Bottom

    /// 화면 아래에 홈 막대가 없는 기기(아이폰 SE)는 늘 자판 위와 같은 여백을 쓴다. 자판이 없을 때만 그렇게 보면, 자판을 손가락으로 끌어내리는 끝에
    /// 여백이 28로 벌어졌다가 16으로 되돌아온다.
    private var hasHomeBar: Bool {
        (UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets.bottom ?? 34) > 0
    }

    func body(content: Content) -> some View {
        GeometryReader { screen in
            let floor = screen.safeAreaInsets.bottom
            content
                .safeAreaInset(edge: .top, spacing: 0) {
                    top.background {
                        GeometryReader { proxy in
                            // 막대보다 조금 더 내려와서, 유리 단추 바로 아래에서부터 흐려지기 시작한다.
                            ChatEdge(edge: .top, color: color, bar: proxy.size.height)
                                .padding(.bottom, -ChatEdge.topOverhang)
                                .ignoresSafeArea(.container, edges: .top)
                        }
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    // 홈 막대 자리(34)에서 22를 더 올라가는 동안 고르게 옮겨 간다. 손가락으로 자판을 끌어내릴 때도 튀지 않는다.
                    bottom(hasHomeBar ? min(max((floor - 34) / 22, 0), 1) : 1).background {
                        GeometryReader { proxy in
                            ChatEdge(edge: .bottom, color: color, bar: proxy.size.height)
                                .ignoresSafeArea(.container, edges: .bottom)
                        }
                    }
                }
                .modifier(HidesSystemEdgeEffect())
        }
    }
}

/// iOS 26이 막대 뒤에 스스로 까는 효과를 끈다. 우리 흐림(`ChatEdge`)과 겹치면 두 번 흐려진다.
private struct HidesSystemEdgeEffect: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .all)
        } else {
            content
        }
    }
}

// MARK: - 말 한 줄

/// 말 한 줄과 그 줄의 자리: 위에 날짜·시각 줄을 둘지, 위·아래 말과 한 묶음인지.
private struct ChatLine: Identifiable {
    /// 줄의 id. 보낸 사진·음성은 보내는 동안 쓰던 id를 이어 쓴다.
    let id: String
    let message: RoomMessage
    let delivery: Delivery
    /// 아직 가지 않은 말은 흐리게 보인다. 글은 대개 금방 가니까, 깜박이지 않게 오래 걸릴 때만 흐려진다.
    let isFaint: Bool
    let showsTime: Bool
    let joinsAbove: Bool
    let joinsBelow: Bool

    enum Delivery { case sent, sending, failed }

    /// 말 사이가 이만큼 벌어지면 가운데에 날짜·시각 줄을 넣는다(첫 말 위에도 넣는다).
    private static let timeGap: TimeInterval = 30 * 60
    /// 같은 사람이 이 안에 잇달아 보낸 말은 한 묶음이다.
    private static let joinGap: TimeInterval = 5 * 60

    @MainActor
    static func make(_ sent: [RoomMessage], outbox: ChatOutbox) -> [ChatLine] {
        // 아직 가지 않은 말은 보내기를 누른 자리에 그대로 선다: 그 뒤에 온 말이 앞지르지 않고, 다 보냈을 때도 자리가 바뀌지 않는다.
        var waiting = Dictionary(grouping: outbox.items, by: \.after)
        var all: [(message: RoomMessage, item: OutgoingMessage?)] = (waiting.removeValue(forKey: nil) ?? []).map { ($0.message, $0) }
        for message in sent {
            all.append((message, nil))
            all += (waiting.removeValue(forKey: message.id) ?? []).map { ($0.message, $0) }
        }
        // 바로 위에 있던 말을 못 찾은 것(서버가 최근 말만 다시 준 때)은 끝에 둔다. 빠뜨리면 보내지 못한 말이 보이지 않는다.
        all += outbox.items.filter { waiting[$0.after] != nil }.map { ($0.message, $0) }
        return all.indices.map { index in
            let (message, item) = all[index]
            let previous = index > 0 ? all[index - 1].message : nil
            let next = index + 1 < all.count ? all[index + 1].message : nil
            let showsTime = previous.map { message.date.timeIntervalSince($0.date) >= timeGap } ?? true
            let joinsAbove = !showsTime && previous.map { $0.sender == message.sender && message.date.timeIntervalSince($0.date) < joinGap } == true
            let joinsBelow = next.map { $0.sender == message.sender && $0.date.timeIntervalSince(message.date) < joinGap } == true
            return ChatLine(id: outbox.rowIDs[message.id] ?? message.id, message: message, delivery: item.map { $0.hasFailed ? .failed : .sending } ?? .sent,
                            isFaint: item.map { $0.hasFailed || $0.isSlow || !$0.isText } ?? false,
                            showsTime: showsTime, joinsAbove: joinsAbove, joinsBelow: joinsBelow)
        }
    }

    /// 읽어 주기에서 이 줄을 부르는 말
    var spoken: String {
        let text = switch message.attachment {
        case .voice(let voice)?: tr("음성 메시지") + ", " + ChatVoice.time(voice.seconds)
        case .photo?: tr("사진")
        case nil: message.text.isEmpty ? tr("사진") : message.text
        }
        switch delivery {
        case .sent: return text
        case .sending: return text + ", " + tr("보내는 중")
        case .failed: return text + ", " + tr("보내지 못했어요")
        }
    }
}

private struct ChatRow: View {
    enum Action { case photo(UIImage), voice(RoomVoice), retry, delete }

    let line: ChatLine
    let person: RoomPerson?
    let isMine: Bool
    let theme: ChatTheme
    let area: CGSize
    let player: VoicePlayer
    let photoSpace: Namespace.ID
    /// 얼굴을 누르면 프로필 카드를 연다. 없으면(내 말·내 팀원의 말) 얼굴은 단추가 아니다.
    let onFace: (() -> Void)?
    let act: (Action) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if line.showsTime { ChatTime(date: line.message.date) }
            HStack(alignment: .bottom, spacing: 12) {
                if isMine { Spacer(minLength: 56) } else { face }
                VStack(alignment: isMine ? .trailing : .leading, spacing: 3) {
                    // 받은 말은 묶음 맨 위에 보낸 사람의 이름을 단다(방에 세 사람이 말한다).
                    if !isMine, !line.joinsAbove, let name = person?.name, !name.isEmpty {
                        Text(name).font(.caption).foregroundStyle(Color.chatQuiet).padding(.leading, 12)
                    }
                    content.opacity(line.isFaint ? 0.6 : 1)
                    if line.delivery == .failed { failure }
                }
                if !isMine { Spacer(minLength: 56) }
            }
            // 받은 말은 얼굴이 왼쪽 끝에서 16, 보낸 말은 말풍선이 오른쪽 끝에서 8pt다(인스타그램 DM의 자리).
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .padding(.top, line.showsTime ? 0 : line.joinsAbove ? 2 : 12)
            // 읽어 주기에서는 말 한 줄을 글로 읽고, 프로필 보기·복사는 동작 목록에서 고른다(얼굴 단추가 줄 전체를 단추로 만들지 않게).
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isMine ? tr("나: \(line.spoken)") : "\(person?.name ?? ""): \(line.spoken)")
            .modifier(MainAction(action: mainAction))
            .modifier(NamedAction(name: tr("복사"), action: copy))
            .modifier(NamedAction(name: tr("프로필 보기"), action: isMine ? nil : onFace))
            .modifier(NamedAction(name: tr("다시 보내기"), action: line.delivery == .failed ? { act(.retry) } : nil))
            .modifier(NamedAction(name: tr("지우기"), action: delete))
        }
    }

    /// 말의 내용: 글, 사진, 음성
    @ViewBuilder
    private var content: some View {
        let shape = chatBubbleShape(isMine: isMine, joinsAbove: line.joinsAbove, joinsBelow: line.joinsBelow)
        switch line.message.attachment {
        case .photo(let photo)?:
            Button { act(.photo(photo)) } label: {
                ChatPhoto(photo: photo, areaWidth: area.width)
                    .overlay { if line.delivery == .sending { ProgressView().tint(.white) } }
                    .modifier(PhotoZoomSource(id: line.id, space: photoSpace))
            }
            .buttonStyle(TapStyle(scale: 0.98, hasHaptic: false))
            .modifier(RowMenu(copy: copy, delete: delete))
        case .voice(let voice)?:
            Button { act(.voice(voice)) } label: {
                ChatVoice(id: line.id, voice: voice, player: player)
                    .modifier(BubbleSkin(isMine: isMine, shape: shape, theme: theme, area: area))
            }
            .buttonStyle(TapStyle(scale: 0.98))
            .modifier(RowMenu(copy: nil, delete: delete))
        case nil:
            if line.message.text.isEmpty {
                // 고른 사진을 아직 불러오는 중이거나, 불러오지 못했다.
                ChatPhoto(photo: nil, areaWidth: area.width)
                    .overlay {
                        if line.delivery == .sending { ProgressView() } else { Image(systemName: "photo").font(.title2).foregroundStyle(Color.chatQuiet) }
                    }
                    .modifier(RowMenu(copy: nil, delete: delete))
            } else {
                ChatBubble(text: line.message.text, isMine: isMine, joinsAbove: line.joinsAbove, joinsBelow: line.joinsBelow, theme: theme, area: area)
                    .modifier(RowMenu(copy: copy, delete: delete))
            }
        }
    }

    /// 보내지 못한 사진·음성 아래의 한 줄. 누르면 다시 보내거나 지운다.
    private var failure: some View {
        Menu {
            Button(tr("다시 보내기"), systemImage: "arrow.clockwise") { act(.retry) }
            Button(tr("지우기"), systemImage: "trash", role: .destructive) { act(.delete) }
        } label: {
            Label(tr("보내지 못했어요"), systemImage: "exclamationmark.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(ReelBrand.warning)
                .padding(.horizontal, 6)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        // 글 위아래 빈 곳도 눌리게 44로 넓히고, 자리는 글 높이만큼만 차지한다.
        .padding(.vertical, -12)
    }

    /// 복사할 것이 있으면 그 일: 글이나 사진
    private var copy: (() -> Void)? {
        switch line.message.attachment {
        case .photo(let photo)?: { UIPasteboard.general.image = photo }
        case .voice?: nil
        case nil: line.message.text.isEmpty ? nil : { UIPasteboard.general.string = line.message.text }
        }
    }

    /// 아직 가지 않은 말은 지울 수 있다(보내는 중이면 보내기를 멈춘다).
    private var delete: (() -> Void)? { line.delivery == .sent ? nil : { act(.delete) } }

    private var mainAction: (() -> Void)? {
        switch line.message.attachment {
        case .photo(let photo)?: { act(.photo(photo)) }
        case .voice(let voice)?: { act(.voice(voice)) }
        case nil: nil
        }
    }

    /// 받은 말의 얼굴. 한 사람의 말 묶음 맨 아래에만 두고, 위의 줄은 자리만 비운다.
    @ViewBuilder
    private var face: some View {
        if line.joinsBelow {
            Color.clear.frame(width: 28, height: 28)
        } else if let onFace {
            // 얼굴은 28이지만 누르는 곳은 44로 넓힌다(자리는 그대로).
            Button(action: onFace) { TeamFace(photo: person?.photo, size: 28).padding(8).contentShape(Rectangle()).padding(-8) }
                .buttonStyle(TapStyle(hasHaptic: false))
        } else {
            TeamFace(photo: person?.photo, size: 28)
        }
    }
}

/// 길게 누르면 나오는 것: 복사, 아직 가지 않은 말이면 지우기
private struct RowMenu: ViewModifier {
    let copy: (() -> Void)?
    let delete: (() -> Void)?

    func body(content: Content) -> some View {
        content.contextMenu {
            if let copy { Button(tr("복사"), systemImage: "doc.on.doc", action: copy) }
            if let delete { Button(tr("지우기"), systemImage: "trash", role: .destructive, action: delete) }
        }
    }
}

/// 할 일이 있을 때만 읽어 주기의 동작 목록에 이름 붙은 동작을 단다.
private struct NamedAction: ViewModifier {
    let name: String
    let action: (() -> Void)?

    func body(content: Content) -> some View {
        if let action { content.accessibilityAction(named: name, action) } else { content }
    }
}

/// 할 일이 있을 때만(사진 크게 보기, 음성 듣기) 읽어 주기에서 단추로 만든다.
private struct MainAction: ViewModifier {
    let action: (() -> Void)?

    func body(content: Content) -> some View {
        if let action { content.accessibilityAddTraits(.isButton).accessibilityAction(.default, action) } else { content }
    }
}

/// 대화 가운데의 날짜·시각 줄. 오늘이면 시각만, 어제면 "어제", 그 전이면 날짜를 붙인다.
private struct ChatTime: View {
    let date: Date

    var body: some View {
        Text(Self.text(date))
            .font(.caption2)
            .foregroundStyle(Color.chatQuiet)
            .frame(maxWidth: .infinity)
            .padding(.top, 18)
            .padding(.bottom, 8)
    }

    static func text(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return time }
        if calendar.isDateInYesterday(date) { return tr("어제 \(time)") }
        let day = calendar.isDate(date, equalTo: .now, toGranularity: .year)
            ? date.formatted(.dateTime.month().day())
            : date.formatted(.dateTime.year().month().day())
        return day + " " + time
    }
}

// MARK: - 시트

/// 테마 시트. 입력창의 더하기에서 연다. 시트 뒤로 보이는 방의 색이 함께 바뀐다.
private struct RoomThemeSheet: View {
    @Binding var theme: ChatTheme
    /// 여섯 테마와 안내 글이 다 보이는 높이. 반 높이(.medium)에서는 둘째 줄 이름이 잘렸다(2026-12-22 확인). 처음 값은 보통 글자 크기에서 잰 높이다.
    @State private var height: CGFloat = 550
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ChatThemePicker(theme: $theme) { height = max($0.rounded(.up), 300) }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { VibeBarButton(tr("완료")) { dismiss() } }
                }
        }
        .presentationDetents([.height(height)])
    }
}

/// 오늘의 일상 시트. 머리줄 오른쪽의 일상 단추로 연다(예전에는 대화/일상 전환 칸).
private struct RoomMomentsSheet: View {
    let people: [String: RoomPerson]
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let room = store.match.room { RoomMomentsView(room: room, people: people) }
            }
            .navigationTitle(tr("오늘의 일상"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { VibeBarButton(tr("완료")) { dismiss() } }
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
    @Environment(\.vibe) private var vibe
    @State private var picked: PhotosPickerItem?
    @State private var warning: String?

    private var isBusy: Bool { store.postingRooms.contains(room.id) }
    private var didPost: Bool { room.moments.contains { $0.person == MeetRoom.me } }

    var body: some View {
        // 네 칸이 창을 꽉 채운다. 글자를 아주 크게 키운 사람에게만 아래로 넘어간다.
        GeometryReader { proxy in scroll(proxy.size.height) }
    }

    private func scroll(_ height: CGFloat) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                OnboardingCaption(text: warning ?? (didPost ? tr("오늘의 일상이에요. 내일 또 올릴 수 있어요.") : tr("오늘 사진을 한 장 올리면\n다른 사람의 오늘도 볼 수 있어요.")),
                                  isWarning: warning != nil)
                if vibe == nil {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(room.everyone, id: \.self) { tile(for: $0).aspectRatio(0.82, contentMode: .fit) }
                    }
                } else {
                    let rows = stride(from: 0, to: room.everyone.count, by: 2).map { Array(room.everyone[$0..<min($0 + 2, room.everyone.count)]) }
                    VStack(spacing: VibePageMetrics.gap) {
                        ForEach(rows, id: \.self) { row in
                            HStack(spacing: VibePageMetrics.gap) { ForEach(row, id: \.self) { tile(for: $0).frame(minHeight: 180, maxHeight: .infinity) } }
                        }
                    }
                }
            }
            .padding(16)
            .frame(minHeight: height)
        }
        .scrollIndicators(.hidden)
        .announcesWarning(warning)
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task { await post(item) }
        }
    }

    @ViewBuilder
    private func tile(for id: String) -> some View {
        let moment = room.moments.first { $0.person == id }
        let shape = RoundedRectangle(cornerRadius: vibe == nil ? 24 : VibePageMetrics.corner, style: .continuous)
        let name = id == MeetRoom.me ? tr("나 (사람)") : people[id]?.name ?? ""
        ZStack(alignment: .bottomLeading) {
            if let photo = moment?.photo {
                // 사진 위의 이름은 흰 글씨라서, 밝은 사진에서도 읽히게 아래쪽만 어둡게 한다(검은 글씨는 어두운 사진에서 보이지 않았다).
                Color.clear.overlay { Image(uiImage: photo).resizable().scaledToFill() }
                    .overlay { LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: UnitPoint(x: 0.5, y: 0.6), endPoint: .bottom) }
            } else {
                // 방 안의 차례로 색을 정한다(두 칸씩 건너 네 색이 뚜렷이 다르게). hashValue는 앱을 켤 때마다 달라져서 같은 사람의 색이 매번 바뀌었다.
                if let vibe { id == MeetRoom.me ? vibe.ink : vibe.well } else { PersonPalette.color(at: (room.everyone.firstIndex(of: id) ?? 0) * 2).opacity(moment == nil ? 0.1 : 0.28) }
            }
            if id == MeetRoom.me, moment == nil {
                PhotosPicker(selection: $picked, matching: .images) {
                    VStack(spacing: 8) {
                        if isBusy { ProgressView().tint(vibe?.deep) } else { Image(systemName: "plus").font(vibe == nil ? .title2.weight(.semibold) : .system(size: 42, weight: .bold)) }
                        Text(tr("오늘의 사진 올리기")).font(vibe == nil ? .footnote.weight(.semibold) : .subheadline.weight(.bold))
                    }
                    .foregroundStyle(vibe.map { AnyShapeStyle($0.deep) } ?? AnyShapeStyle(.primary))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(shape)
                }
                .disabled(isBusy)
            } else if moment == nil, vibe != nil {
                // 아직 사진이 없는 사람은 이름이 칸을 채운다. 잠겨 있는 동안은 옅다.
                PersonTile(name: name, photo: nil, isTall: true).opacity(didPost ? 1 : 0.5).accessibilityHidden(true)
            } else if moment == nil {
                Image(systemName: didPost ? "hourglass" : "lock.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                if vibe == nil || moment != nil { Text(name).font(.footnote.weight(.bold)) }
                if let caption = moment?.caption, !caption.isEmpty {
                    Text(caption).font(.caption).lineLimit(2)
                } else if moment == nil, id != MeetRoom.me, didPost {
                    Text(tr("아직 올리지 않았어요")).font(.caption).opacity(0.85)
                }
            }
            .foregroundStyle(moment?.photo == nil ? Color.primary : Color.white)
            .padding(12)
            .allowsHitTesting(false)
        }
        .clipShape(shape)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label(for: id, name: name, moment: moment))
    }

    /// 읽어 주기로 들을 말. 눈으로 볼 때는 자물쇠와 맨 위 한 줄로 충분해서, "내 사진을 올리면 보여요"를 카드마다 적지 않는다(정보를 덜어 내기, 2026-12-22).
    private func label(for id: String, name: String, moment: RoomMoment?) -> String {
        guard moment == nil else { return [name, moment?.caption ?? ""].filter { !$0.isEmpty }.joined(separator: ", ") }
        if id == MeetRoom.me { return tr("오늘의 사진 올리기") }
        return name + ", " + (didPost ? tr("아직 올리지 않았어요") : tr("내 사진을 올리면 보여요"))
    }

    private func post(_ item: PhotosPickerItem) async {
        guard store.postingRooms.insert(room.id).inserted else { return }
        warning = nil
        defer {
            picked = nil
            store.postingRooms.remove(room.id)
        }
        do {
            guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { throw OnboardingFailure.failed }
            // 채팅 사진과 같이 줄여서 다시 그린 것을 올린다: 원본의 위치 정보가 따라가지 않는다.
            let moments = try await store.meet.postMoment(await image.fittedForChat(), room: room.id)
            Haptic.success()
            withAnimation(.rState) { store.updateRoom(room.id) { $0.moments = moments } }
        } catch {
            Haptic.warning()
            warning = error.meetMessage(tr("올리지 못했어요. 다시 골라 주세요."))
        }
    }
}
