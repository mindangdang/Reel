import SwiftUI

// 팀이 만들어지기까지의 화면들: 답장 기다리기(수락한 친구 고르기), 받은 초대, 친구의 결정 기다리기, "우리 팀이 생겼어요".

// MARK: - 답장 기다리기

/// 초대를 보내고 친구의 답을 기다리는 화면 (2026-12-19 사용자 요청으로 다시 짬).
/// 가장 먼저 수락한 친구와 바로 팀이 되지 않는다. 수락한 친구는 얼굴이 켜지고, 그중 한 명을 골라 "이 친구랑 팀 할까요?"에 답한다.
/// 초대한 친구가 없으면 "아직 없다"고 알려 주는 대신 바로 친구를 고른다. 단추를 누르면 그 자리에서 주소록이 열린다
/// (2027-01-01 사용자: "이 화면 필요없다 하면 지워", "뭘 해야하는지도 모르겠고").
struct TeamWaitingView: View {
    let me: UIImage?
    let friends: [InvitedFriend]
    /// 팀원으로 고른 친구
    let chosen: String?
    /// 방금 수락한 친구의 이름
    let news: String?
    let warning: String?
    let isBusy: Bool
    let onChoose: (String) -> Void
    let onConfirm: () -> Void
    /// 초대한 친구가 없을 때 주소록에서 고른 친구들을 보내기 화면으로 넘긴다.
    var onPick: ([OnboardingFriend]) -> Void = { _ in }
    /// 친구 고르기로 돌아가는 길. 없으면 버튼을 보이지 않는다.
    var onInvite: (() -> Void)?
    /// 초대를 다시 보낼 수 있게 되는 때. 지났으면 바로 보낼 수 있다.
    var resendAt = Date.distantPast
    var isResending = false
    /// 방금 다시 보냈다. 잠깐 그렇다고 알려 준다.
    var didResend = false
    /// 아직 수락하지 않은 친구들에게 초대를 다시 보낸다. 없으면 버튼을 보이지 않는다.
    var onResend: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.vibe) private var vibe
    @State private var picker = ContactPicker()
    /// 답을 기다리는 칸들이 번갈아 숨 쉬듯 옅어졌다 또렷해진다.
    @State private var breath: Int?

    private var accepted: [InvitedFriend] { friends.filter(\.hasAccepted) }
    /// 아직 답하지 않은 친구들
    private var pending: [InvitedFriend] { friends.filter { !$0.hasAccepted && !$0.hasDeclined } }
    /// 초대한 친구가 모두 거절해서 더 기다릴 사람이 없다.
    private var allDeclined: Bool { !friends.isEmpty && accepted.isEmpty && pending.isEmpty }
    private var pick: InvitedFriend? { accepted.first { $0.id == chosen } }

    private var title: String {
        guard let first = friends.first else { return tr("같이 나갈 친구를 골라요") }
        if let pick { return tr("\(pick.name) 님이랑 팀 할까요?") }
        if !accepted.isEmpty { return tr("누구랑 팀 할까요?") }
        if allDeclined { return tr("다른 친구를 초대해 볼까요?") }
        if pending.count == 1, let only = pending.first { return tr("\(only.name) 님 답장을 기다려요!") }
        return friends.count > 1 ? tr("친구들 답장을 기다려요!") : tr("\(first.name) 님 답장을 기다려요!")
    }

    private var subtitle: String {
        let first = friends.first
        guard !friends.isEmpty else { return tr("Reel은 친구와 둘이 한 팀이에요.\n5명까지 물어보고 한 명을 고르면 돼요.") }
        // 기다리는 동안 앱을 켜 둘 필요가 없다는 것을 알려 준다 (2026-12-19 사용자 요청).
        if allDeclined { return friends.count > 1 ? tr("초대한 친구들이 이번엔 함께하기 어렵대요.") : tr("\(first?.name ?? "") 님이 이번엔 함께하기 어렵대요.") }
        guard !accepted.isEmpty else {
            // 기다리는 동안 앱을 켜 둘 필요가 없다는 것까지 한 줄로 말한다. 며칠 동안 열려 있는지는 끝났을 때 알려 준다.
            return didResend ? tr("초대를 다시 보냈어요.") : AlertsPermission.isOff ? tr("답이 오면 이 화면에 나와요.") : tr("앱을 나가도 답이 오면 알려 드릴게요.")
        }
        // 한 줄만: 고를 사람이 여럿이면 할 일을, 한 명이면 그 소식을 말한다.
        if accepted.count > 1 { return tr("수락한 친구 중에서 한 명을 골라 주세요.") }
        if pending.isEmpty { return tr("이제 팀을 만들 수 있어요.") }
        return news.map { tr("\($0) 님이 수락했어요!") } ?? tr("다른 친구 답장을 더 기다려도 돼요.")
    }

    var body: some View {
        TeamPage(title: title, subtitle: subtitle, warning: warning) {
            if friends.isEmpty {
                AskTalk(action: pickFriends).frame(minHeight: 300, maxHeight: .infinity).padding(.top, 6)
            } else {
                VStack(spacing: VibePageMetrics.gap) {
                    seats.frame(minHeight: CGFloat(friends.count) * (friends.count > 3 ? 54 : 74), maxHeight: .infinity)
                    if !pending.isEmpty, pick == nil { facts.transition(.opacity) }
                    // 알림이 꺼져 있을 때만 켜는 길을 둔다.
                    if accepted.isEmpty, !allDeclined { AlertsButton().transition(.opacity) }
                }
            }
        } footer: {
            if let pick {
                OnboardingPrimaryButton(title: tr("\(pick.name) 님이랑 팀 하기"), showsArrow: false, isBusy: isBusy, action: onConfirm)
                    .transition(.opacity)
            } else if friends.isEmpty {
                OnboardingPrimaryButton(title: tr("주소록 열기"), action: pickFriends)
                    .accessibilityIdentifier("foundation-home-new-team")
            } else if allDeclined, let onInvite {
                OnboardingPrimaryButton(title: tr("친구 초대하기"), action: onInvite)
                    .accessibilityIdentifier("foundation-home-new-team")
            } else if !pending.isEmpty {
                if let onResend { ResendButton(availableAt: resendAt, isBusy: isResending, action: onResend) }
                if let onInvite {
                    Button(action: onInvite) { OnboardingSecondaryLabel(title: tr("친구 더 초대하기"), isWide: true) }.onboardingSecondaryButton()
                }
            }
        }
        .task(id: pending.count) {
            guard !calm, !pending.isEmpty else { return }
            while (try? await Task.sleep(for: .seconds(breath == nil ? 1.4 : 2.6))) != nil {
                withAnimation(.timingCurve(0.45, 0, 0.35, 1, duration: 2.2)) { breath = breath == 0 ? 1 : 0 }
            }
        }
    }

    private func pickFriends() { picker.present(onPick: onPick) }

    /// 기다리는 동안 궁금한 것 두 가지: 몇 명이 답해야 하는지, 언제까지인지 (2027-01-01 사용자: "정보가 조금 더 있으면 좋을듯").
    private var facts: some View {
        // 따로따로 초대했으면 가장 먼저 끝나는 날을 적는다.
        let first = pending.map(\.invitedAt).min() ?? .now, last = Calendar.current.date(byAdding: .day, value: 7, to: first) ?? first
        return VStack(spacing: 2) {
            if friends.count > 1, accepted.isEmpty { Text(tr("한 명만 수락해도 팀을 만들 수 있어요.")) }
            Text(tr("초대는 \(last.formatted(.inApp.month().day().weekday(.abbreviated)))까지 열려 있어요."))
        }
        .font(.subheadline.weight(.medium))
        .multilineTextAlignment(.center)
        .padding(.top, 8)
        .rise(0.9, distance: 30)
    }

    /// 초대한 친구마다 한 칸. 어떻게 언제 보냈는지가 이름과 한 칸에 적혀 있고, 수락하면 칸이 밝게 차고 커진다. 여럿이 수락했으면 눌러서 한 명을 고른다.
    private var seats: some View {
        GeometryReader { proxy in
            let frames = Letters.frames(count: friends.count, weights: friends.map(weight), axis: .vertical, size: proxy.size, gap: VibePageMetrics.gap)
            ZStack(alignment: .topLeading) {
                ForEach(Array(friends.enumerated()), id: \.element.id) { index, friend in
                    let isChosen = friend.id == chosen
                    Button { onChoose(friend.id) } label: {
                        PersonTile(name: friend.name, photo: friend.photo, note: note(of: friend), isLit: isChosen || friend.hasAccepted && accepted.count == 1)
                            .saturation(friend.hasDeclined ? 0.3 : 1)
                    }
                    .buttonStyle(TapStyle(scale: 0.98, bounce: 0))
                    .disabled(isBusy || !friend.hasAccepted)
                    .opacity(friend.hasDeclined ? 0.4 : friend.hasAccepted || breath == nil ? 1 : index % 2 == breath ? 1 : 0.8)
                    .accessibilityLabel(friend.name + ", " + status(of: friend))
                    .accessibilityAddTraits(isChosen ? .isSelected : [])
                    .frame(width: frames[index].width, height: frames[index].height)
                    .rise(0.15 + 0.2 * Double(index), distance: 84)
                    .offset(y: frames[index].minY)
                }
            }
        }
    }

    private func weight(_ friend: InvitedFriend) -> CGFloat {
        if friend.id == chosen { return 1.9 }
        if friend.hasAccepted { return 1.5 }
        if friend.hasDeclined { return 0.7 }
        return breath.map { (friends.firstIndex(of: friend) ?? 0) % 2 == $0 && friends.count > 1 ? 1.12 : 1 } ?? 1
    }

    /// 이름 곁에 적는 말. 아직 답하지 않은 친구는 언제 보냈는지까지 적는다.
    private func note(of friend: InvitedFriend) -> String {
        guard !friend.hasAccepted, !friend.hasDeclined else { return status(of: friend) }
        let when = Calendar.current.isDateInToday(friend.sentAt) ? friend.sentAt.clockText : friend.sentAt.formatted(.inApp.month().day())
        return status(of: friend) + "\n" + when
    }

    private func status(of friend: InvitedFriend) -> String {
        friend.hasAccepted ? tr("수락했어요") : friend.hasDeclined ? tr("이번엔 어렵대요") : friend.isMember ? tr("Reel 알림으로 보냄") : tr("문자로 보냄")
    }
}

