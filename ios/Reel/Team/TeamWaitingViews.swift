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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = Date.now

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

    private var subtitle: String {
        let first = friends.first
        guard !friends.isEmpty else { return tr("친구 한 명만 초대하면 바로 시작돼요.") }
        // 기다리는 동안 앱을 켜 둘 필요가 없다는 것을 알려 준다 (2026-12-19 사용자 요청).
        if allDeclined { return friends.count > 1 ? tr("초대한 친구들이 이번엔 함께하기 어렵대요.") : tr("\(first?.name ?? "") 님이 이번엔 함께하기 어렵대요.") }
        guard !accepted.isEmpty else {
            // 초대는 7일 동안 열려 있다(2026-12-21 민준님 R2 Q1-A). 그 뒤에는 "초대 기간이 끝났어요" 화면이 된다.
            return (didResend ? tr("초대를 다시 보냈어요.") : tr("수락하면 알림으로 알려 드릴게요.")) + "\n"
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
        guard let news else { return rest }
        return tr("\(news) 님이 수락했어요!") + "\n" + rest
    }

    var body: some View {
        // 친구를 초대했으면 안내 글을 얼굴 바로 아래에 직접 둔다 (그 아래로 "기다리는 동안"이 이어진다).
        TeamPage(title: title, subtitle: friends.isEmpty ? subtitle : "", warning: friends.isEmpty ? warning : nil) {
            if friends.isEmpty {
                TeamHowItWorks()
            } else {
                VStack(spacing: 26) {
                    seats
                    if friends.count > 1 { choices } else if let only = friends.first { status(of: only) }
                    OnboardingCaption(text: warning ?? subtitle, isWarning: warning != nil)
                    // 아무도 수락하지 않은 동안에는 할 일이 없어 화면이 비어 보인다 (2026-12-19 사용자 지적).
                    // 그동안 볼 것과 할 것을 둔다. 누가 수락하면 팀원을 고르는 데 집중하도록 물러난다.
                    // 따로 애니메이션을 걸지 않는다. 수락을 반영하는 쪽(watchAnswers)이 이미 애니메이션 안에서 값을 바꾸므로,
                    // 이 묶음이 물러나는 것과 위 내용이 자리를 옮기는 것이 친구 자리가 켜지는 것과 같은 박자로 움직인다.
                    if accepted.isEmpty, !allDeclined {
                        meanwhile.transition(.opacity)
                    }
                }
            }
        } footer: {
            if let pick {
                OnboardingPrimaryButton(title: tr("\(pick.name) 님이랑 팀 하기"), showsArrow: false, isBusy: isBusy, action: onConfirm)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            } else if friends.isEmpty || allDeclined, let onInvite {
                OnboardingPrimaryButton(title: tr("친구 초대하기"), action: onInvite)
            } else if !pending.isEmpty, let onResend {
                ResendButton(availableAt: resendAt, isBusy: isResending, action: onResend)
            }
        }
    }

    /// 팀의 두 자리: 나, 그리고 고른 친구. 아직 고르지 않았으면 빈 자리다.
    /// 친구가 한 명뿐이면 그 친구가 처음부터 자리에 있고, 수락하기 전에는 흐리게 숨 쉰다.
    private var seats: some View {
        let seated = pick ?? (friends.count == 1 ? friends.first : nil)
        return TimelineView(.animation(paused: reduceMotion || seated?.hasAccepted != false || seated?.hasDeclined == true)) { context in
            let breath = reduceMotion ? 1 : 0.5 + 0.5 * sin(context.date.timeIntervalSinceReferenceDate * 2.2)
            // 두 얼굴은 겹치지 않는다(사진이 옆 유리 테두리를 덮지 않게). 유리끼리만 가까워 하나로 이어진다.
            GlassGroup(spacing: 30) {
                HStack(spacing: 2) {
                    TeamFace(photo: me, size: 104).padding(7).onboardingGlass(in: Circle()).zIndex(1)
                    Group {
                        if let seated {
                            TeamFace(photo: seated.photo, size: 104)
                                .saturation(seated.hasAccepted ? 1 : 0.2)
                                .opacity(seated.hasAccepted ? 1 : 0.35 + 0.3 * breath)
                                .id(seated.id)
                                .transition(.scale(scale: 0.6).combined(with: .opacity))
                        } else {
                            Image(systemName: "questionmark")
                                .font(.system(size: 34, weight: .bold))
                                .foregroundStyle(.tertiary)
                                .frame(width: 104, height: 104)
                                .transition(.opacity)
                        }
                    }
                    .padding(7)
                    .onboardingGlass(in: Circle())
                }
            }
        }
        // 답장을 기다리는 동안에는 뒤에서 빛이 천천히 흐른다(가만히 멈춰 있는 화면이 되지 않게). 수락하면 가라앉는다.
        .background {
            SearchHalo(start: appeared)
                .opacity(accepted.isEmpty && !allDeclined ? 0.7 : 0)
                .animation(.easeOut(duration: 0.8), value: accepted.isEmpty && !allDeclined)
        }
        .accessibilityHidden(true)
    }

    /// 기다리는 동안 볼 것과 할 것: 내 프로필 카드 보기, 친구 더 초대하기, 그리고 앞으로의 순서.
    private var meanwhile: some View {
        VStack(spacing: 22) {
            ChipFlowLayout(spacing: 6) {
                if let onCard { WaitAction(symbol: "person.crop.rectangle", title: tr("내 프로필 카드 보기"), action: onCard) }
                if let onInvite { WaitAction(symbol: "person.badge.plus", title: tr("친구 더 초대하기"), action: onInvite) }
            }
            TeamHowItWorks(title: tr("이렇게 진행돼요"))
        }
        .frame(maxWidth: 330)
        .padding(.top, 8)
    }

    /// 초대한 친구가 여럿일 때: 수락한 친구는 켜져서 누를 수 있고, 아직인 친구는 흐리다.
    private var choices: some View {
        ChipFlowLayout(spacing: 6) {
            ForEach(friends) { friend in
                FriendChoice(friend: friend, isChosen: friend.id == chosen) { onChoose(friend.id) }
                    .disabled(isBusy)
            }
        }
        .frame(maxWidth: 360)
    }

    private func status(of friend: InvitedFriend) -> some View {
        Text(friend.hasAccepted ? tr("수락했어요") : friend.hasDeclined ? tr("이번엔 어렵대요") : friend.isMember ? tr("Reel 알림으로 보냄") : tr("문자로 보냄"))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(friend.hasAccepted ? AnyShapeStyle(ReelBrand.accent) : AnyShapeStyle(.secondary))
            .contentTransition(.opacity)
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
                OnboardingSecondaryLabel(title: tr("\(Self.clock(left)) 뒤에 다시 보낼 수 있어요"))
                    .monospacedDigit()
                    .opacity(0.5)
                    .accessibilityAddTraits(.updatesFrequently)
            } else {
                Button(action: action) {
                    OnboardingSecondaryLabel(title: tr("초대 다시 보내기"))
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

/// 초대한 친구 한 명. 수락하면 얼굴이 통 하고 켜지고 누를 수 있게 된다.
private struct FriendChoice: View {
    let friend: InvitedFriend
    let isChosen: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                TeamFace(photo: friend.photo, size: 54)
                    .saturation(friend.hasAccepted ? 1 : 0)
                    .opacity(friend.hasAccepted ? 1 : friend.hasDeclined ? 0.2 : 0.4)
                    .padding(5)
                    .onboardingGlass(in: Circle(), selected: isChosen)
                    .overlay(alignment: .bottomTrailing) {
                        if friend.hasAccepted {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 19))
                                .foregroundStyle(.white, ReelBrand.accent)
                                .background(Circle().fill(ReelBrand.background).padding(1))
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .keyframeAnimator(initialValue: CGFloat(1), trigger: friend.hasAccepted && !reduceMotion) { content, scale in
                        content.scaleEffect(scale)
                    } keyframes: { _ in
                        SpringKeyframe(1.22, duration: 0.18, spring: .snappy)
                        SpringKeyframe(1, duration: 0.45, spring: .bouncy)
                    }
                Text(friend.name)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(friend.hasAccepted ? .primary : .secondary)
                    .lineLimit(1)
                Text(friend.hasAccepted ? tr("수락") : friend.hasDeclined ? tr("어렵대요") : tr("기다리는 중"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(friend.hasAccepted ? AnyShapeStyle(ReelBrand.accent) : AnyShapeStyle(.tertiary))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(width: 66)
            .contentShape(Rectangle())
        }
        .buttonStyle(TapStyle(scale: 0.92))
        .disabled(!friend.hasAccepted)
        .accessibilityLabel(friend.name + ", " + (friend.hasAccepted ? tr("수락") : friend.hasDeclined ? tr("어렵대요") : tr("기다리는 중")))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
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
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.primary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.tertiary)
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
    }
}

/// 초대한 친구가 없을 때 보여 주는 진행 순서 (2026-12-19 사용자 요청: "아무것도 없으니까 뭐가 어떻게 진행되는 건지 모르겠어").
/// 지금 할 차례인 첫 단계만 강조색이다.
private struct TeamHowItWorks: View {
    /// 목록 위에 작게 붙는 제목. 비어 있으면 붙이지 않는다.
    var title = ""

    private var steps: [(title: String, detail: String)] {
        [
            (tr("친구 초대"), tr("친구 한 명과 둘이서 한 팀이 돼요.")),
            (tr("약속 올리기"), tr("되는 날, 하고 싶은 것, 장소를 골라요.")),
            (tr("상대 팀 만나기"), tr("잘 맞는 팀을 찾으면 알려 드려요."))
        ]
    }

    /// 단계 번호 동그라미의 지름. 큰 글자 설정에서는 함께 커진다.
    @ScaledMetric(relativeTo: .caption2) private var dot: CGFloat = 20

    /// 작은 번호와 가는 선으로 이은 세로 목록 (2026-12-20 밤 사용자: "더 심플하게 정돈, 특히 숫자가 너무 큼").
    /// 지금 단계(1)만 강조색으로 채우고, 나머지는 옅게 둔다. 유리·큰 동그라미는 쓰지 않는다.
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !title.isEmpty {
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    let isNow = index == 0, isLast = index == steps.count - 1
                    HStack(alignment: .top, spacing: 12) {
                        Text(verbatim: "\(index + 1)")
                            .font(.caption2.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(isNow ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                            .frame(width: dot, height: dot)
                            .background(isNow ? AnyShapeStyle(ReelBrand.accent) : AnyShapeStyle(Color.primary.opacity(0.1)), in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(step.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(isNow ? .primary : .secondary)
                            Text(step.detail)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.top, 1)
                        .padding(.bottom, isLast ? 0 : 16)
                    }
                    // 다음 번호까지 잇는 가는 선. 이 줄의 높이만큼만 그린다.
                    .background(alignment: .topLeading) {
                        if !isLast {
                            Capsule()
                                .fill(Color.primary.opacity(0.12))
                                .frame(width: 1.5)
                                .padding(.top, dot + 4)
                                .padding(.bottom, 4)
                                .padding(.leading, dot / 2 - 0.75)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .frame(maxWidth: 300, alignment: .leading)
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
            TeamFace(photo: inviter?.photo, size: 132).padding(8).onboardingGlass(in: Circle())
        } footer: {
            OnboardingButtonPair {
                // 거절은 되돌릴 수 없다(다시 함께하려면 새 초대가 필요하다, 민준님 R2 Q2-B). 그래서 "다음에"가 아니라 "거절하기"로 쓰고 한 번 묻는다.
                // 지금 답하지 않으려면 왼쪽 위 홈 단추로 나가면 된다.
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var asksWithdraw = false

    var body: some View {
        let name = inviter?.name ?? ""
        TeamPage(title: tr("\(name) 님에게 수락을 알렸어요"),
                 subtitle: tr("\(name) 님이 팀을 정하면 알림으로 알려 드릴게요.") + "\n" + tr("\(TeamEnding.inviteDays)일 안에 정해지지 않으면 초대가 끝나요."),
                 warning: warning) {
            TimelineView(.animation(paused: reduceMotion)) { context in
                let breath = reduceMotion ? 1 : 0.5 + 0.5 * sin(context.date.timeIntervalSinceReferenceDate * 2.2)
                // 두 얼굴은 겹치지 않는다(2026-12-20 사용자 규칙). 유리 둘이 바짝 붙어 하나로 이어져 보인다.
                GlassGroup(spacing: 24) {
                    HStack(spacing: 2) {
                        TeamFace(photo: inviter?.photo, size: 104).padding(7).onboardingGlass(in: Circle())
                        TeamFace(photo: me, size: 104).opacity(0.45 + 0.4 * breath).padding(7).onboardingGlass(in: Circle())
                    }
                }
            }
            .accessibilityHidden(true)
        } footer: {
            // 눈에 띄는 단추는 두지 않는다: 기다리는 화면이라 할 일은 없고, 마음이 바뀐 사람만 찾아 누르면 된다.
            if let onWithdraw {
                Button { asksWithdraw = true } label: {
                    // 서버 답을 기다리는 동안에는 글자 대신 도는 표시를 둔다(멈춘 것처럼 보이지 않게). 자리 크기는 그대로다.
                    Text(tr("수락 취소하기"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .opacity(isBusy ? 0 : 1)
                        .overlay { if isBusy { ProgressView() } }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TapStyle())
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

// MARK: - 호스트가 약속을 정하는 중

/// 초대받은 팀원이 되는 날을 고른 뒤 보는 화면. 호스트(초대한 친구)가 팀 이름·할 것·장소를 정해 올리면 찾는 화면으로 넘어간다.
/// 규칙(2026-12-20 사용자 결정): 초대를 보낸 사람이 호스트이고 첫 결정권을 가진다. 올린 뒤에는 팀원도 고칠 수 있다.
struct HostPlanningView: View {
    let me: UIImage?
    let mate: User?
    /// 내가 고른 되는 날 수
    let days: Int
    let warning: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let name = mate?.name ?? ""
        TeamPage(title: tr("\(name) 님이 약속을 정하고 있어요"),
                 subtitle: tr("첫 약속은 초대한 \(name) 님이 정해요.\n올라오면 크레딧 \(MeetPlan.deposit)을 맡기고 팀을 찾기 시작해요."), warning: warning) {
            VStack(spacing: 22) {
                TimelineView(.animation(paused: reduceMotion)) { context in
                    let breath = reduceMotion ? 1 : 0.5 + 0.5 * sin(context.date.timeIntervalSinceReferenceDate * 2.2)
                    GlassGroup(spacing: 24) {
                        HStack(spacing: -14) {
                            TeamFace(photo: mate?.photo, size: 104).padding(7).onboardingGlass(in: Circle()).zIndex(1)
                            TeamFace(photo: me, size: 104).opacity(0.45 + 0.4 * breath).padding(7).onboardingGlass(in: Circle())
                        }
                    }
                }
                .accessibilityHidden(true)
                if days > 0 {
                    Text(tr("내가 되는 날 \(days)일을 보냈어요."))
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
        } footer: {
            EmptyView()
        }
    }
}

// MARK: - 우리 팀이 생겼어요

/// "우리 팀이 생겼어요!" 화면. 떨어져 있던 두 얼굴이 서로를 끌어당기듯 한 바퀴 돌며 가까워지고,
/// 맞닿는 순간 유리가 물방울처럼 하나로 이어진다. 그 자리에 파란 빛이 번지고 둘레에서 작은 빛들이 조용히 반짝인다.
/// (2026-12-19 사용자 요청으로 두 번 바꿈: 처음엔 움직임을 더 넣었고, 양쪽에서 굴러와 부딪히는 모양은 다시 바꿨다.)
struct TeamCreatedView: View {
    let me: UIImage?
    let mate: User?
    /// 내가 호스트(초대를 보낸 쪽)인지. 첫 약속을 누가 정하는지 이 화면에서 한 번 알려 준다.
    var isHost = true
    let onNext: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 돌기 시작한 때. nil이면 아직 보이지 않는다.
    @State private var start: Date?
    @State private var isTogether = false
    @State private var pulse = 0
    @State private var glows = false
    @State private var showsText = false

    private let size: CGFloat = 118
    /// 두 얼굴이 자리 잡았을 때 가운데에서 떨어진 거리
    private let rest: CGFloat = 57
    private static let orbitTime = 1.4

    var body: some View {
        let name = mate?.name ?? ""
        TeamPage(title: tr("우리 팀이 생겼어요!"),
                 subtitle: isHost ? tr("\(name) 님과 한 팀이 됐어요.\n첫 약속은 초대한 내가 정해요.")
                                  : tr("\(name) 님과 한 팀이 됐어요.\n첫 약속은 초대한 \(name) 님이 정해요."),
                 showsText: showsText) {
            ZStack {
                // 하나가 된 자리에서 번지는 빛
                Circle()
                    .fill(ReelBrand.glow)
                    .frame(width: 190, height: 190)
                    .blur(radius: 54)
                    .scaleEffect(isTogether ? (glows ? 1.12 : 0.92) : 0.3)
                    .opacity(isTogether ? (glows ? 0.24 : 0.15) : 0)
                // 도는 동안에만 매 장면 다시 그린다.
                TimelineView(.animation(paused: start == nil || isTogether)) { context in
                    pair(at: progress(at: context.date))
                }
                .keyframeAnimator(initialValue: CGFloat(1), trigger: pulse) { content, scale in
                    content.scaleEffect(scale)
                } keyframes: { _ in
                    CubicKeyframe(1.07, duration: 0.18)
                    SpringKeyframe(1, duration: 0.6, spring: .smooth)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 210)
            .accessibilityHidden(true)
        } footer: {
            OnboardingPrimaryButton(title: tr("팀 프로필 만들기"), action: onNext)
                .opacity(showsText ? 1 : 0)
                .allowsHitTesting(showsText)
                .accessibilityHidden(!showsText)
        }
        .task { await play() }
    }

    /// 0이면 멀리 떨어져 보이지 않고, 1이면 나란히 자리 잡았다.
    private func progress(at date: Date) -> Double {
        if isTogether { return 1 }
        guard let start else { return 0 }
        return min(max(date.timeIntervalSince(start) / Self.orbitTime, 0), 1)
    }

    /// 두 얼굴이 가운데를 사이에 두고 마주 본 채 한 바퀴 남짓 돌면서 가까워진다. 처음엔 빠르고 끝으로 갈수록 느려진다.
    /// 살짝 눕힌 원을 따라 돌아서, 앞으로 온 얼굴은 커지고 뒤로 간 얼굴은 작아진다.
    private func pair(at progress: Double) -> some View {
        let eased = 1 - pow(1 - progress, 2.3)
        let left = 1 - eased
        let angle = 2 * Double.pi * 1.1 * left
        let radius = rest + 108 * left
        let x = radius * cos(angle)
        let y = radius * sin(angle) * 0.4
        // 양수면 친구 얼굴이 앞에 있다.
        let depth = sin(angle) * left
        // 거의 다 모였을 때는 앞뒤를 바꾸지 않는다. (마지막에 순서가 바뀌면 유리가 사라졌다 다시 생긴다.)
        let isFront = depth > 0.02
        let appear = min(progress / 0.16, 1)
        return GlassGroup(spacing: 30) {
            // 유리 묶음 안의 유리에 크기 효과(scaleEffect)를 걸면 크기는 그대로이고 위치만 밀린다.
            // 녹화로 잼(2026-12-22): 도는 내내 얼굴 너비가 352화소 그대로였다(설계는 337~387화소로 앞뒤 깊이).
            // 그래서 앞뒤 깊이는 얼굴 크기 자체를 바꿔서 낸다. 묶음 바깥에 거는 크기 효과(나타날 때·하나가 될 때)는 제대로 된다.
            ZStack {
                face(me, scale: 1 - 0.16 * depth)
                    .offset(x: -x, y: -y)
                    .zIndex(isFront ? 0 : 1)
                face(mate?.photo, scale: 1 + 0.16 * depth)
                    .offset(x: x, y: y)
                    .zIndex(isFront ? 1 : 0)
            }
        }
        .scaleEffect(0.72 + 0.28 * appear)
        .opacity(appear)
    }

    /// `scale`은 앞뒤 깊이. 사진과 유리 테두리를 함께 키우고 줄인다.
    private func face(_ photo: UIImage?, scale: CGFloat) -> some View {
        TeamFace(photo: photo, size: size * scale)
            .padding(8 * scale)
            .onboardingGlass(in: Circle())
    }

    @MainActor
    private func play() async {
        // 이미 시작했다가 끊긴 뒤 다시 들어왔으면, 끝난 모습으로 바로 맞춘다(버튼이 숨은 채로 남지 않게).
        guard start == nil, !isTogether else {
            isTogether = true
            showsText = true
            return
        }
        if reduceMotion {
            isTogether = true
            showsText = true
            Haptic.success()
            return
        }
        guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
        start = .now
        // 도는 동안 가볍게 두 번, 가까워질수록 조금 세게.
        guard (try? await Task.sleep(for: .milliseconds(360))) != nil else { return }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.45)
        guard (try? await Task.sleep(for: .milliseconds(400))) != nil else { return }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.7)
        // 끝으로 갈수록 느려지므로, 거의 다 모였을 때(80%) 기다리지 않고 바로 하나가 된다. 남은 거리는 부드럽게 이어진다.
        guard (try? await Task.sleep(for: .milliseconds(Int(Self.orbitTime * 800) - 760))) != nil else { return }
        // 하나가 된다
        UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.9)
        withAnimation(.smooth(duration: 0.7)) { isTogether = true }
        pulse += 1
        guard (try? await Task.sleep(for: .milliseconds(320))) != nil else { return }
        withAnimation(.spring(duration: 0.6, bounce: 0.15)) { showsText = true }
        Haptic.success()
        withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) { glows = true }
    }
}
