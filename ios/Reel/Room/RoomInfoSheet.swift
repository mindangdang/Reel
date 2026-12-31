import SwiftUI

/// 방 정보 (2026-12-22). 방 머리줄의 상대 팀 이름(유리 알약)을 누르면 열린다.
/// 인스타그램 DM의 대화 정보처럼 상대 팀 멤버, 우리 팀 프로필, 채팅 테마, 신고·차단·나가기를 한곳에 모았다(예전에는 머리줄 오른쪽 "…" 메뉴).
/// 다른 창(프로필 카드, 신고, 차단)과 나가기는 이 시트가 다 닫힌 뒤에 방 화면이 이어서 연다.
struct RoomInfoSheet: View {
    let room: MeetRoom
    /// 우리 팀의 자리와 내 사진
    let mine: TeamSlot
    let me: UIImage?
    @Binding var theme: ChatTheme
    let onProfile: (MatchPerson) -> Void
    let onTeam: () -> Void
    let onReport: () -> Void
    let onBlock: () -> Void
    let onLeave: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.vibe) private var vibe
    @State private var asksLeave = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 10) {
                        TeamAvatar(room.other, size: 92)
                        if vibe == nil { Text(room.other.name).font(.title3.weight(.bold)) } else { TeamNameWord(name: room.other.name, height: 84) }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .listRowBackground(Color.clear)
                    .accessibilityElement(children: .combine)
                }

                Group {
                Section(tr("멤버")) {
                    ForEach(room.other.members) { person in
                        Button { onProfile(person) } label: {
                            row(TeamFace(photo: person.photo, size: 40), title: person.name, detail: tr("만 \(person.age)세"))
                        }
                        .accessibilityHint(tr("프로필 보기"))
                    }
                }

                // 상대 팀에게 우리가 어떻게 보이는지. 여기서도 팀 사진과 이름을 고칠 수 있다.
                if let team = mine.editableTeam {
                    Section(tr("우리 팀")) {
                        Button(action: onTeam) {
                            row(TeamAvatar(photo: team.photo, faces: [me, mine.inviter?.photo], size: 40), title: team.name, detail: tr("팀 사진과 이름 바꾸기"))
                        }
                    }
                }

                Section {
                    NavigationLink {
                        ChatThemePicker(theme: $theme)
                    } label: {
                        HStack(spacing: 10) {
                            Label(tr("테마"), systemImage: "paintpalette")
                            Spacer(minLength: 8)
                            Text(theme.name).opacity(0.85)
                            Circle().fill(theme.tone.ground).overlay { Circle().fill(theme.tone.ink).padding(6) }.overlay { Circle().strokeBorder(.white.opacity(0.5)) }.frame(width: 24, height: 24).accessibilityHidden(true)
                        }
                    }
                }

                Section {
                    Button(tr("신고하기"), systemImage: "exclamationmark.bubble", action: onReport)
                        .foregroundStyle(.primary)
                    Button(tr("차단하기"), systemImage: "hand.raised", action: onBlock)
                        .foregroundStyle(.primary)
                    // 닫힌 방에서는 나갈 것이 없다. 아래의 "방 닫기"로 정리한다.
                    if room.closed == nil {
                        Button(tr("방 나가기"), systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { asksLeave = true }
                    }
                }
                }
                .listRowBackground(vibe?.row)
            }
            .modifier(VibeList())
            .navigationTitle(tr("방 정보"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { VibeBarButton(tr("완료")) { dismiss() } }
            }
            .alert(tr("방에서 나갈까요?"), isPresented: $asksLeave) {
                Button(tr("나가기"), role: .destructive, action: onLeave)
                Button(tr("취소"), role: .cancel) {}
            } message: {
                // 나가면 약속이 취소되니, 맡긴 1만 원이 어떻게 되는지 미리 알린다. 취소할 약속이 없으면(만남을 마쳤거나 때가 지났으면) 그 말을 뺀다.
                Text(room.cancelNote.map { tr("팀원도 함께 나가고 약속이 취소돼요.") + "\n" + $0 } ?? tr("팀원도 함께 나가고 방이 닫혀요. 되돌릴 수 없어요."))
            }
        }
    }

    /// 얼굴, 이름, 작은 글, 화살표로 된 한 줄
    private func row(_ face: some View, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            face
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                Text(detail).font(.footnote).foregroundStyle(vibe == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white.opacity(0.85)))
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }
}
