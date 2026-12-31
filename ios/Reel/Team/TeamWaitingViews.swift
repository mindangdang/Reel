import SwiftUI

// 팀이 만들어지기까지의 화면들: 답장 기다리기(수락한 친구 고르기), 받은 초대, 친구의 결정 기다리기, "우리 팀이 생겼어요".

// MARK: - 답장 기다리기

/// 초대를 보내고 친구의 답을 기다리는 화면 (2026-12-19 사용자 요청으로 다시 짬).
/// 가장 먼저 수락한 친구와 바로 팀이 되지 않는다. 수락한 친구는 얼굴이 켜지고, 그중 한 명을 골라 "이 친구랑 팀 할까요?"에 답한다.
/// 초대한 친구가 없으면 Reel이 어떻게 진행되는지 세 단계로 알려 준다.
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
    /// 친구 고르기로 돌아가는 길. 없으면 버튼을 보이지 않는다.
    var onInvite: (() -> Void)?
    /// 초대를 다시 보낼 수 있게 되는 때. 지났으면 바로 보낼 수 있다.
    var resendAt = Date.distantPast
    var isResending = false
    /// 방금 다시 보냈다. 잠깐 그렇다고 알려 준다.
    var didResend = false
    /// 아직 수락하지 않은 친구들에게 초대를 다시 보낸다. 없으면 버튼을 보이지 않는다.
    var onResend: (() -> Void)?
    /// 내 프로필 카드를 연다. 없으면 버튼을 보이지 않는다.
    var onCard: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var calm
    /// 답을 기다리는 칸들이 번갈아 숨 쉬듯 옅어졌다 또렷해진다.
    @State private var breath: Int?

    private var accepted: [InvitedFriend] { friends.filter(\.hasAccepted) }
    /// 아직 답하지 않은 친구들
    private var pending: [InvitedFriend] { friends.filter { !$0.hasAccepted && !$0.hasDeclined } }
    /// 초대한 친구가 모두 거절해서 더 기다릴 사람이 없다.
    private var allDeclined: Bool { !friends.isEmpty && accepted.isEmpty && pending.isEmpty }
    private var pick: InvitedFriend? { accepted.first { $0.id == chosen } }

    private var title: String {
        guard let first = friends.first else { return tr("아직 팀원이 없어요") }
        if let pick { return tr("\(pick.name) 님이랑 팀 할까요?") }
        if !accepted.isEmpty { return tr("누구랑 팀 할까요?") }
        if allDeclined { return tr("다른 친구를 초대해 볼까요?") }
        if pending.count == 1, let only = pending.first { return tr("\(only.name) 님 답장을 기다려요!") }
        return friends.count > 1 ? tr("친구들 답장을 기다려요!") : tr("\(first.name) 님 답장을 기다려요!")
    }

    /// 친구가 수락하면 무슨 일이 생기는지
    private var next: String {
        return AlertsPermission.isOff ? tr("수락하면 이 화면에 나와요.") : tr("수락하면 알림으로 알려 드릴게요.")
    }

    private var subtitle: String {
        let first = friends.first
        guard !friends.isEmpty else { return tr("먼저 둘러보고 싶으면 아래 탐색을 눌러 보세요.") }
        // 기다리는 동안 앱을 켜 둘 필요가 없다는 것을 알려 준다 (2026-12-19 사용자 요청).
        if allDeclined { return friends.count > 1 ? tr("초대한 친구들이 이번엔 함께하기 어렵대요.") : tr("\(first?.name ?? "") 님이 이번엔 함께하기 어렵대요.") }
        guard !accepted.isEmpty else {
            // 초대는 7일 동안 열려 있다(2026-12-21 민준님 R2 Q1-A). 그 뒤에는 "초대 기간이 끝났어요" 화면이 된다.
            return (didResend ? tr("초대를 다시 보냈어요.") : next) + "\n"
                + tr("초대는 \(TeamEnding.inviteDays)일 동안 열려 있어요. 앱을 나가도 괜찮아요.")
        }
        let rest: String
        if accepted.count > 1 {
            rest = tr("수락한 친구 중에서 한 명을 골라 주세요.")
        } else if !pending.isEmpty {
            rest = tr("다른 친구 답장을 더 기다려도 돼요.")
        } else {
            rest = tr("이제 팀을 만들 수 있어요.")
        }
        // 한 명만 불렀으면 얼굴 바로 아래에 "수락했어요"가 있으니 같은 말을 두 번 하지 않는다.
        guard let news, friends.count > 1 else { return rest }
        return tr("\(news) 님이 수락했어요!") + "\n" + rest
    }

    var body: some View {
        TeamPage(title: title, subtitle: subtitle, warning: warning) {
            if friends.isEmpty {
                TeamHowItWorks()
            } else {
                VStack(spacing: VibePageMetrics.gap) {
                    seats.frame(minHeight: CGFloat(friends.count) * (friends.count > 3 ? 54 : 74), maxHeight: .infinity)
                    // 아무도 수락하지 않은 동안에는 할 일이 없어 화면이 비어 보인다 (2026-12-19 사용자 지적).
                    // 그동안 볼 것과 할 것을 둔다. 누가 수락하면 팀원을 고르는 데 집중하도록 물러난다.
                    if accepted.isEmpty, !allDeclined { meanwhile.transition(.opacity) }
                }
            }
        } footer: {
            if let pick {
                OnboardingPrimaryButton(title: tr("\(pick.name) 님이랑 팀 하기"), showsArrow: false, isBusy: isBusy, action: onConfirm)
                    .transition(.opacity)
            } else if friends.isEmpty || allDeclined, let onInvite {
                OnboardingPrimaryButton(title: tr("친구 초대하기"), action: onInvite)
                    .accessibilityIdentifier("foundation-home-new-team")
            } else if !pending.isEmpty, let onResend {
                ResendButton(availableAt: resendAt, isBusy: isResending, action: onResend)
            }
        }
        .task(id: pending.count) {
            guard !calm, !pending.isEmpty else { return }
            while (try? await Task.sleep(for: .seconds(breath == nil ? 1.4 : 2.6))) != nil {
                withAnimation(.timingCurve(0.45, 0, 0.35, 1, duration: 2.2)) { breath = breath == 0 ? 1 : 0 }
            }
        }
    }

    /// 초대한 친구마다 한 칸. 수락하면 칸이 밝게 차고 커진다. 여럿이 수락했으면 눌러서 한 명을 고른다.
    private var seats: some View {
        GeometryReader { proxy in
            let frames = Letters.frames(count: friends.count, weights: friends.map(weight), axis: .vertical, size: proxy.size, gap: VibePageMetrics.gap)
            ZStack(alignment: .topLeading) {
                ForEach(Array(friends.enumerated()), id: \.element.id) { index, friend in
                    let isChosen = friend.id == chosen
                    Button { onChoose(friend.id) } label: {
                        PersonTile(name: friend.name, photo: friend.photo, note: status(of: friend), isLit: isChosen || friend.hasAccepted && accepted.count == 1)
                            .saturation(friend.hasDeclined ? 0.3 : 1)
                    }
                    .buttonStyle(TapStyle(scale: 0.98, bounce: 0))
                    .disabled(isBusy || !friend.hasAccepted)
                    .opacity(friend.hasDeclined ? 0.4 : friend.hasAccepted || breath == nil ? 1 : index % 2 == breath ? 1 : 0.66)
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

    /// 기다리는 동안 볼 것과 할 것: 앞으로의 순서, 내 프로필 카드 보기, 친구 더 초대하기.
    private var meanwhile: some View {
        VStack(spacing: 2) {
            TeamSteps().rise(0.8)
            ChipFlowLayout(spacing: 2) {
                if let onCard { WaitAction(symbol: "", title: tr("내 프로필 카드 보기"), action: onCard) }
                if let onInvite { WaitAction(symbol: "", title: tr("친구 더 초대하기"), action: onInvite) }
                AlertsButton()
            }
            .rise(0.9)
        }
    }

    private func status(of friend: InvitedFriend) -> String {
        friend.hasAccepted ? tr("수락했어요") : friend.hasDeclined ? tr("이번엔 어렵대요") : friend.isMember ? tr("Reel 알림으로 보냄") : tr("문자로 보냄")
    }
}

/// "초대 다시 보내기". 한 번 보내면 정해진 시간 동안은 남은 시간을 보여 주고 누를 수 없다(친구에게 연달아 가지 않게).
private struct ResendButton: View {
    let availableAt: Date
    let isBusy: Bool
    let action: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = Int(availableAt.timeIntervalSince(context.date).rounded(.up))
            if left > 0 {
                OnboardingSecondaryLabel(title: tr("\(Self.clock(left)) 뒤에 다시 보낼 수 있어요"), isWide: true)
                    .monospacedDigit()
                    .opacity(0.72)
                    .accessibilityAddTraits(.updatesFrequently)
            } else {
                Button(action: action) {
                    OnboardingSecondaryLabel(title: tr("초대 다시 보내기"), isWide: true)
                        .opacity(isBusy ? 0 : 1)
                        .overlay { if isBusy { ProgressView() } }
                }
                .onboardingSecondaryButton()
                .disabled(isBusy)
            }
        }
    }

    /// 남은 시간을 "2:05"처럼 적는다.
    private static func clock(_ seconds: Int) -> String {
        "\(seconds / 60):" + (seconds % 60 < 10 ? "0" : "") + "\(seconds % 60)"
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

/// 앞으로의 순서 세 가지
private enum TeamStep: Int, CaseIterable {
    case invite, post, meet
    var word: String {
        switch self {
        case .invite: poster("친구")
        case .post: poster("약속")
        case .meet: poster("만남")
        }
    }
    var title: String {
        switch self {
        case .invite: tr("친구 초대")
        case .post: tr("약속 올리기")
        case .meet: tr("상대 팀 만나기")
        }
    }
    var detail: String {
        switch self {
        case .invite: tr("친구 한 명과 둘이서 한 팀이 돼요.")
        case .post: tr("친구와 잡은 약속에서 같이 놀 시간을 올려요.")
        case .meet: tr("맞는 팀을 둘러보고 신청해요.")
        }
    }
}

/// 초대한 친구가 없을 때 보여 주는 진행 순서 (2026-12-19 사용자 요청: "아무것도 없으니까 뭐가 어떻게 진행되는 건지 모르겠어").
/// 지금 할 차례인 첫 칸만 밝게 찬다.
private struct TeamHowItWorks: View {
    @Environment(\.vibe) private var vibe

    var body: some View {
        let tone = vibe ?? .rose
        VStack(spacing: VibePageMetrics.gap) {
            ForEach(TeamStep.allCases, id: \.self) { step in
                let isNow = step == .invite
                VibeTile(fill: isNow ? tone.ink : nil) {
                    VStack(alignment: .leading, spacing: 9) {
                        FitWord(word: step.word, limit: 6).environment(\.vibe, isNow ? tone.flipped : tone)
                        Text(step.detail)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(isNow ? tone.deep : .white)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 112, maxHeight: 220)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(step.title + ", " + step.detail)
                .rise(0.2 + 0.3 * Double(step.rawValue), distance: 84)
            }
        }
    }
}

/// 기다리는 동안 앞으로의 순서를 한 줄로. 지금 단계만 밝다.
private struct TeamSteps: View {
    @Environment(\.vibe) private var vibe

    var body: some View {
        let tone = vibe ?? .rose
        HStack(spacing: 5) {
            ForEach(TeamStep.allCases, id: \.self) { step in
                let isNow = step == .invite, shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
                Text(step.title)
                    .font(.footnote.weight(.bold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(isNow ? tone.deep : .white)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(isNow ? tone.ink : tone.well, in: shape)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(tr("이렇게 진행돼요") + ", " + TeamStep.allCases.map(\.title).joined(separator: ", "))
    }
}

/// 큰 낱말 한 줄과 친구 한 명의 칸. 친구의 초대를 받았거나 친구를 기다리는 화면들의 모양이다.
struct WordAndPerson: View {
    let word: String
    let name: String
    let photo: UIImage?
    var isWaiting = true

    var body: some View {
        VStack(spacing: VibePageMetrics.gap) {
            WordBanner(word: word, height: 128, isWaiting: isWaiting)
            PersonTile(name: name, photo: photo).rise(0.5, distance: 92)
        }
        .frame(minHeight: 330, maxHeight: .infinity)
        .accessibilityHidden(true)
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
        TeamPage(title: tr("\(name) 님이 팀원으로 초대했어요"), subtitle: tr("수락하면 \(name) 님에게 바로 알려요."), warning: warning) {
            WordAndPerson(word: poster("초대"), name: name, photo: inviter?.photo, isWaiting: false)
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
                 subtitle: (AlertsPermission.isOff ? tr("\(name) 님이 팀을 정하면 이 화면에 나와요.") : tr("\(name) 님이 팀을 정하면 알림으로 알려 드릴게요.")) + "\n" + tr("\(TeamEnding.inviteDays)일 안에 정해지지 않으면 초대가 끝나요."),
                 warning: warning) {
            WordAndPerson(word: poster("수락"), name: name, photo: inviter?.photo)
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
        TeamPage(title: tr("\(name) 님이 약속을 정하고 있어요"),
                 subtitle: tr("올라오면 여기서 확인해요.\n둘 다 확인해야 다른 팀에게 보여요."), warning: warning) {
            WordAndPerson(word: poster("약속"), name: name, photo: mate?.photo)
        } footer: {
            EmptyView()
        }
    }
}

// MARK: - 우리 팀이 생겼어요

/// "우리 팀이 생겼어요!" 화면. 큰 "우리팀" 글자가 두 사람 사이를 벌리고 있다가 고무판처럼 줄어들며, 위의 나와 아래의 친구가 가까이 붙는다.
struct TeamCreatedView: View {
    let me: User
    let mate: User?
    /// 내가 호스트(초대를 보낸 쪽)인지. 첫 약속을 누가 정하는지 이 화면에서 한 번 알려 준다.
    var isHost = true
    let onNext: () -> Void
    @Environment(\.accessibilityReduceMotion) private var calm
    /// 둘이 가까이 붙었는지
    @State private var isTogether = false
    @State private var showsText = false

    var body: some View {
        let name = mate?.name ?? ""
        TeamPage(title: tr("우리 팀이 생겼어요!"),
                 subtitle: isHost ? tr("\(name) 님과 한 팀이 됐어요.\n첫 약속은 초대한 내가 정해요.")
                                  : tr("\(name) 님과 한 팀이 됐어요.\n첫 약속은 초대한 \(name) 님이 정해요."),
                 showsText: showsText) {
            GeometryReader { proxy in
                let frames = Letters.frames(count: 3, weights: isTogether ? [1.5, 0.85, 1.5] : [0.75, 2.6, 0.75], axis: .vertical, size: proxy.size, gap: VibePageMetrics.gap)
                ZStack(alignment: .topLeading) {
                    PersonTile(name: me.name, photo: me.photo)
                        .frame(width: frames[0].width, height: frames[0].height)
                        .rise(0.1, distance: 92)
                    Letters(word: poster("우리팀"), axis: .horizontal)
                        .frame(width: frames[1].width, height: frames[1].height)
                        .offset(y: frames[1].minY)
                    PersonTile(name: name, photo: mate?.photo)
                        .frame(width: frames[2].width, height: frames[2].height)
                        .rise(0.7, distance: 92)
                        .offset(y: frames[2].minY)
                }
            }
            .frame(minHeight: 360, maxHeight: .infinity)
            .accessibilityHidden(true)
        } footer: {
            // 초대받은 팀원은 할 일이 없다: 친구가 약속을 올리기를 기다렸다가 확인한다.
            OnboardingPrimaryButton(title: isHost ? tr("팀 프로필 만들기") : tr("확인"), showsArrow: isHost, action: onNext)
                .opacity(showsText ? 1 : 0)
                .allowsHitTesting(showsText)
                .accessibilityHidden(!showsText)
        }
        .task { await play() }
    }

    @MainActor
    private func play() async {
        // 이미 시작했다가 끊긴 뒤 다시 들어왔으면, 끝난 모습으로 바로 맞춘다(버튼이 숨은 채로 남지 않게).
        guard !isTogether else { showsText = true; return }
        guard !calm else {
            isTogether = true
            showsText = true
            Haptic.success()
            return
        }
        guard (try? await Task.sleep(for: .milliseconds(1_050))) != nil else { return }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.6)
        withAnimation(.timingCurve(0.5, 0, 0.15, 1, duration: 1.5)) { isTogether = true }
        guard (try? await Task.sleep(for: .milliseconds(820))) != nil else { return }
        Haptic.success()
        withAnimation(.easeInOut(duration: 0.7)) { showsText = true }
    }
}
