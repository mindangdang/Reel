import SwiftUI

/// 만나기로 한 팀: 상대 팀의 두 사람과 언제 어디서 만나는지.
/// 채팅방은 만나기 6시간 전에 열린다. 그 전에는 언제 열리는지 알려 주고, 기다리는 동안 할 수 있는 일을 아래에 둔다: 겹치지 않는 시간에 약속을 더 잡거나,
/// 다른 친구와 팀을 또 만든다 (2027-01-01 사용자: "약속이 잡혔으면 채팅방 열기가 바로 나오는게 아니라 … 6시간 전에 열리는거임", "저 시간대가 아니면 가능하고",
/// "다른 친구랑 팀을 또 만들 수 있음"). 열린 뒤에는 앱을 켜자마자 채팅방이 보이고, 거기서 뒤로 나오면 이 화면이다.
/// 상대 팀이 나가서 방이 닫혔으면 대화를 다시 보는 것보다 다음 팀을 만나는 일이 먼저다 (2026-12-23 디자인 검토: 큰 단추가 닫힌 방으로만 데려가서 막다른 길이었다).
struct MeetingView: View {
    let room: MeetRoom
    /// 팀은 이미 끝났고 이 방만 남았다. 정리하면 이 자리도 끝난다.
    let isLast: Bool
    let onEnter: () -> Void
    let onClose: () -> Void
    /// 같은 팀으로 다른 시간에 약속을 더 잡는다. 더 잡을 수 없으면 nil이다.
    var onMore: (() -> Void)?
    /// 다른 친구와 새 팀을 만든다. 팀이 이미 네 개면 nil이다.
    var onNewTeam: (() -> Void)?
    /// 시연: 만나는 때를 앞당겨 채팅방이 열린 모습을 본다.
    var onSkip: (() -> Void)?
    /// 채팅방이 열리는 때가 되면 바꿔 적어, 화면을 켜 둔 채로도 단추가 바뀐다.
    @State private var now = Date.now

    private var isClosed: Bool { room.closed != nil }
    private var isOpen: Bool { room.isOpen(at: now) }

    var body: some View {
        TeamCardPage(title: isClosed ? tr("상대 팀이 나가서 방이 닫혔어요") : room.shortStatus, team: room.other,
                     caption: isClosed ? room.isMeetingDone ? "" : tr("맡긴 10,000원의 환불은 확인을 거쳐 진행돼요.") : room.plan.whenText + "\n" + room.plan.whereText,
                     status: isClosed || isOpen ? nil : opening, isOver: isClosed, facts: CollageFacts(room.plan)) {
            if isClosed {
                OnboardingPrimaryButton(title: isLast ? tr("방 닫기") : tr("다음 팀 만나기"), showsArrow: false, action: onClose)
                // 채팅방이 열리기 전에 닫혔으면 다시 볼 대화가 없다.
                if !room.messages.isEmpty { WaitAction(symbol: "", title: tr("대화 다시 보기"), action: onEnter) }
            } else if isOpen {
                OnboardingButtonPair {
                    if let onMore { Button(action: onMore) { OnboardingSecondaryLabel(title: tr("약속 더 잡기")) }.onboardingSecondaryButton() }
                    OnboardingPrimaryButton(title: tr("채팅방 열기"), showsArrow: false, action: onEnter)
                }
            } else {
                OnboardingButtonPair {
                    if let onNewTeam { Button(action: onNewTeam) { OnboardingSecondaryLabel(title: tr("새 팀 만들기")) }.onboardingSecondaryButton() }
                    if let onMore { OnboardingPrimaryButton(title: tr("약속 더 잡기"), showsArrow: false, action: onMore) }
                }
                #if DEBUG || REEL_DEMO
                if let onSkip { QuietButton(title: "시연: 채팅방 열리는 때로 넘기기", action: onSkip) }
                #endif
            }
        }
        // 방 밖에 있는 동안에도 뭐 할지 정해진 것과 도착한 사람을 받아 온다. 방 화면과 함께 떠 있지 않으니 두 번 붙지 않는다.
        .modifier(RoomPlanSync(room: room))
        .task(id: room.opensAt) {
            now = .now
            let left = room.opensAt.timeIntervalSinceNow
            guard left > 0, !isClosed, (try? await Task.sleep(for: .seconds(left + 0.2), clock: .continuous)) != nil else { return }
            Haptic.success()
            withAnimation(.smooth(duration: 0.6)) { now = .now }
        }
    }

    /// 언제 채팅방이 열리는지. 까닭(6시간 전)과 시각을 함께 적는다.
    private var opening: String {
        let at = room.opensAt
        if Calendar.current.isDateInToday(at) { return tr("채팅방은 만나기 6시간 전,\n오늘 \(at.clockText)에 열려요.") }
        return tr("채팅방은 만나기 6시간 전,\n\(at.formatted(.inApp.month().day())) \(at.clockText)에 열려요.")
    }
}
