import SwiftUI

/// 만나기로 한 팀. 매칭된 팀은 켜자마자 채팅방이 열리고, 거기서 뒤로 나오면 이 화면이다: 상대 팀의 카드와 언제 어디서 만나는지, 채팅방으로 가는 단추.
/// 찾는 화면처럼 아래 탭 막대와 위쪽 단추들이 함께 있어서, 여기서 새 팀을 만들거나 다른 팀으로 옮긴다 (2026-12-22).
/// 상대 팀이 나가서 방이 닫혔으면 대화를 다시 보는 것보다 다음 팀을 만나는 일이 먼저다 (2026-12-23 디자인 검토: 큰 단추가 닫힌 방으로만 데려가서 막다른 길이었다).
struct MeetingView: View {
    let room: MeetRoom
    /// 팀은 이미 끝났고 이 방만 남았다. 정리하면 이 자리도 끝난다.
    let isLast: Bool
    let onEnter: () -> Void
    let onClose: () -> Void

    private var isClosed: Bool { room.closed != nil }

    var body: some View {
        TeamCardPage(title: isClosed ? tr("상대 팀이 나가서 방이 닫혔어요") : room.shortStatus, team: room.other,
                     caption: isClosed ? room.isMeetingDone ? "" : tr("맡긴 10,000원의 환불은 확인을 거쳐 진행돼요.") : room.plan.whenText + "\n" + room.plan.whereText,
                     isOver: isClosed) {
            if isClosed {
                OnboardingPrimaryButton(title: isLast ? tr("방 닫기") : tr("다음 팀 만나기"), showsArrow: false, action: onClose)
                WaitAction(symbol: "", title: tr("대화 다시 보기"), action: onEnter)
            } else {
                OnboardingPrimaryButton(title: tr("채팅방 열기"), showsArrow: false, action: onEnter)
            }
        }
        // 방 밖에 있는 동안에도 뭐 할지 정해진 것과 도착한 사람을 받아 온다. 방 화면과 함께 떠 있지 않으니 두 번 붙지 않는다.
        .modifier(RoomPlanSync(room: room))
    }
}
