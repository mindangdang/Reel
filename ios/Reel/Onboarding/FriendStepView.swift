import Contacts
import ContactsUI
import SwiftUI
import UserNotifications

// 친구 연결. 시스템 주소록 창을 그대로 쓴다: 권한을 묻지 않고, 고른 사람의 정보만 앱에 온다.
// 한 번에 다섯 명까지 고른다. 친구들은 내 사진 둘레에 각자의 물방울로 붙고, 보내면 종이비행기가 친구마다 날아간다 (2026-12-18 사용자 결정).
// 초대 보내기와 회원 조회는 model.service가 맡는다. 서버가 생기면 거기서 초대 링크를 만든다.

struct OnboardingFriend: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var phone: String
    /// 주소록에 적힌 번호 전부. 여러 개면 화면에서 바꿀 수 있다.
    var phones: [String]
    var photo: UIImage?
    /// 이미 Reel에 가입한 친구면 그 친구의 Reel 프로필
    var member: ReelMember?
    /// 화면에 보이는 이름. 가입한 친구는 Reel 닉네임으로 보인다.
    var shownName: String { member?.nickname ?? name }
}

/// 이미 가입한 친구의 Reel 프로필 (2026-12-18 사용자 요청). 상대 팀에게 보이는 것과 같은 내용만 담는다.
struct ReelMember: Equatable {
    var nickname: String
    var age: Int
    var region: String
    var bio: String
    var interests: [String]
    var colorIndex: Int
    var photo: UIImage?
}

struct FriendStepView: View {
    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var picker = ContactPicker()
    @State private var isSending = false
    @State private var warning: String?
    /// 종이비행기가 날아가는 중인 친구와, 이미 받은 친구
    @State private var flying: [UUID] = []
    @State private var landed: Set<UUID> = []
    /// 친구들이 돌기 시작한 때
    @State private var orbitStart = Date()
    /// 가입한 친구가 있다는 안내, 그리고 열어 본 프로필
    @State private var notice: String?
    @State private var profile: OnboardingFriend?
    /// 누른 친구의 선택지(프로필 보기, 번호 바꾸기, 빼기)
    @State private var options: OnboardingFriend?
    /// 초대를 보낸 직후에 알림을 받을지 묻는다. 권한은 필요한 순간에 묻는다 (2026-12-18 사용자 요청).
    @State private var asksNotification = false

    private var limit: Int { OnboardingModel.inviteLimit }
    /// 지금 보이는 친구들. 더 초대해서 다섯 명이 넘으면 마지막에 보낸 친구들이 보인다.
    private var faces: [OnboardingFriend] { model.friends.isEmpty ? Array(model.invited.suffix(limit)) : model.friends }

