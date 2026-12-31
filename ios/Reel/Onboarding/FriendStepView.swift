import Contacts
import ContactsUI
import SwiftUI
import UserNotifications

// 친구 연결. 시스템 주소록 창을 그대로 쓴다: 권한을 묻지 않고, 고른 사람의 정보만 앱에 온다.
// 한 번에 다섯 명까지 고른다. 새 느낌: 친구의 이름이 화면 너비의 칸으로 한 줄씩 쌓이고, 보내면 차례로 부풀며 밝은 색으로 찬다.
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
    @Environment(\.vibe) private var vibe
    @State private var picker = ContactPicker()
    @State private var isSending = false
    @State private var warning: String?
    /// 초대가 이미 닿은 친구와, 방금 닿아서 부풀어 있는 친구
    @State private var landed: Set<UUID> = []
    @State private var swollen: UUID?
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
        VibePage(
            title: title,
            caption: warning ?? notice ?? subtitle,
            isWarning: warning != nil,
            primary: primary,
            // 친구를 고르기 전에는 단추가 하나뿐이다. 건너뛸 수 없다: Reel은 친구를 초대해야 시작된다
            // (2026-12-20 사용자 결정: "나중에" 단추 제거).
            secondary: model.hasInvited || !model.friends.isEmpty ? VibeButton(title: secondaryTitle, isDisabled: isSending, action: secondaryAction) : nil,
            progress: model.invitesFromMain ? nil : model.progress(.friend),
            tone: model.hasInvited ? .green : nil,
            // 가입을 마친 뒤 들어왔으면 가입 화면이 아니라 팀 화면이나 탐색으로 돌아간다.
            back: model.invitesFromMain ? VibeBack(action: leave, isHidden: isSending, swipes: false) : VibeBack(isHidden: isSending)
        ) {
            tiles.frame(minHeight: 330, maxHeight: .infinity)
        }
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

    private var primary: VibeButton {
        VibeButton(
            title: model.hasInvited ? model.invitesFromMain ? tr("완료") : tr("시작하기") : model.friends.isEmpty ? tr("주소록 열기") : tr("초대 보내기"),
            isBusy: isSending,
            demo: model.hasInvited ? model.demoChoices([("저장 실패", .failed)]) { complete() }
                : model.friends.isEmpty ? [] : model.demoChoices([("초대 실패", .failed)]) { send() }
        ) {
            if model.hasInvited { complete() } else if model.friends.isEmpty { choose() } else { send() }
        }
    }

    // MARK: 글

    private var title: String {
        if model.hasInvited {
            return model.invited.count > 1 ? tr("친구들 답장을 기다려요!") : tr("\(model.invited[0].name) 님 답장을 기다려요!")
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
            // 초대가 어떻게 갔는지 알려 준다: 이미 Reel에 있는 친구에게는 앱 알림, 아직 없는 친구에게는 문자 (2026-12-18 사용자 요청).
            let members = model.invited.filter { $0.member != nil }.count
            let way = members == 0 ? tr("문자로 초대 링크를 보냈어요.")
                : members == model.invited.count ? tr("Reel 알림으로 초대를 보냈어요.")
                : tr("Reel에 있는 친구에겐 알림으로,\n아직 없는 친구에겐 문자로 보냈어요.")
            return way + "\n" + (model.invited.count > 1 ? tr("수락한 친구 중에서 팀원을 골라요.") : tr("친구가 수락하면 팀을 만들 수 있어요."))
        }
        guard let first = model.friends.first else { return tr("Reel은 친구와 둘이 한 팀이에요.\n주소록에서 5명까지 고를 수 있어요.") }
        return model.friends.count > 1 ? tr("수락한 친구 중에서 팀원을 골라요.") + "\n" + tr("번호는 초대를 보낼 때만 써요.") : tr("\(shown(first.phone))\n번호는 초대를 보낼 때만 써요.")
    }

    /// 주소록에 적힌 모양이 제각각이라, 이 나라 번호면 같은 모양으로 맞춘다.
    private func shown(_ phone: String) -> String {
        let digits = model.country.digits(from: phone)
        return model.country.isValid(digits) ? model.country.format(digits) : phone
    }

    private var secondaryTitle: String {
        if model.hasInvited { return tr("더 초대하기") }
        return model.friends.count < limit ? tr("더 고르기") : tr("다시 고르기")
    }

    private func secondaryAction() {
        choose(replacing: model.friends.count == limit)
    }

    private var move: Animation? { reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 1.0) }

    // MARK: 칸

    /// 다섯 자리. 고른 친구의 칸은 넓어져서 이름이 크게 들어차고, 남은 자리는 얇게 비어 있다.
    /// 내 사진은 두지 않는다 (2026-12-31 사용자: "여기에 꼭 내가 있어야 하나? 내 프사가").
    private var tiles: some View {
        GeometryReader { proxy in
            let rows = faces.isEmpty ? 1 : faces.count
            let weights = (0..<limit).map { index -> CGFloat in
                guard index < rows else { return 1 }
                return faces.indices.contains(index) && swollen == faces[index].id ? 3.2 : 2.2
            }
            let frames = Letters.frames(count: limit, weights: weights, axis: .vertical, size: proxy.size, gap: VibePageMetrics.gap)
            ZStack(alignment: .topLeading) {
                ForEach(rows..<limit, id: \.self) { index in
                    emptySeat(isNext: index == faces.count)
                        // 아래로 갈수록 옅어져서 화면에 스며든다.
                        .opacity(1 - 0.2 * Double(index - rows))
                        .frame(width: frames[index].width, height: frames[index].height)
                        .rise(0.4 + 0.12 * Double(index), distance: 92)
                        .offset(y: frames[index].minY)
                        .transition(.opacity)
                }
                if faces.isEmpty {
                    // 이름이 들어올 곳에 "친구"가 크게 적혀 있다.
                    Button { choose() } label: {
                        VibeTile(fill: vibe?.ink) {
                            Letters(word: poster("친구"), axis: .horizontal)
                                .environment(\.vibe, vibe?.flipped)
                                .padding(.leading, 20)
                                .padding(.trailing, 66)
                                .padding(.vertical, 20)
                        }
                        .overlay(alignment: .trailing) { TileMark(symbol: "plus", isLit: true).padding(.trailing, 14) }
                    }
                    .buttonStyle(TapStyle(scale: 0.97, bounce: 0))
                    .accessibilityLabel(tr("주소록 열기"))
                    .frame(width: frames[0].width, height: frames[0].height)
                    .rise(0.2, distance: 92)
                    .transition(.opacity)
                } else {
                    ForEach(Array(faces.enumerated()), id: \.element.id) { index, friend in
                        bubble(friend)
                            .frame(width: frames[index].width, height: frames[index].height)
                            .rise(0.2 + 0.12 * Double(index), distance: 92)
                            .offset(y: frames[index].minY)
                            .transition(.opacity)
                    }
                }
            }
        }
    }

    /// 아직 비어 있는 자리. 눌러도 주소록이 열린다. 화면 읽기에는 아래 단추가 같은 일을 해서 숨긴다.
    private func emptySeat(isNext: Bool) -> some View {
        Button { choose() } label: {
            VibeTile { Image(systemName: "plus").font(.system(size: 20, weight: .heavy)).foregroundStyle(vibe?.ink ?? .white).opacity(isNext ? 1 : 0) }
                .opacity(0.55)
        }
        .buttonStyle(TapStyle(scale: 0.98, bounce: 0))
        .disabled(isSending)
        .accessibilityHidden(true)
    }

    private func isSent(_ friend: OnboardingFriend) -> Bool { landed.contains(friend.id) || model.invited.contains { $0.id == friend.id } }

    /// 친구 한 칸과, 눌렀을 때 하는 일. 보내기 전후로 같은 칸이 이어지도록 단추는 하나로 두고 하는 일만 바꾼다(칸을 새로 만들면 이름이 다시 들어온다).
    private func bubble(_ friend: OnboardingFriend) -> some View {
        let isSent = isSent(friend), hasChoices = friend.phones.count > 1 || friend.member != nil
        return Button {
            if isSent { open(friend) } else if hasChoices { Haptic.light(); options = friend } else { remove(friend) }
        } label: { face(friend) }
            .buttonStyle(TapStyle(scale: 0.98, bounce: 0))
            .allowsHitTesting(!isSending && (!isSent || friend.member != nil))
            .accessibilityLabel(isSent ? friend.shownName + ", " + tr("초대 보냄") : hasChoices ? friend.shownName + ", " + friend.phone : tr("\(friend.name) 빼기"))
            .accessibilityHint(isSent && friend.member == nil ? "" : friend.member != nil ? tr("프로필 보기") : hasChoices ? tr("번호를 바꾸거나 뺄 수 있어요") : "")
            .accessibilityRemoveTraits(isSent && friend.member == nil ? .isButton : [])
    }

    private func open(_ friend: OnboardingFriend) {
        Haptic.light()
        profile = friend
    }

    /// 친구 한 칸: 사진(없으면 이름 첫 글자), 왼쪽 아래 유리 이름표, 오른쪽 아래 표시(빼기, 번호 고르기, 보냄)
    private func face(_ friend: OnboardingFriend) -> some View {
        let isSent = isSent(friend)
        return FriendTile(friend: friend, isLit: isSent)
            // 초대장이 닿기 전에는 흐리고, 닿으면 또렷해진다.
            .opacity(isSending && !isSent ? 0.45 : 1)
            .overlay(alignment: .bottomLeading) {
                // 가입한 친구는 Reel 닉네임 앞에 로고가 붙는다.
                let isNamed = FriendTile.saysName(friend)
                HStack(spacing: 5) {
                    if friend.member != nil { ReelMonoLogo(width: 25) }
                    if !isNamed { Text(friend.shownName).lineLimit(1) }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .modifier(ClearGlass(shape: Capsule(), isInteractive: false, shade: 0.34))
                .padding(8)
                .padding(.trailing, 36)
                .opacity(isNamed ? 0 : 1)
            }
            // 사진이면 얼굴을 가리지 않게 구석에 둔다.
            .overlay(alignment: FriendTile.saysName(friend) ? .trailing : .bottomTrailing) {
                if isSent || !isSending {
                    TileMark(symbol: isSent ? "checkmark" : friend.phones.count > 1 || friend.member != nil ? "chevron.down" : "xmark", isLit: isSent, isOnPhoto: !FriendTile.saysName(friend))
                        .padding(.trailing, FriendTile.saysName(friend) ? 14 : 9)
                        .padding(.bottom, FriendTile.saysName(friend) ? 0 : 9)
                        .transition(.opacity)
                }
            }
            .accessibilityHidden(true)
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
        notice = members.isEmpty ? nil : (members.count > 1 ? tr("이미 Reel에 있는 친구가 \(members.count)명 있어요!") : tr("\(members[0].name) 님은 이미 Reel에 있어요!")) + "\n" + tr("누르면 프로필이 보여요.")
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

    /// 가입을 마친 뒤 들어온 친구 고르기에서 나간다.
    /// 이미 보낸 초대가 있으면 "시작하기"와 같다: 보낸 친구를 이 팀에 남긴다. "더 초대하기"로 더 고르기만 하고 아직 보내지 않은 친구는 버린다.
    /// 보낸 것이 없으면 고르기만 한 친구는 버린다. 새로 만든 빈 자리였다면 지우고 보던 팀으로 돌아간다.
    private func leave() {
        guard model.invited.isEmpty else {
            model.friends = []
            complete()
            return
        }
        model.friends = []
        // invitesFromMain은 여기서 끄지 않는다. 끄면 화면이 옅어지는 동안 가입 단계의 진행 막대가 비친다. 가입을 새로 시작할 때(begin) 꺼진다.
        if store.activeSlot.isBlank { store.removeActiveTeam() }
        store.phase = .main
    }

    private func send() {
        guard !isSending, !model.friends.isEmpty else { return }
        let friends = model.friends
        Task {
            isSending = true
            warning = nil
            notice = nil
            do {
                try await model.service.sendInvites(to: friends.map(model.invitePhone(of:)))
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

    /// 초대가 친구에게 하나씩 닿는다. 친구 칸이 위에서부터 차례로 부풀며 또렷해지고 확인 표시가 붙는다.
    /// 진동: 처음에 부드럽게 한 번, 친구마다 또렷하게 한 번씩(뒤로 갈수록 조금 세게), 끝에 성공 진동.
    private func fly(to friends: [OnboardingFriend]) async {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.9)
        try? await Task.sleep(for: .milliseconds(250))
        for (index, friend) in friends.enumerated() {
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: min(1, 0.6 + 0.1 * CGFloat(index)))
            withAnimation(.smooth(duration: 0.6)) {
                landed.insert(friend.id)
                swollen = friend.id
            }
            try? await Task.sleep(for: .milliseconds(420))
        }
        withAnimation(.smooth(duration: 0.8)) { swollen = nil }
        try? await Task.sleep(for: .milliseconds(450))
    }
}

/// 친구의 칸. 사진이 없으면 이름의 첫 글자가 칸을 채운다.
private struct FriendTile: View {
    let friend: OnboardingFriend
    /// 초대가 닿았다. 칸이 밝은 색으로 차고 이름이 짙어진다.
    var isLit = false
    @Environment(\.vibe) private var vibe

    var body: some View {
        // 가입한 친구는 주소록 사진이 아니라 Reel 프로필로 보인다.
        if let photo = friend.member.map(\.photo) ?? friend.photo {
            VibePhoto(image: photo)
        } else {
            VibeTile(fill: isLit ? vibe?.ink : nil) {
                HStack(spacing: 12) {
                    if friend.member != nil { ReelMonoLogo(width: 46).environment(\.colorScheme, isLit ? .light : .dark) }
                    let word = friend.shownName.posterName
                    Letters(word: word, axis: .horizontal, gap: 5, isLive: true)
                        .environment(\.vibe, isLit ? vibe?.flipped : vibe)
                        .frame(maxWidth: CGFloat(word.count) * 130, maxHeight: 190)
                }
                .padding(.leading, 18)
                .padding(.trailing, 66)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// 큰 글자가 이미 이름을 다 말하고 있으면 이름표를 겹쳐 달지 않는다.
    static func saysName(_ friend: OnboardingFriend) -> Bool {
        (friend.member.map(\.photo) ?? friend.photo) == nil && friend.shownName.posterName.count > 1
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
                FriendTile(friend: friend).frame(height: 230)
                VStack(spacing: 6) {
                    OnboardingTitle(text: member.nickname)
                    Text(tr("만 \(member.age)세") + " · " + Districts.shown(member.region))
                        .font(.callout.weight(.medium))
                }
                Text(member.bio).font(.body).multilineTextAlignment(.center)
                ChipFlowLayout(spacing: 8, alignment: .center) {
                    ForEach(member.interests, id: \.self) { id in
                        Text(InterestCategory.label(for: id))
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.white.opacity(0.18), in: Capsule())
                    }
                }
                Text(tr("주소록 이름: \(friend.name)")).font(.footnote)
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
            .modifier(VibeSheet())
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
