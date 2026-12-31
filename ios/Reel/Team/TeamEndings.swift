import SwiftUI

// 초대와 팀의 끝맺음 (2026-12-22 사용자 요청: "초대의 끝맺음 화면 만들어 보자").
// 규칙은 민준님 R2 확정 정책(2026-12-21, docs/migration/r2-implementation-handoff.md)을 따른다.
//   · 초대는 7일 동안 열려 있다. 첫 팀이 생겨도 다른 수락자에게 "뽑히지 않았다"고 알리지 않고,
//     초대한 사람이 고르기를 마치거나(마감) 초대를 취소하거나 7일이 지날 때 한 번 알린다(Q1-A).
//   · 팀원 한 명이 나가면 팀은 끝난다. 이미 열린 방·약속·맡긴 크레딧은 그것만으로 사라지지 않는다(Q3).
//   · 차단으로 끝난 팀도 똑같이 "팀을 나갔어요"로 보인다. 차단 사실은 드러내지 않는다(Q5-B).
// 끝난 자리는 막다른 화면이 되지 않게 새 친구 초대로 이어 준다.

/// 이 자리(TeamSlot)가 끝난 까닭
struct TeamEnding: Equatable {
    enum Reason: String {
        /// 받은 초대: 초대한 친구가 팀원 고르기를 마쳤다(나는 뽑히지 않았다).
        case inviteClosed
        /// 받은 초대: 초대한 친구가 초대를 취소했다.
        case inviteCancelled
        /// 받은 초대: 7일 동안 팀이 정해지지 않았다.
        case inviteExpired
        /// 내가 보낸 초대: 7일 동안 팀이 되지 않았다.
        case sentExpired
        /// 팀원이 팀을 나갔다(차단도 같은 모습).
        case teamLeft
        /// 내가 팀을 그만뒀다. 이미 열린 방이 있을 때만 이렇게 남는다: 방이 닫히면 자리를 지운다(R2 Q3).
        case selfLeft
    }

    /// 초대가 열려 있는 날 수 (R2 Q1-A)
    static let inviteDays = 7

    var reason: Reason
    /// 상대 이름. 내가 보낸 초대가 끝났으면 비어 있다.
    var name = ""
    var photo: UIImage?
    var date = Date.now

    var isReceivedInvite: Bool { [.inviteClosed, .inviteCancelled, .inviteExpired].contains(reason) }

    /// 끝맺음 화면의 제목
    var title: String {
        switch reason {
        case .inviteClosed, .inviteCancelled, .inviteExpired: tr("\(name) 님의 초대가 끝났어요")
        case .sentExpired: tr("초대 기간이 끝났어요")
        case .teamLeft: tr("\(name) 님과의 팀이 끝났어요")
        case .selfLeft: tr("팀을 그만뒀어요")
        }
    }

    /// 무슨 일이 있었는지와 다음에 할 일. 차분하게, 탓하지 않는 말로 쓴다.
    var detail: String {
        switch reason {
        case .inviteClosed: tr("\(name) 님이 팀원 고르기를 마쳤어요.") + "\n" + tr("다른 친구와 팀을 만들어 볼까요?")
        case .inviteCancelled: tr("\(name) 님이 초대를 취소했어요.") + "\n" + tr("다른 친구와 팀을 만들어 볼까요?")
        case .inviteExpired: tr("\(Self.inviteDays)일 동안 팀이 정해지지 않아 초대가 끝났어요.") + "\n" + tr("다른 친구와 팀을 만들어 볼까요?")
        case .sentExpired: tr("\(Self.inviteDays)일 동안 팀이 정해지지 않았어요.") + "\n" + tr("다시 초대하면 새 초대가 가요.")
        case .teamLeft: tr("\(name) 님이 팀을 나갔어요.") + "\n" + tr("새 친구와 다시 팀을 만들 수 있어요.")
        case .selfLeft: tr("새 친구와 다시 팀을 만들 수 있어요.")
        }
    }

    /// 주 버튼
    var inviteTitle: String { reason == .sentExpired ? tr("다시 초대하기") : tr("친구 초대하기") }

    /// 왼쪽 위 얼굴의 메뉴와 "나" 화면에서 이 자리를 말하는 한마디
    var rowStatus: String {
        switch reason {
        case .inviteClosed, .inviteCancelled, .inviteExpired: tr("초대가 끝났어요")
        case .sentExpired: tr("초대 기간이 끝났어요")
        case .teamLeft: tr("팀이 끝났어요")
        case .selfLeft: tr("팀을 그만뒀어요")
        }
    }
}

extension InviteEnd {
    /// 받은 초대가 끝난 까닭을 자리의 끝남으로 옮긴다.
    var receivedReason: TeamEnding.Reason {
        switch self {
        case .closed: .inviteClosed
        case .cancelled: .inviteCancelled
        case .expired: .inviteExpired
        }
    }
}

/// 초대나 팀이 끝났을 때 보는 화면. 큰 낱말 아래에 친구의 칸이 있고, 천천히 색이 빠지며 물러난다.
/// 반짝이·고리 같은 장식은 쓰지 않는다. 동작 줄이기를 켜면 처음부터 물러난 모습이다.
struct TeamEndedView: View {
    let ending: TeamEnding
    let me: UIImage?
    /// "확인": 이 자리를 지운다.
    let onClose: () -> Void
    /// 이 자리를 비우고 친구 고르기로 간다.
    let onInvite: () -> Void
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var isApart = false

    var body: some View {
        TeamPage(title: ending.title, subtitle: ending.detail) {
            GeometryReader { proxy in
                let hasFriend = ending.reason != .sentExpired && !ending.name.isEmpty
                let frames = Letters.frames(count: 2, weights: hasFriend ? isApart ? [1, 1.25] : [0.7, 1.7] : [1, 0.001], axis: .vertical, size: proxy.size, gap: VibePageMetrics.gap)
                ZStack(alignment: .topLeading) {
                    Letters(word: poster("다음에"), axis: .horizontal)
                        .frame(width: frames[0].width, height: min(frames[0].height, 360))
                    if hasFriend {
                        PersonTile(name: ending.name, photo: ending.photo)
                            .saturation(isApart ? 0 : 1)
                            .opacity(isApart ? 0.45 : 1)
                            .frame(width: frames[1].width, height: frames[1].height)
                            .rise(0.6, distance: 92)
                            .offset(y: frames[1].minY)
                    }
                }
            }
            .frame(minHeight: 300, maxHeight: .infinity)
            .accessibilityHidden(true)
        } footer: {
            OnboardingButtonPair {
                Button(action: onClose) { OnboardingSecondaryLabel(title: tr("확인")) }
                    .onboardingSecondaryButton()
                OnboardingPrimaryButton(title: ending.inviteTitle, showsArrow: false, action: onInvite)
            }
        }
        .onAppear {
            guard !isApart else { return }
            withAnimation(calm ? nil : .timingCurve(0.45, 0, 0.2, 1, duration: 1.8).delay(0.9)) { isApart = true }
        }
    }
}
