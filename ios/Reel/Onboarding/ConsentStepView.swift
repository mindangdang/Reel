import SwiftUI

// 가입의 첫 화면. 전화번호·얼굴 사진·위치·연락처를 받기 전에 먼저 알리고, 필수 항목에 모두 동의해야 다음으로 간다 (2026-12-18 결정).
// 동의 기록을 서버에 남기는 일과 약관 전문은 아직 없다. 가입을 저장할 때 함께 보낸다.
// 새 느낌: 위에 "약관동의" 네 글자, 그 아래에 네 항목이 짝을 이룬다. 동의한 칸은 밝게 차고 짝인 글자가 또렷해진다.

struct ConsentStepView: View {
    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var model
    @Environment(\.vibe) private var vibe
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var agreed: Set<LegalDocument> = []
    @State private var reading: LegalDocument?
    @State private var warning: String?
    @State private var confirmsExit = false
    /// 방금 눌러서 부풀어 있는 줄
    @State private var swollen: LegalDocument?

    private var documents: [LegalDocument] { LegalDocument.consents }
    private var isReady: Bool { LegalDocument.required.isSubset(of: agreed) }
    private var hasAll: Bool { agreed.count == documents.count }

    var body: some View {
        VibePage(
            title: tr("먼저 약관을 확인해요"),
            caption: warning ?? tr("전화번호, 얼굴 사진, 위치, 연락처는\n동의한 뒤에만 받아요."),
            isWarning: warning != nil,
            primary: VibeButton(title: tr("다음"), isReady: isReady, onNotReady: { warning = tr("필수 항목에 모두 동의해 주세요.") }) { start() },
            progress: OnboardingStep.consentProgress,
            back: VibeBack(symbol: "xmark", label: tr("가입 그만두기"), action: {
                // 적은 것이 있으면 한 번 묻는다.
                if model.phone.isEmpty { store.phase = .welcome } else { confirmsExit = true }
            }, swipes: false)
        ) {
            VStack(spacing: VibePageMetrics.gap + 5) {
                // 네 글자가 네 항목과 짝이다. 동의할 때마다 그 글자가 또렷해지고, 누른 칸이 부드럽게 부푼다.
                Letters(word: poster("약관동의"), axis: .horizontal, weights: weights, isClear: documents.map { agreed.contains($0) })
                    .frame(height: 112)
                GeometryReader { proxy in
                    let frames = Letters.frames(count: documents.count, weights: weights, axis: .vertical, size: proxy.size, gap: VibePageMetrics.gap)
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(documents.enumerated()), id: \.element) { index, document in
                            row(document)
                                .frame(width: frames[index].width, height: frames[index].height)
                                .rise(0.3 + 0.6 * Double(frames[index].midY / max(proxy.size.height, 1)), distance: 92)
                                .offset(y: frames[index].minY)
                        }
                    }
                }
                // 글자를 아주 크게 쓰면 줄이 높아지고, 넘치는 만큼 화면을 밀어 본다.
                .frame(minHeight: typeSize.isAccessibilitySize ? 450 : 290, maxHeight: .infinity)
                all.rise(1)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
        .sheet(item: $reading) { LegalSheet(document: $0) }
        .confirmationDialog(tr("여기서 그만둘까요?"), isPresented: $confirmsExit, titleVisibility: .visible) {
            Button(tr("그만두기"), role: .destructive) { store.phase = .welcome }
            Button(tr("계속할래요"), role: .cancel) {}
        }
        .onAppear {
            // 이미 동의하고 돌아온 경우(또는 확인용 건너뛰기)에는 표시를 맞춘다.
            if model.hasConsented, agreed.isEmpty {
                agreed = LegalDocument.required.union(model.acceptsMarketing ? [.marketing] : [])
            }
        }
        .onChange(of: isReady) { _, ready in if !ready { model.hasConsented = false } }
    }

    private var weights: [CGFloat] { documents.map { $0 == swollen ? 1.5 : 1 } }

    private func row(_ document: LegalDocument) -> some View {
        let isOn = agreed.contains(document), tone = vibe ?? .violet
        return VibeTile(fill: isOn ? tone.ink : tone.well) {
            HStack(spacing: 0) {
                Button { toggle(document) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                            .font(.title2.weight(.semibold))
                            .contentTransition(.symbolEffect(.replace))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(document.title).font(.headline)
                            Text(document.isRequired ? tr("필수") : tr("선택")).font(.subheadline.weight(.medium))
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
                Button { reading = document } label: {
                    Image(systemName: "chevron.right")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 52)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("\(document.title) 내용 보기"))
            }
            .foregroundStyle(isOn ? tone.deep : .white)
        }
    }

    private var all: some View {
        Button { toggleAll() } label: {
            HStack(spacing: 10) {
                Image(systemName: hasAll ? "checkmark.circle.fill" : "circle").font(.title3.weight(.semibold)).contentTransition(.symbolEffect(.replace))
                Text(tr("모두 동의해요")).font(.headline)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Capsule())
            .modifier(ClearGlass(shape: Capsule()))
        }
        .buttonStyle(TapStyle(bounce: 0))
        .accessibilityAddTraits(hasAll ? .isSelected : [])
    }

    private func toggle(_ document: LegalDocument) {
        Haptic.select()
        warning = nil
        withAnimation(.smooth(duration: 0.5)) {
            if agreed.remove(document) == nil { agreed.insert(document) }
            swollen = document
        }
        settle(document)
    }

    /// 부푼 줄은 곧 제 크기로 돌아온다.
    private func settle(_ document: LegalDocument) {
        Task {
            try? await Task.sleep(for: .seconds(0.34))
            guard swollen == document else { return }
            withAnimation(.smooth(duration: 0.8)) { swollen = nil }
        }
    }

    private func toggleAll() {
        Haptic.select()
        warning = nil
        let turnsOn = !hasAll
        // 위에서 아래로 한 줄씩 물결처럼 찬다.
        Task {
            for document in documents {
                withAnimation(.smooth(duration: 0.55)) { if turnsOn { agreed.insert(document) } else { agreed.remove(document) } }
                try? await Task.sleep(for: .milliseconds(70))
            }
        }
    }

    private func start() {
        guard isReady else { return }
        Haptic.success()
        warning = nil
        model.acceptsMarketing = agreed.contains(.marketing)
        model.hasConsented = true
        model.advance(from: nil)
    }
}
