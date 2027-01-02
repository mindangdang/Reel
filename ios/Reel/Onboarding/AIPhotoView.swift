import SwiftUI
import CoreImage

// AI 프로필 사진 (2026-12-18 사용자 요청). 화면만 먼저 만든 것이고, 사진 만들기와 얼굴 비교는 model.service.makeAIPhotos가 맡는다(시연 서비스는 색과 구도만 바꾼 예시를 돌려준다).
// 지키는 약속 네 가지:
// 1. 얼굴은 손대지 않는다. 배경, 조명, 구도, 옷차림 분위기만 바꾼다.
// 2. 결과를 원본과 나란히 보여 주고 사용자가 고른다. 마음에 안 들면 원본을 그대로 쓴다.
// 3. 가입 때 찍은 본인 확인 사진과 비교해서 너무 달라진 결과는 버린다 (서버가 할 일. 화면은 몇 장을 뺐는지만 알린다).
// 4. AI로 만든 사진을 고르면 프로필 사진에 "AI로 생성된 프로필" 표시가 붙는다.

struct AIPhotoView: View {
    /// 본인 확인에 쓴 원본
    let original: UIImage
    /// 고른 사진. 원본을 그대로 쓰면 nil.
    let onPick: (UIImage?) -> Void

    private enum Phase { case intro, making, results }