    var body: some View {
        OnboardingPage(title: title, subtitle: warning ?? notice ?? subtitle, isWarning: warning != nil, progress: OnboardingStep.friend.progress) {
            let spots = Self.spots(for: faces.count)
            // 유리끼리 가까우면 물방울처럼 이어진다.
            GlassGroup(spacing: 26) {
                ZStack {
                    OnboardingPhoto(size: 116).padding(8).onboardingGlass(in: Circle())
                        .scaleEffect(flying.isEmpty ? 1 : 0.94)
                        .anchorPreference(key: SeatKey.self, value: .center) { [SeatKey.me: $0] }
                        .offset(spots.me)
                    if faces.isEmpty {
                        Button { choose() } label: {
                            Image(systemName: "plus").font(.largeTitle.weight(.medium)).foregroundStyle(.primary)
                                .frame(width: 132, height: 132)
                                .contentShape(Circle())
                                .onboardingGlass(in: Circle())
                        }
                        .buttonStyle(TapStyle())
                        .accessibilityLabel(tr("주소록 열기"))
                        .offset(x: -spots.me.width)
                        .transition(.scale.combined(with: .opacity))
                    }
                    ForEach(Array(zip(faces, spots.friends).enumerated()), id: \.element.0.id) { index, pair in
                        bubble(pair.0, size: pair.1.size)
                            .modifier(Orbit(index: index, home: pair.1.offset, center: spots.me, turns: faces.count > 1, isOn: !reduceMotion, since: orbitStart))
                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: spots.height)
            }
            .overlay {
                // 유리 묶음은 안에 든 것보다 위에 그려진다. 이름과 표시는 묶음 밖에서 같은 자리에 얹는다.
                ZStack {
                    ForEach(Array(zip(faces, spots.friends).enumerated()), id: \.element.0.id) { index, pair in
                        marks(pair.0, size: pair.1.size)
                            .modifier(Orbit(index: index, home: pair.1.offset, center: spots.me, turns: faces.count > 1, isOn: !reduceMotion, since: orbitStart))
                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .padding(.vertical, 8)
            .overlayPreferenceValue(SeatKey.self) { seats in
                GeometryReader { proxy in
                    ForEach(flying, id: \.self) { id in
                        if let start = seats[SeatKey.me], let end = seats[id] {
                            PaperPlane(start: proxy[start], end: proxy[end])
                        }
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        } footer: {
            OnboardingButtonPair {
                Button(action: secondaryAction) { OnboardingSecondaryLabel(title: secondaryTitle) }
                    .onboardingSecondaryButton()
                    .disabled(isSending)
                OnboardingPrimaryButton(
                    title: model.hasInvited ? tr("시작하기") : model.friends.isEmpty ? tr("주소록 열기") : tr("초대 보내기"),
                    showsArrow: model.hasInvited,
                    isBusy: isSending,
                    demo: model.hasInvited ? model.demoChoices([("저장 실패", .failed)]) { complete() }
                        : model.friends.isEmpty ? [] : model.demoChoices([("초대 실패", .failed)]) { send() }
                ) {
                    if model.hasInvited { complete() } else if model.friends.isEmpty { choose() } else { send() }
                }
            }
        }
        .onboardingBackHidden(isSending)
        .sheet(item: $profile) { MemberProfileSheet(friend: $0) }
        .sheet(isPresented: $asksNotification) { NotificationAskSheet() }
        .confirmationDialog(
            options.map { $0.member == nil ? $0.name : "\($0.shownName) (\($0.name))" } ?? "",
            isPresented: Binding { options != nil } set: { if !$0 { options = nil } },
            titleVisibility: .visible,
            presenting: options
        ) { friend in
            if friend.member != nil { Button(tr("프로필 보기")) { open(friend) } }
            if friend.phones.count > 1 {
                ForEach(friend.phones, id: \.self) { phone in
                    Button(phone == friend.phone ? "✓ " + phone : phone) { change(friend, to: phone) }
                }
            }
            Button(tr("빼기"), role: .destructive) { remove(friend) }
        }
    }

    // MARK: 글

    private var title: String {
        if model.hasInvited {
            return model.invited.count > 1 ? tr("누가 제일 먼저 올까요?") : tr("\(model.invited[0].name) 님 답장을 기다려요!")
        }
        guard let first = model.friends.first else { return tr("같이 나갈 친구를 골라요") }
        // 이미 보낸 친구가 있으면 "더" 보내는 것임을 알린다.
        if !model.invited.isEmpty {
            return model.friends.count > 1 ? tr("친구 \(model.friends.count)명에게 더 보낼까요?") : tr("\(first.name) 님도 초대할까요?")
        }
        return model.friends.count > 1 ? tr("친구 \(model.friends.count)명에게 보낼까요?") : tr("\(first.name) 님이랑 한 팀 할까요?")
    }

    private var subtitle: String {
        if model.hasInvited {
            guard model.invited.count > 1 else { return tr("친구가 수락하면 바로 한 팀이에요!") }
            return tr("\(model.invited.count)명에게 초대장을 보냈어요.") + "\n" + tr("제일 먼저 수락한 친구랑 한 팀이에요!")
        }
        guard let first = model.friends.first else { return tr("Reel은 친구와 둘이 한 팀이에요.\n주소록에서 5명까지 고를 수 있어요.") }
        return model.friends.count > 1 ? tr("제일 먼저 수락한 친구랑 한 팀이에요!") + "\n" + tr("번호는 초대를 보낼 때만 써요.") : tr("\(shown(first.phone))\n번호는 초대를 보낼 때만 써요.")
    }

    /// 주소록에 적힌 모양이 제각각이라, 이 나라 번호면 같은 모양으로 맞춘다.
    private func shown(_ phone: String) -> String {
        let digits = model.country.digits(from: phone)
        return model.country.isValid(digits) ? model.country.format(digits) : phone
    }

    private var secondaryTitle: String {
        if model.hasInvited { return tr("더 초대하기") }
        if model.friends.isEmpty { return tr("나중에") }
        return model.friends.count < limit ? tr("더 고르기") : tr("다시 고르기")
    }

    private func secondaryAction() {
        if model.friends.isEmpty, !model.hasInvited { complete(); return }
        choose(replacing: model.friends.count == limit)
    }

    private var move: Animation? { reduceMotion ? nil : .spring(duration: 0.6, bounce: 0.22) }

    // MARK: 어우러지는 자리

    private struct Spots {
        var me: CGSize
        var friends: [(offset: CGSize, size: CGFloat)]
        var height: CGFloat
    }

    /// 한 명이면 나란히, 여러 명이면 내 사진을 고르게 둘러싼다. 크기를 조금씩 다르게 해서 줄 맞춘 느낌을 피한다.
    /// 둘러싼 친구들은 빙빙 돌기 때문에 어느 쪽으로 돌아도 들어가는 높이를 잡는다.
    private static func spots(for count: Int) -> Spots {
        guard count > 1 else {
            let gap: CGFloat = count == 0 ? 77 : 59
            return Spots(me: CGSize(width: -gap, height: 0), friends: [(CGSize(width: gap, height: 0), 116)], height: 132)
        }
        let sizes: [CGFloat] = [84, 76, 82, 74, 80]
        let friends = (0..<min(count, sizes.count)).map { index in
            let size = sizes[index], radius = 66 + (size + 12) / 2 - 4
            let angle = (-90 + 360 / CGFloat(count) * CGFloat(index)) * .pi / 180
            return (offset: CGSize(width: cos(angle) * radius, height: sin(angle) * radius), size: size)
        }
        let reach = friends.map { hypot($0.offset.width, $0.offset.height) + $0.size / 2 + 6 + Orbit.breath }.max() ?? 0
        return Spots(me: .zero, friends: friends, height: reach * 2 + 20)
    }

    private func isSent(_ friend: OnboardingFriend) -> Bool { landed.contains(friend.id) || model.invited.contains { $0.id == friend.id } }

    @ViewBuilder
    private func bubble(_ friend: OnboardingFriend, size: CGFloat) -> some View {
        if isSending {
            face(friend, size: size)
        } else if isSent(friend) {
            if friend.member != nil {
                Button { open(friend) } label: { face(friend, size: size) }
                    .buttonStyle(TapStyle())
                    .accessibilityHint(tr("프로필 보기"))
            } else {
                face(friend, size: size)
            }
        } else if friend.phones.count > 1 || friend.member != nil {
            // 돌고 있는 얼굴에서는 메뉴가 열리지 않는다. 누르면 아래에서 선택지가 올라온다.
            Button { Haptic.light(); options = friend } label: { face(friend, size: size) }
                .buttonStyle(TapStyle())
                .accessibilityLabel(friend.shownName + ", " + friend.phone)
                .accessibilityHint(friend.member != nil ? tr("프로필 보기") : tr("번호를 바꾸거나 뺄 수 있어요"))
        } else {
            Button { remove(friend) } label: { face(friend, size: size) }
                .buttonStyle(TapStyle())
                .accessibilityLabel(tr("\(friend.name) 빼기"))
        }
    }

    private func open(_ friend: OnboardingFriend) {
        Haptic.light()
        profile = friend
    }

    private func face(_ friend: OnboardingFriend, size: CGFloat) -> some View {
        FriendFace(friend: friend, size: size)
            // 초대장이 닿기 전에는 흐리고, 닿으면 또렷해진다.
            .opacity(isSending && !isSent(friend) ? 0.45 : 1)
            .padding(size > 100 ? 8 : 6)
            .contentShape(Circle())
            .onboardingGlass(in: Circle())
            .anchorPreference(key: SeatKey.self, value: .center) { [friend.id: $0] }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isSent(friend) ? friend.shownName + ", " + tr("초대 보냄") : friend.shownName)
    }

    /// 물방울 위에 얹는 것: 오른쪽 위 표시(빼기, 번호 고르기, 보냄)와 아래 이름
    private func marks(_ friend: OnboardingFriend, size: CGFloat) -> some View {
        let isSent = isSent(friend), isLarge = size > 100, mark: CGFloat = isLarge ? 34 : 24
        return Color.clear
            .frame(width: size + (isLarge ? 16 : 12), height: size + (isLarge ? 16 : 12))
            .overlay(alignment: .topTrailing) {
                if isSent || !isSending {
                    Image(systemName: isSent ? "checkmark" : friend.phones.count > 1 || friend.member != nil ? "chevron.down" : "xmark")
                        .font(.system(size: mark * 0.46, weight: .heavy))
                        .foregroundStyle(isSent ? AnyShapeStyle(.white) : AnyShapeStyle(ReelBrand.background))
                        .frame(width: mark, height: mark)
                        .background(isSent ? AnyShapeStyle(ReelBrand.accent) : AnyShapeStyle(.primary), in: Circle())
                        .background { Circle().fill(ReelBrand.background).padding(-2) }
                        .offset(x: isLarge ? -6 : 0, y: isLarge ? 6 : 0)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .overlay(alignment: .bottom) {
                // 한 명일 때는 제목에 이름이 있다.
                if !isLarge || friend.member != nil {
                    // 가입한 친구는 Reel 닉네임 앞에 로고가 붙는다.
                    HStack(spacing: 4) {
                        if friend.member != nil { Image("ReelLogo").resizable().scaledToFit().frame(height: 9) }
                        Text(friend.shownName).lineLimit(1)
                    }
                        .font(.caption.weight(.semibold))
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.regularMaterial, in: Capsule())
                        .frame(maxWidth: size + 12)
                        .offset(y: 8)
                }
            }
    }

    // MARK: 동작

    private func remove(_ friend: OnboardingFriend) {
        Haptic.select()
        warning = nil
        notice = nil
        withAnimation(move) { model.friends.removeAll { $0.id == friend.id } }
    }

    private func change(_ friend: OnboardingFriend, to phone: String) {
        guard let index = model.friends.firstIndex(where: { $0.id == friend.id }) else { return }
        Haptic.select()
        model.friends[index].phone = phone
        model.friends[index].member = model.service.member(forPhoneKey: model.country.key(phone))
    }

    private func choose(replacing: Bool = false) {
        guard !isSending else { return }
        guard replacing || model.friends.count < limit else {
            Haptic.warning()
            warning = tr("한 번에 5명까지 초대할 수 있어요!")
            return
        }
        picker.present { add($0, replacing: replacing) }
    }

    private func add(_ picked: [OnboardingFriend], replacing: Bool) {
        var friends = replacing ? [] : model.friends
        // 안내가 여러 개면 두 줄까지 함께 보여 준다. 자리가 없어 빠진 친구는 이름을 알려 준다.
        var notes: [String] = []
        var left: [String] = []
        func note(_ text: String) { if !notes.contains(text) { notes.append(text) } }
        for var friend in picked {
            friend.phones = friend.phones.reduce(into: []) { kept, phone in
                if !model.isSame(phone, model.phone), !kept.contains(where: { model.isSame($0, phone) }) { kept.append(phone) }
            }
            // 번호가 여러 개면 문자를 받을 수 있는 휴대전화 번호를 먼저 고른다.
            guard let phone = friend.phones.first(where: { model.country.isValid(model.country.digits(from: $0)) }) ?? friend.phones.first else {
                note(picked.count > 1 ? tr("내 번호는 빼고 담았어요!") : tr("그건 내 번호예요! 친구를 골라 주세요."))
                continue
            }
            friend.phone = phone
            friend.member = model.service.member(forPhoneKey: model.country.key(phone))
            func isIn(_ list: [OnboardingFriend]) -> Bool { list.contains { old in friend.phones.contains { model.isSame(old.phone, $0) } } }
            if isIn(model.invited) { note(tr("\(friend.name) 님은 벌써 초대했어요!")); continue }
            if isIn(friends) { note(tr("같은 번호는 한 번만 담았어요!")); continue }
            guard friends.count < limit else { left.append(friend.name); continue }
            friends.append(friend)
        }
        if !left.isEmpty {
            let names = left.prefix(2).joined(separator: ", ") + (left.count > 2 ? " …" : "")
            notes = [tr("한 번에 5명까지 초대할 수 있어요!"), tr("\(names) 님은 다음에 초대해요!")]
        }
        if notes.isEmpty { Haptic.medium() } else { Haptic.warning() }
        warning = notes.isEmpty ? nil : notes.prefix(2).joined(separator: "\n")
        let members = friends.filter { $0.member != nil }
        notice = members.isEmpty ? nil : (members.count > 1 ? tr("이미 Reel에 있는 친구가 \(members.count)명 있어요!") : tr("\(members[0].name) 님은 이미 Reel에 있어요!")) + "\n" + tr("얼굴을 누르면 프로필이 보여요.")
        guard !friends.isEmpty else { return }
        withAnimation(move) { model.friends = friends }
    }

    /// 친구 초대가 가입의 마지막 단계라, 여기서 가입을 저장하고 앱으로 들어간다.
    private func complete() {
        guard !isSending else { return }
        Task {
            isSending = true
            warning = nil
            do {
                try await model.complete(into: store)
                isSending = false
                Haptic.success()
            } catch {
                isSending = false
                Haptic.warning()
                let failure = error.onboardingFailure
                warning = failure == .notConnected ? failure.message : tr("저장하지 못했어요. 연결을 확인하고 다시 눌러 주세요.")
            }
        }
    }

    private func send() {
        guard !isSending, !model.friends.isEmpty else { return }
        let friends = model.friends
        Task {
            isSending = true
            warning = nil
            notice = nil
            do {
                try await model.service.sendInvites(to: friends.map { model.country.format(model.country.digits(from: $0.phone)) })
            } catch {
                isSending = false
                Haptic.warning()
                let failure = error.onboardingFailure
                warning = failure == .notConnected ? failure.message : tr("초대를 보내지 못했어요. 다시 눌러 주세요.")
                return
            }
            if !reduceMotion { await fly(to: friends) }
            Haptic.success()
            withAnimation(move) {
                model.invited += friends
                model.friends = []
                landed = []
                flying = []
            }
            isSending = false
            await askNotification()
        }
    }

    /// 아직 정하지 않은 사람에게만, 가입하는 동안 한 번만 묻는다.
    private func askNotification() async {
        guard !model.didAskNotification else { return }
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        guard status == .notDetermined else { return }
        model.didAskNotification = true
        try? await Task.sleep(for: .seconds(0.9))
        asksNotification = true
    }

    /// 내 사진에서 친구마다 종이비행기를 하나씩 날린다. 닿으면 그 친구에게 확인 표시가 붙는다.
    private func fly(to friends: [OnboardingFriend]) async {
        for friend in friends {
            Haptic.light()
            withAnimation(.spring(duration: 0.3, bounce: 0.4)) { flying.append(friend.id) }
            Task {
                try? await Task.sleep(for: .seconds(PaperPlane.duration * 0.92))
                Haptic.select()
                withAnimation(.spring(duration: 0.35, bounce: 0.35)) { _ = landed.insert(friend.id) }
            }
            try? await Task.sleep(for: .milliseconds(170))
        }
        try? await Task.sleep(for: .seconds(PaperPlane.duration + 0.15))
    }
}

/// 화면 위 자리(내 사진, 친구 얼굴)의 가운데 점
private struct SeatKey: PreferenceKey {
    static let me = UUID()
    static let defaultValue: [UUID: Anchor<CGPoint>] = [:]
    static func reduce(value: inout [UUID: Anchor<CGPoint>], nextValue: () -> [UUID: Anchor<CGPoint>]) { value.merge(nextValue()) { $1 } }
}

/// 친구들이 내 사진 둘레를 천천히 빙빙 돈다 (2026-12-18 사용자 요청). 돌면서 가까워졌다 멀어져서 유리가 물방울처럼 붙고 늘어난다.
/// 물방울과 그 위의 이름은 서로 다른 층이라, 같은 시각으로 계산해서 함께 움직이게 한다. 이름은 돌지 않고 바로 서 있다.
private struct Orbit: ViewModifier {
    /// 한 바퀴 도는 데 걸리는 시간, 안팎으로 숨 쉬는 폭
    static let period = 32.0
    static let breath: CGFloat = 5

    let index: Int
    let home: CGSize
    let center: CGSize
    /// 둘 이상이면 돌고, 한 명이면 제자리에서 살랑인다.
    let turns: Bool
    let isOn: Bool
    let since: Date

    func body(content: Content) -> some View {
        TimelineView(.animation(paused: !isOn)) { context in
            content.offset(isOn ? offset(at: max(0, context.date.timeIntervalSince(since))) : home)
        }
    }

    private func offset(at time: Double) -> CGSize {
        let x = home.width - center.width, y = home.height - center.height, length = max(hypot(x, y), 1)
        let own = Double(index)
        let outward = Self.breath * sin(time * (0.95 + own * 0.12) + own * 1.9)
        guard turns else {
            let around = 4 * sin(time * 0.7)
            let dx: CGFloat = (x * outward * 0.6 - y * around) / length
            let dy: CGFloat = (y * outward * 0.6 + x * around) / length
            return CGSize(width: home.width + dx, height: home.height + dy)
        }
        // 일정하게 돌되, 빠르기가 살짝 출렁여서 기계처럼 보이지 않게 한다.
        let angle: Double = time * 2 * Double.pi / Self.period + 0.12 * sin(time * 0.5)
        let scale: CGFloat = (length + outward) / length
        let cosine = CGFloat(cos(angle))
        let sine = CGFloat(sin(angle))
        let turnedX: CGFloat = (x * cosine - y * sine) * scale
        let turnedY: CGFloat = (x * sine + y * cosine) * scale
        return CGSize(width: center.width + turnedX, height: center.height + turnedY)
    }
}

/// 둥글게 휘어 날아가 친구에게 내려앉는 종이비행기
private struct PaperPlane: View {
    static let duration = 1.0
    let start: CGPoint
    let end: CGPoint
    @State private var progress: CGFloat = 0

    var body: some View {
        Flight(start: start, end: end, progress: progress)
            .onAppear { withAnimation(.timingCurve(0.4, 0, 0.4, 1, duration: Self.duration)) { progress = 1 } }
    }

    private struct Flight: View, Animatable {
        let start: CGPoint
        let end: CGPoint
        var progress: CGFloat
        var animatableData: CGFloat {
            get { progress }
            set { progress = newValue }
        }

        /// 친구가 있는 쪽으로 크게 휘어 나간다. 모두 같은 방향으로 돌아서 바람개비처럼 퍼진다.
        private var control: CGPoint {
            let (x, y) = (end.x - start.x, end.y - start.y)
            return CGPoint(x: start.x + x * 0.75 + y * 1.25, y: start.y + y * 0.75 - x * 1.25)
        }

        private var path: Path {
            Path { path in
                path.move(to: start)
                path.addQuadCurve(to: end, control: control)
            }
        }

        private var point: CGPoint {
            let (t, u) = (progress, 1 - progress)
            return CGPoint(x: u * u * start.x + 2 * u * t * control.x + t * t * end.x, y: u * u * start.y + 2 * u * t * control.y + t * t * end.y)
        }

        private var angle: Angle {
            let (t, u) = (progress, 1 - progress)
            let x = u * (control.x - start.x) + t * (end.x - control.x), y = u * (control.y - start.y) + t * (end.y - control.y)
            return .radians(atan2(y, x)) + .degrees(45)  // 그림 속 비행기는 오른쪽 위를 본다
        }

        /// 떠날 때와 닿을 때만 흐려진다
        private var fade: Double { min(1, Double(progress) * 8, Double(1 - progress) * 10) }
        /// 가운데서 가장 커졌다가 내려앉으며 작아진다
        private var size: CGFloat { 0.6 + 2.4 * progress * (1 - progress) }

        var body: some View {
            ZStack {
                path.trimmedPath(from: max(0, progress - 0.4), to: progress)
                    .stroke(ReelBrand.accent.opacity(0.55 * (1 - progress)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [2, 8]))
                // 바탕색 테두리를 둘러서 파란 얼굴 위를 지날 때도 보인다.
                ZStack {
                    Image(systemName: "paperplane.fill").foregroundStyle(ReelBrand.background).scaleEffect(1.22)
                    Image(systemName: "paperplane.fill").foregroundStyle(ReelBrand.accent)
                }
                    .font(.system(size: 30, weight: .semibold))
                    .rotationEffect(angle)
                    .scaleEffect(size)
                    .opacity(fade)
                    .position(point)
            }
        }
    }
}

private struct FriendFace: View {
    let friend: OnboardingFriend
    let size: CGFloat

    var body: some View {
        Group {
            // 가입한 친구는 주소록 사진이 아니라 Reel 프로필로 보인다.
            if let photo = friend.member.map(\.photo) ?? friend.photo {
                Image(uiImage: photo).resizable().scaledToFill()
            } else {
                Text(friend.shownName.prefix(1))
                    .font(.system(size: size * 0.4, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(PersonPalette.color(at: friend.member?.colorIndex ?? 6))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

/// 가입한 친구의 Reel 프로필. 상대 팀이 보는 것과 같은 내용이다.
private struct MemberProfileSheet: View {
    let friend: OnboardingFriend
    @Environment(\.dismiss) private var dismiss
    @State private var height: CGFloat = 420

    var body: some View {
        if let member = friend.member {
            VStack(spacing: 18) {
                FriendFace(friend: friend, size: 104)
                VStack(spacing: 6) {
                    OnboardingTitle(text: member.nickname)
                    Text(tr("만 \(member.age)세") + " · " + member.region)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Text(member.bio).font(.body).multilineTextAlignment(.center)
                ChipFlowLayout(spacing: 8, alignment: .center) {
                    ForEach(member.interests, id: \.self) { id in
                        Text(InterestCategory.label(for: id))
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.quaternary, in: Capsule())
                    }
                }
                Text(tr("주소록 이름: \(friend.name)")).font(.footnote).foregroundStyle(.secondary)
                Button { dismiss() } label: { OnboardingSecondaryLabel(title: tr("닫기"), isWide: true) }
                    .onboardingSecondaryButton()
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 24)
            .padding(.top, 34)
            .padding(.bottom, 12)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .presentationDetents([.height(height)])
            .presentationDragIndicator(.visible)
        }
    }
}

/// 시스템 주소록 선택 창. 전화번호가 있는 사람만, 여러 명을 한 번에 고를 수 있다.
@MainActor
final class ContactPicker: NSObject, CNContactPickerDelegate {
    private var onPick: (([OnboardingFriend]) -> Void)?

    func present(onPick: @escaping ([OnboardingFriend]) -> Void) {
        self.onPick = onPick
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        guard var top = window?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let picker = CNContactPickerViewController()
        picker.delegate = self
        picker.predicateForEnablingContact = NSPredicate(format: "phoneNumbers.@count > 0")
        picker.displayedPropertyKeys = [CNContactPhoneNumbersKey]
        top.present(picker, animated: true)
    }

    nonisolated func contactPicker(_ picker: CNContactPickerViewController, didSelect contacts: [CNContact]) {
        let friends = contacts.compactMap { contact -> OnboardingFriend? in
            let phones = contact.phoneNumbers.map(\.value.stringValue)
            guard let phone = phones.first else { return nil }
            let name = CNContactFormatter.string(from: contact, style: .fullName) ?? phone
            let photo = (contact.imageDataAvailable ? contact.thumbnailImageData : nil).flatMap(UIImage.init(data:))
            return OnboardingFriend(name: name, phone: phone, phones: phones, photo: photo)
        }
        guard !friends.isEmpty else { return }
        Task { @MainActor in onPick?(friends) }
    }
}
