import SwiftUI

/// 대화 맨 위. 인스타그램 DM을 처음 열었을 때와 같은 구성이다: 큰 사진, 이름, 회색 글 한 줄, 단추 둘, 아주 작은 안내 글
/// (2026-12-22 사용자가 그 화면을 보내며 "이런식으로 만들어야지").
/// 자리와 크기는 그 화면을 재서 맞춘 값이다(402pt 폭에서 사진 92, 회색 글 15, 안내 글 11). 눈대중으로 바꾸지 말 것.
/// 단추와 회색 글만 같은 날 사용자가 보고 바꿨다(아래 names와 button의 설명).
/// 약속 날짜, 눈에 띄는 할 일 단추, 질문 카드는 여기에 다시 넣지 않는다(같은 날 사용자: "정보가 너무과함", "이거 자체를 그냥 지우고").
struct ChatIntro: View {
    let room: MeetRoom
    let theme: ChatTheme
    let onOpen: (RoomSheet) -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    /// 이름 아래의 회색 글: 두 사람의 이름 한 줄(인스타그램의 아이디 자리).
    /// 나이와 동네를 늘어놓은 "여름 24 · 도토리 25 / 성동구"는 무슨 말인지 애매했다(2026-12-22 사용자: "이 텍스트도 뭔가 좀 애매한").
    /// 별명은 "여름"처럼 낱말일 때가 많아서 "님"을 붙여 사람임을 알린다. 나이는 방 정보와 프로필에, 만나는 동네는 약속에 있다.
    private var names: String {
        let names = room.other.members.map(\.name)
        return names.count == 2 ? tr("\(names[0]) 님과 \(names[1]) 님") : names.joined(separator: ", ")
    }

    var body: some View {
        VStack(spacing: 0) {
            TeamAvatar(room.other, size: 92)
            Text(room.other.name)
                .font(.title3.weight(.bold))
                .foregroundStyle(Color.chatInk)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 10)
            Text(names)
                .font(.subheadline)
                .foregroundStyle(Color.chatQuiet)
                .padding(.top, 4)
            buttons.padding(.top, 14)
            notice
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 10)
        .padding(.top, 29)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
    }

    private var buttons: some View {
        // 아주 큰 글씨에서는 위아래로 쌓는다.
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            if let first = room.other.members.first {
                button(tr("프로필 보기"), opens: .profile(first))
            }
            // 상대 팀이 나간 방에는 약속도 없다.
            if room.closed == nil {
                button(tr("약속 보기"), opens: .plan)
            }
        }
    }

    /// 머리줄·입력창과 같은 흰 알약이다. 대화와 함께 움직이므로 유리 효과는 뺀다. 처음에는 인스타그램처럼 모서리 8의 회색 네모였는데(2026-12-22 사용자: "버튼 raidus좀 더 넣어주고
    /// 뭔가 좀 별로임 감성이"), 바로 아래 말풍선과 같은 회색이라 모서리만 더 둥글리면 말처럼 보였다.
    /// 보이는 높이는 38이고, 눌리는 높이는 위아래 빈 곳까지 44다.
    private func button(_ title: String, opens sheet: RoomSheet) -> some View {
        Button { onOpen(sheet) } label: {
            ZStack {
                // 두 단추의 너비를 긴 글에 맞춰 같게 한다. 그래야 사이가 가운데에 온다.
                Text(tr("프로필 보기")).hidden()
                Text(tr("약속 보기")).hidden()
                Text(title)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Color.chatInk)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
            .frame(minHeight: 38)
            .modifier(ChatGlass(shape: Capsule(), isFloating: false, endLine: 0.09))
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(TapStyle())
    }

    /// 방이 열렸다는 말과 지켜 달라는 말 한마디. 누르면 지킬 것을 보여 준다.
    private var notice: some View {
        var text = AttributedString(tr("\(room.other.name) 팀과 채팅을 시작했어요.\n커뮤니티 가이드라인을 지키며 대화해 주세요.") + " ")
        var link = AttributedString(tr("자세히 알아보기"))
        link.foregroundColor = theme.accent
        text += link
        return Button { onOpen(.guidelines) } label: {
            Text(text)
                .font(.caption2)
                .foregroundStyle(Color.chatQuiet)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(TapStyle(hasHaptic: false))
    }
}
