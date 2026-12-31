import SwiftUI

/// 방 아래의 입력창. 애플 메시지 앱의 입력창과 같은 구성이다(2026-12-22 사용자: 메시지 앱의 입력창에 동그라미를 치고 "입력창은 저런식으로 해줘").
/// 왼쪽에 동그란 더하기(사진 찍기 · 사진 보내기 · 약속 · 오늘의 일상 · 테마), 오른쪽에 글칸, 글칸 안 끝에 음성 메시지.
/// 글을 적으면 음성 자리에 보내기가 나온다. 녹음하는 동안에는 더하기가 "녹음 지우기"로, 글칸이 소리 물결로 바뀐다.
/// 자리와 크기는 그 화면과 시뮬레이터의 메시지 앱을 재서 맞춘 값이다(402pt 너비에서 더하기 40, 사이 12, 글칸 높이 40, 글 시작 15.8,
/// 보내기 38×28). 눈대중으로 바꾸지 말 것.
struct ChatComposer: View {
    enum Action { case send(String), camera, photos, record, sendVoice, dropVoice, plan, moments, theme }

    @Bindable var draft: ChatDraft
    var isTyping: FocusState<Bool>.Binding
    let theme: ChatTheme
    let recorder: VoiceRecorder
    let act: (Action) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isIdle = recorder.phase == .idle
        HStack(alignment: .bottom, spacing: 12) {
            ZStack {
                if isIdle { addMenu.transition(.opacity) } else { dropButton.transition(.opacity) }
            }
            ZStack(alignment: .bottom) {
                if isIdle { writing.transition(.opacity) } else { VoiceBar(recorder: recorder, theme: theme, act: act).transition(.opacity) }
            }
            .frame(minHeight: 40)
            .modifier(ChatGlass(shape: RoundedRectangle(cornerRadius: 20, style: .continuous), isInteractive: false, endLine: 0.09))
        }
        .animation(.smooth(duration: 0.2), value: isIdle)
    }

    // MARK: 왼쪽의 동그란 단추

    private var addMenu: some View {
        Menu {
            Section {
                Button { act(.camera) } label: { Label(tr("사진 찍기"), systemImage: "camera") }
                Button { act(.photos) } label: { Label(tr("사진 보내기"), systemImage: "photo") }
            }
            Section {
                Button { act(.plan) } label: { Label(tr("약속"), systemImage: "calendar") }
                Button { act(.moments) } label: { Label(tr("오늘의 일상"), systemImage: "photo.on.rectangle.angled") }
                Button { act(.theme) } label: { Label(tr("테마"), systemImage: "paintpalette") }
            }
        } label: { SideIcon(symbol: "plus").dynamicTypeSize(...DynamicTypeSize.xxLarge) }
            .menuOrder(.fixed)
            // 누르는 곳은 48로 넓히고 자리는 40만 차지한다.
            .padding(-4)
            .accessibilityLabel(tr("추가"))
            .accessibilityShowsLargeContentViewer { Label(tr("추가"), systemImage: "plus") }
    }

    private var dropButton: some View {
        Button { act(.dropVoice) } label: { SideIcon(symbol: "xmark").dynamicTypeSize(...DynamicTypeSize.xxLarge) }
            .buttonStyle(TapStyle())
            .padding(-4)
            .accessibilityLabel(tr("녹음 지우기"))
            .accessibilityShowsLargeContentViewer { Label(tr("녹음 지우기"), systemImage: "xmark") }
    }

    // MARK: 글칸

    private var writing: some View {
        let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(alignment: .bottom, spacing: 0) {
            TextField(tr("메시지"), text: $draft.text, prompt: Text(tr("메시지")).foregroundStyle(Color.chatQuiet), axis: .vertical)
                .font(.body)
                .foregroundStyle(Color.chatInk)
                .lineLimit(1...5)
                .focused(isTyping)
                .tint(theme.accent)
                .padding(.leading, 15.8)
                .padding(.top, 10.8)
                .padding(.bottom, 7.2)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                // 글 위아래와 앞의 빈 곳을 눌러도 적기 시작한다(글자 줄 높이만 눌렸다).
                .background {
                    Color.clear.contentShape(Rectangle()).onTapGesture { isTyping.wrappedValue = true }.accessibilityHidden(true)
                }
            if text.isEmpty {
                voiceButton.transition(.opacity)
            } else {
                sendButton(text).transition(reduceMotion ? AnyTransition.opacity : .scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.2), value: text.isEmpty)
    }

    private var voiceButton: some View {
        Button { act(.record) } label: {
            ChatIcon(.voice)
                .foregroundStyle(Color.chatQuiet)
                .frame(width: 43, height: 40)
                .modifier(TallTap())
        }
        .buttonStyle(TapStyle())
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityLabel(tr("음성 메시지"))
        .accessibilityShowsLargeContentViewer { Label(tr("음성 메시지"), systemImage: "waveform") }
    }

    private func sendButton(_ text: String) -> some View {
        Button { act(.send(text)) } label: { SendIcon(theme: theme) }
            .buttonStyle(TapStyle())
            .accessibilityLabel(tr("보내기"))
    }
}