    @Environment(OnboardingModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.vibe) private var vibe
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: Phase = .intro
    @State private var problem: String?
    @State private var results: [UIImage] = []
    @State private var dropped = 0
    /// 고른 결과의 순서. nil이면 원본.
    @State private var selected: Int?
    @State private var isComparing = false
    @State private var pulse = false
    @State private var isLow = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    OnboardingTitle(text: title)
                    if let problem, phase == .intro {
                        OnboardingCaption(text: problem, isWarning: true)
                    }
                    switch phase {
                    case .intro: intro
                    case .making: making
                    case .results: picker
                    }
                }
                .frame(maxWidth: 480)
                .padding(.horizontal, VibePageMetrics.edge)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
                .modifier(SlimsBars(isSlim: $isLow))
            }
            .scrollBounceBehavior(.basedOnSize)
            .background { Ground(tone: vibe ?? .blue).ignoresSafeArea() }
            .onboardingBottomBar { footer.environment(\.isSlim, isLow) }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(tr("닫기"))
                }
            }
        }
        .interactiveDismissDisabled(phase == .making)
    }

    private var title: String {
        switch phase {
        case .intro: tr("AI로 프로필 사진을\n만들어 볼까요?")
        case .making: isComparing ? tr("본인 확인 사진과\n비교하고 있어요") : tr("사진을 만들고 있어요")
        case .results: tr("마음에 드는 사진을 골라요")
        }
    }

    // MARK: 안내

    private var intro: some View {
        VStack(spacing: 18) {
            VStack(spacing: VibePageMetrics.gap) {
                VibePhoto(image: original).frame(height: 236).rise(0.3, distance: 92)
                Letters(word: "AI" + poster("사진"), axis: .horizontal, isStill: true).frame(height: 88)
            }
            VStack(alignment: .leading, spacing: 14) {
                promise("face.smiling", tr("얼굴은 그대로 둬요"))
                promise("photo.on.rectangle.angled", tr("배경, 조명, 구도, 옷차림 분위기만 바꿔요"))
                promise("checkmark.circle.fill", tr("사진에 AI로 만들었다는 표시가 붙어요"))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
            .background((vibe ?? .blue).well, in: RoundedRectangle(cornerRadius: VibePageMetrics.corner, style: .continuous))
        }
    }

    private func promise(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(vibe?.ink ?? ReelBrand.accent)
                .frame(width: 26)
                .accessibilityHidden(true)
            Text(text).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: 만드는 중

    private var making: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: VibePageMetrics.gap), GridItem(.flexible(), spacing: VibePageMetrics.gap)], spacing: VibePageMetrics.gap) {
            ForEach(0..<4, id: \.self) { index in
                RoundedRectangle(cornerRadius: VibePageMetrics.corner, style: .continuous)
                    .fill(.white.opacity(pulse ? 0.26 : 0.1))
                    .aspectRatio(3.0 / 4, contentMode: .fit)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.9).repeatForever().delay(Double(index) * 0.15), value: pulse)
            }
        }
        .onAppear { pulse = true }
        .accessibilityHidden(true)
    }

    // MARK: 고르기

    private var picker: some View {
        VStack(spacing: 18) {
            // 원본과 나란히
            HStack(spacing: VibePageMetrics.gap) {
                tile(original, label: tr("원본"))
                tile(selected.map { results[$0] } ?? original, label: selected == nil ? tr("원본") : "AI")
                    .id(selected)
                    .transition(.opacity)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    thumb(original, index: nil, name: tr("원본"))
                    ForEach(results.indices, id: \.self) { thumb(results[$0], index: $0, name: "AI \($0 + 1)") }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 4)
            }
            .scrollIndicators(.hidden)
            if dropped > 0 {
                Text(tr("\(dropped)장은 얼굴이 달라 보여서 뺐어요."))
                    .font(.footnote)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private func thumb(_ image: UIImage, index: Int?, name: String) -> some View {
        let isSelected = selected == index
        return Button {
            Haptic.select()
            withAnimation(.rState) { selected = index }
        } label: {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 66, height: 88)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(isSelected ? vibe?.ink ?? ReelBrand.accent : Color.white.opacity(0.18), lineWidth: isSelected ? 3 : 1)
                }
        }
        .buttonStyle(TapStyle(scale: 0.95, hasHaptic: false))
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func tile(_ image: UIImage, label: String?) -> some View {
        Color.clear
            .aspectRatio(0.54, contentMode: .fit)
            .overlay { Image(uiImage: image).resizable().scaledToFill() }
            .clipShape(RoundedRectangle(cornerRadius: VibePageMetrics.corner, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                if let label {
                    Text(label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.black.opacity(0.5), in: Capsule())
                        .padding(10)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(label ?? tr("원본"))
    }

    // MARK: 버튼

    @ViewBuilder private var footer: some View {
        switch phase {
        case .intro:
            OnboardingButtonPair {
                Button {
                    onPick(nil)  // 앞서 AI 사진을 골랐더라도 원본으로 되돌린다
                    dismiss()
                } label: { OnboardingSecondaryLabel(title: tr("원본 그대로 쓸게요")) }
                    .onboardingSecondaryButton()
                OnboardingPrimaryButton(title: tr("만들어 보기"), showsArrow: false, action: make)
            }
        case .making:
            OnboardingPrimaryButton(title: tr("만들어 보기"), showsArrow: false, isBusy: true) {}
        case .results:
            OnboardingButtonPair {
                Button { make() } label: { OnboardingSecondaryLabel(title: tr("다시 만들기")) }
                    .onboardingSecondaryButton()
                OnboardingPrimaryButton(title: selected == nil ? tr("원본 그대로 쓸게요") : tr("이 사진으로 할게요"), showsArrow: false) {
                    Haptic.success()
                    onPick(selected.map { results[$0] })
                    dismiss()
                }
            }
        }
    }

    private func make() {
        guard phase != .making else { return }
        Task {
            problem = nil
            withAnimation(.rState) { phase = .making; isComparing = false }
            // 조금 지나면 "본인 확인 사진과 비교하고 있어요"로 바꿔 보여 준다.
            let comparing = Task {
                try? await Task.sleep(for: .seconds(1.6))
                if !Task.isCancelled { withAnimation(.rState) { isComparing = true } }
            }
            defer { comparing.cancel() }
            do {
                let outcome = try await model.service.makeAIPhotos(from: original)
                results = outcome.kept
                dropped = outcome.dropped
                selected = results.isEmpty ? nil : 0
                Haptic.success()
                withAnimation(.rState) { phase = .results }
            } catch {
                Haptic.warning()
                problem = error.onboardingFailure == .notConnected ? OnboardingFailure.notConnected.message : tr("사진을 만들지 못했어요. 다시 눌러 주세요.")
                withAnimation(.rState) { phase = .intro }
            }
        }
    }
}