/// "초대 다시 보내기". 한 번 보내면 정해진 시간 동안은 보이지 않는다(친구에게 연달아 가지 않게). 남은 시간을 세어 주지도 않는다.
private struct ResendButton: View {
    let availableAt: Date
    let isBusy: Bool
    let action: () -> Void

    var body: some View {
        TimelineView(.explicit([availableAt])) { context in
            let isOpen = max(context.date, .now) >= availableAt
            QuietButton(title: tr("초대 다시 보내기"), action: action)
                .opacity(isBusy || !isOpen ? 0 : 1)
                .overlay { if isBusy { ProgressView() } }
                .disabled(isBusy || !isOpen)
                .accessibilityHidden(!isOpen)
                .animation(.smooth(duration: 0.5), value: isOpen)
        }
    }
}

/// 기다리는 동안 할 수 있는 일 한 줄.
struct WaitAction: View {
    let symbol: String
    let title: String
    let action: () -> Void

    // 글자만 있는 가벼운 버튼이다. 알약 모양도 그림도 없이, 글자 옆에 작은 화살표 하나만 둔다
    // (2026-12-20 밤 사용자 지적: 알약 버튼이 디자인적으로 별로다, 가볍게 텍스트형으로). 누르는 자리는 44pt다.
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .accessibilityHidden(true)
            }
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(TapStyle())
    }
}