/// 적고 있는 글. 방 화면의 상태로 두면 글자를 칠 때마다 대화 전체를 다시 그려서, 입력창만 읽게 따로 둔다.
@MainActor
@Observable
final class ChatDraft { var text = "" }

/// 왼쪽 동그라미: 유리 위에 가는 그림 하나. 글자 크기 한도는 부르는 쪽에서 건다(안에서 걸면 `size`가 그 한도를 모르고 커진다).
private struct SideIcon: View {
    let symbol: String
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 19

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size))
            .foregroundStyle(Color.chatInk)
            .frame(width: 40, height: 40)
            .modifier(ChatGlass(shape: Circle(), endLine: 0.09))
            .padding(4)
            .contentShape(Circle())
    }
}

/// 보내기 단추의 그림: 테마 색 알약에 위쪽 화살표
private struct SendIcon: View {
    let theme: ChatTheme

    var body: some View {
        Image(systemName: "arrow.up")
            .font(.body.weight(.semibold))
            .foregroundStyle(theme.onColor)
            .frame(width: 38, height: 28)
            .background(theme.gradient, in: Capsule())
            .padding(.leading, 4)
            .padding(.trailing, 6)
            .frame(height: 40)
            .modifier(TallTap())
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// 글칸 안의 단추는 높이 40이지만 누르는 곳은 위아래·앞으로 넓혀 44를 넘긴다. 자리는 그대로다.
private struct TallTap: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(.vertical, 4).padding(.leading, 4).contentShape(Rectangle()).padding(.vertical, -4).padding(.leading, -4)
    }
}

/// 녹음하는 동안의 글칸: 소리 물결, 지난 시간, 보내기. 1분이 되거나 전화가 오면 멈추고, 보낼지 지울지 기다린다.
private struct VoiceBar: View {
    let recorder: VoiceRecorder
    let theme: ChatTheme
    let act: (ChatComposer.Action) -> Void

    var body: some View {
        HStack(spacing: 8) {
            VoiceBars(levels: recorder.levels)
                .foregroundStyle(theme.accent)
                .frame(height: 22)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            Text(ChatVoice.time(recorder.seconds.rounded(.down)))
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundStyle(Color.chatInk)
                .accessibilityLabel(recorder.phase == .recording ? tr("녹음 중") : tr("음성 메시지"))
                .accessibilityValue(ChatVoice.time(recorder.seconds.rounded(.down)))
            Button { act(.sendVoice) } label: { SendIcon(theme: theme) }
                .buttonStyle(TapStyle())
                .disabled(!recorder.isLongEnough)
                .opacity(recorder.isLongEnough ? 1 : 0.4)
                .accessibilityLabel(tr("보내기"))
        }
        .padding(.leading, 16)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}
