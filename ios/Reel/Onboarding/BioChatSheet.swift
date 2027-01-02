import SwiftUI

// 질문에 답하면 자기소개 한 줄을 지어 주는 창 (2026-12-20, 민준님 저장소 이슈 29 "대화하며 프로필 생성"의 화면 시안).
// 뭐라고 쓸지 막막한 사람이 질문 세 개에 짧게 답하면, 서버의 AI가 답을 묶어 소개 문장을 제안한다.
// 제안이 마음에 들면 그대로 쓰고, 아니면 다시 만들거나 닫고 직접 적는다. 문장을 짓는 일은 MeetService.draftBio가 맡는다.

struct BioChatSheet: View {
    /// 소개 글자 수 한도
    let limit: Int
    /// 고른 소개를 돌려준다.
    let onUse: (String) -> Void
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.vibe) private var vibe
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var answers: [String] = []
    @State private var text = ""
    @State private var draft: String?
    @State private var isBusy = false
    @State private var warning: String?
    @FocusState private var isFocused: Bool

    private static var questions: [String] {
        [tr("요즘 가장 빠져 있는 건 뭐예요?"), tr("쉬는 날엔 주로 뭘 해요?"), tr("친구들은 나를 어떤 사람이라고 해요?")]
    }
    private let answerLimit = 30

    private var isAsking: Bool { answers.count < Self.questions.count }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(Self.questions.enumerated()), id: \.offset) { index, question in
                            if index <= answers.count {
                                bubble(question, isMine: false)
                                if index < answers.count { bubble(answers[index], isMine: true) }
                            }
                        }
                        if isBusy {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(tr("소개를 만들고 있어요")).font(.subheadline)
                            }
                            .padding(.top, 4)
                        }
                        if let draft {
                            bubble(tr("이렇게 적어 볼까요?"), isMine: false)
                            Text(draft)
                                .font(.system(.title3, design: .rounded, weight: .bold))  // 둥근 글꼴 허용: 소개 문장은 소개 화면의 큰 입력칸과 같게
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(18)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(vibe?.sheet.well ?? ReelBrand.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                                .transition(.opacity.combined(with: .scale(scale: 0.96)))
                        }
                        if let warning { OnboardingCaption(text: warning, isWarning: true) }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(20)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: answers.count) { scroll(proxy) }
                .onChange(of: draft) { scroll(proxy) }
                .onChange(of: isBusy) { scroll(proxy) }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { bottom }
            .navigationTitle(tr("소개 만들기"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { VibeBarButton(tr("닫기")) { dismiss() } }
            }
            .background { Ground(tone: vibe?.sheet ?? .blue).ignoresSafeArea() }
        }
        .modifier(VibeSheet())
        .task {
            try? await Task.sleep(for: .milliseconds(450))
            isFocused = true
        }
    }

    @ViewBuilder private var bottom: some View {
        if isAsking {
            HStack(spacing: 8) {
                TextField("", text: $text, prompt: Text(tr("짧게 답해 주세요")).foregroundStyle(.white.opacity(0.78)))
                    .accessibilityLabel(tr("짧게 답해 주세요"))
                    .focused($isFocused)
                    .tint(.white)
                    .submitLabel(.send)
                    .onSubmit(answer)
                    .onChange(of: text) { _, new in if new.count > answerLimit { text = String(new.prefix(answerLimit)) } }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .onboardingGlass(in: Capsule())
                Button(action: answer) {
                    Image(systemName: "arrow.up")
                        .font(.body.weight(.bold))
                        .foregroundStyle(vibe?.sheet.deep ?? .white)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                        .onboardingGlass(in: Circle(), selected: true, isFaded: text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .buttonStyle(TapStyle())
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel(tr("보내기"))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        } else if let draft {
            VStack(spacing: 10) {
                OnboardingPrimaryButton(title: tr("이대로 쓰기"), isWide: true) {
                    onUse(String(draft.prefix(limit)))
                    dismiss()
                }
                Button(action: make) { OnboardingSecondaryLabel(title: tr("다시 만들기"), isWide: true) }
                    .onboardingSecondaryButton()
                    .disabled(isBusy)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
        } else if !isBusy {
            Button(action: make) { OnboardingSecondaryLabel(title: tr("다시 만들기"), isWide: true) }
                .onboardingSecondaryButton()
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
        }
    }

    private func bubble(_ text: String, isMine: Bool) -> some View {
        Text(text)
            .font(.body)
            .foregroundStyle(isMine ? vibe?.sheet.deep ?? .white : .white)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(isMine ? vibe?.sheet.ink ?? ReelBrand.accent : vibe?.sheet.well ?? .gray, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
            .transition(reduceMotion ? AnyTransition.opacity : .opacity.combined(with: .offset(y: 8)))
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        withAnimation(.smooth(duration: 0.3)) { proxy.scrollTo("end", anchor: .bottom) }
    }

    private func answer() {
        let mine = text.trimmingCharacters(in: .whitespaces)
        guard !mine.isEmpty, isAsking else { return }
        Haptic.select()
        text = ""
        withAnimation(.smooth(duration: 0.3)) { answers.append(mine) }
        if isAsking {
            // 답을 보내도 자판이 내려가지 않게 한다. (자판의 보내기는 입력칸을 한 번 끄므로 그 뒤에 다시 켠다)
            Task { isFocused = true }
        } else {
            isFocused = false
            make()
        }
    }

    /// 답을 모아 소개를 지어 달라고 한다.
    private func make() {
        guard !isBusy else { return }
        isBusy = true
        warning = nil
        withAnimation(.rState) { draft = nil }
        Task {
            do {
                let made = try await store.meet.draftBio(answers: answers)
                isBusy = false
                Haptic.success()
                withAnimation(.spring(duration: 0.45, bounce: 0.25)) { draft = made }
            } catch {
                isBusy = false
                Haptic.warning()
                warning = error.meetMessage(tr("만들지 못했어요. 다시 눌러 주세요."))
            }
        }
    }
}