/// 내 프로필 카드를 다시 본다. 상대 팀에게 보이는 모습 그대로이고, 눌러서 뒤집을 수 있다.
struct MyCardSheet: View {
    let info: ProfileCardInfo
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 14) {
            ProfileCard(info: info)
                .frame(width: 320, height: 430)
            Button { dismiss() } label: { OnboardingSecondaryLabel(title: tr("닫기"), isWide: true) }
                .onboardingSecondaryButton()
        }
        .padding(.horizontal, 24)
        .padding(.top, 30)
        .padding(.bottom, 12)
        .presentationDetents([.height(570)])
        .presentationDragIndicator(.visible)
        .modifier(VibeSheet())
    }
}

// MARK: - 받은 초대

/// 이미 가입한 사람이 앱 알림으로 초대를 받았을 때 (2026-12-18 밤 사용자 요청: "이미 앱이 있는 사람이면 푸시 알림으로 물어봐주고").
struct InviteAskView: View {
    let inviter: OnboardingInviter?
    let warning: String?
    let isBusy: Bool
    let onAnswer: (Bool) -> Void
    @State private var asksDecline = false

    var body: some View {
        let name = inviter?.name ?? ""
        TeamPage(title: tr("\(name) 님이 팀에 초대했어요"), subtitle: tr("수락하면 \(name) 님에게 바로 알려요."), warning: warning) {
            SoloName(name: name, photo: inviter?.photo)
        } footer: {
            OnboardingButtonPair {
                // 거절은 되돌릴 수 없다(다시 함께하려면 새 초대가 필요하다, 민준님 R2 Q2-B). 그래서 "다음에"가 아니라 "거절하기"로 쓰고 한 번 묻는다.
                // 지금 답하지 않으려면 그대로 두고 다른 팀이나 탐색으로 옮기면 된다.
                Button { asksDecline = true } label: { OnboardingSecondaryLabel(title: tr("거절하기")) }
                    .onboardingSecondaryButton()
                    .disabled(isBusy)
                    .confirmationDialog(tr("\(name) 님의 초대를 거절할까요?"), isPresented: $asksDecline, titleVisibility: .visible) {
                        Button(tr("거절하기"), role: .destructive) { onAnswer(false) }
                        Button(tr("그대로 두기"), role: .cancel) {}
                    } message: {
                        Text(tr("\(name) 님에게 이번엔 어렵다고 전해요. 다시 함께하려면 새 초대를 받아야 해요."))
                    }
                OnboardingPrimaryButton(title: tr("수락하기"), showsArrow: false, isBusy: isBusy) { onAnswer(true) }
            }
        }
    }
}

/// 초대를 수락한 뒤. 초대한 친구가 수락한 사람 중에서 팀원을 고를 때까지 기다린다.
/// 초대는 7일 동안 열려 있고, 그 안에 팀이 되기 전이면 수락을 취소할 수 있다(2026-12-21 민준님 R2 Q1-A·Q2-B).
struct TeamPendingView: View {
    let me: UIImage?
    let inviter: OnboardingInviter?
    let warning: String?
    var isBusy = false
    /// 수락을 취소한다. 없으면 단추를 보이지 않는다.
    var onWithdraw: (() -> Void)?
    @State private var asksWithdraw = false

    var body: some View {
        let name = inviter?.name ?? ""
        TeamPage(title: tr("\(name) 님에게 수락을 알렸어요"),
                 subtitle: AlertsPermission.isOff ? tr("팀이 정해지면 이 화면에 나와요.") : tr("팀이 정해지면 알림으로 알려 드릴게요."),
                 warning: warning) {
            SoloName(name: name, photo: inviter?.photo, isWaiting: true)
        } footer: {
            // 눈에 띄는 단추는 두지 않는다: 기다리는 화면이라 할 일은 없고, 마음이 바뀐 사람만 찾아 누르면 된다.
            ChipFlowLayout(spacing: 6) {
                AlertsButton()
                if let onWithdraw {
                    QuietButton(title: tr("수락 취소하기"), isSmall: true) { asksWithdraw = true }
                        // 서버 답을 기다리는 동안에는 글자 대신 도는 표시를 둔다(멈춘 것처럼 보이지 않게). 자리 크기는 그대로다.
                        .opacity(isBusy ? 0 : 1)
                        .overlay { if isBusy { ProgressView() } }
                        .disabled(isBusy)
                        .confirmationDialog(tr("수락을 취소할까요?"), isPresented: $asksWithdraw, titleVisibility: .visible) {
                            Button(tr("수락 취소하기"), role: .destructive, action: onWithdraw)
                            Button(tr("그대로 두기"), role: .cancel) {}
                        } message: {
                            Text(tr("\(name) 님의 팀원 후보에서 빠져요. 다시 함께하려면 새 초대를 받아야 해요."))
                        }
                }
            }
        }
    }
}

// MARK: - 호스트가 약속을 정하는 중

/// 초대받은 팀원이 첫 약속을 기다리는 화면. 호스트(초대한 친구)가 팀 이름을 짓고 약속을 올리면 확인하는 화면(PlanReviewView)으로 넘어간다.
/// 규칙(2026-12-20 사용자 결정): 초대를 보낸 사람이 호스트이고 첫 결정권을 가진다. 올린 뒤에는 팀원도 고칠 수 있다.
struct HostPlanningView: View {
    let me: UIImage?
    let mate: User?
    let warning: String?

    var body: some View {
        let name = mate?.name ?? ""
        TeamPage(title: tr("\(name) 님이 약속을 잡고 있어요"),
                 subtitle: tr("올라오면 여기서 확인해요."), warning: warning) {
            SoloName(name: name, photo: mate?.photo, isWaiting: true)
        } footer: {
            EmptyView()
        }
    }
}

// MARK: - 우리 팀이 생겼어요

/// 초대받은 팀원의 "우리 팀이 생겼어요!" 화면. 두 이름이 만나는 장면(TeamBirth)이 나오고, 글을 읽을 만큼 머문 뒤 저절로 다음 화면으로 간다.
/// 누를 것이 없다. 호스트는 이 화면 대신, 같은 장면이 팀 이름으로 이어지는 TeamNameView를 본다.
/// (2026-12-31 사용자: "버튼 눌러서 팀프로필만든는게 아니라 그냥 저 화면 나오고 바로 팀 프로필 만들기 화면으로 자동으로 이동")
struct TeamCreatedView: View {
    let me: User
    let mate: User?
    let onNext: () -> Void
    @State private var showsText = false
    @State private var didLeave = false

    var body: some View {
        TeamPage(title: tr("우리 팀이 생겼어요!"), subtitle: tr("첫 약속은 \(mate?.name ?? "") 님이 정해요."), showsText: showsText) {
            TeamBirth(mine: me.name.isEmpty ? bigLabel("나") : me.name.posterName, mate: (mate?.name ?? "").posterName, photo: mate?.photo,
                      onTogether: { showsText = true },
                      onLeave: {
                          guard !didLeave else { return }
                          didLeave = true
                          onNext()
                      })
                .frame(minHeight: 300, maxHeight: .infinity)
        } footer: {}
    }
}
