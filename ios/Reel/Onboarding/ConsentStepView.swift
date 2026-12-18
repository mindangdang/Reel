import SwiftUI

// 가입의 첫 화면. 전화번호·얼굴 사진·위치·연락처를 받기 전에 먼저 알리고, 필수 항목에 모두 동의해야 다음으로 간다 (2026-12-18 결정).
// 동의 기록을 서버에 남기는 일과 약관 전문은 아직 없다. 가입을 저장할 때 함께 보낸다.

struct ConsentStepView: View {
    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var model
    @State private var agreed: Set<LegalDocument> = []
    @State private var reading: LegalDocument?
    @State private var warning: String?
    @State private var confirmsExit = false
    @State private var saving = false

    private var isReady: Bool { LegalDocument.required.isSubset(of: agreed) }

    var body: some View {
        OnboardingPage(
            title: tr("먼저 약관을 확인해요"),
            subtitle: warning ?? tr("전화번호, 얼굴 사진, 위치, 연락처는\n동의한 뒤에만 받아요."),
            isWarning: warning != nil,
            progress: OnboardingStep.consentProgress
        ) {
            VStack(spacing: 10) {
                Button {
                    toggleAll()
                } label: {
                    row(isOn: agreed.count == LegalDocument.allCases.count) { Text(tr("모두 동의해요")).font(.headline) }
                        .frame(minHeight: 60)
                        .padding(.horizontal, 18)
                        .contentShape(Capsule())
                        .onboardingGlass(in: Capsule())
                }
                .buttonStyle(TapStyle(scale: 0.97))
                .accessibilityAddTraits(agreed.count == LegalDocument.allCases.count ? .isSelected : [])

                ForEach(model.live == nil ? LegalDocument.allCases : LegalDocument.allCases.filter { $0 != .marketing }) { document in
                    HStack(spacing: 0) {
                        Button { toggle(document) } label: {
                            row(isOn: agreed.contains(document)) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(document.title).font(.body.weight(.medium))
                                    Text(document.isRequired ? tr("필수") : tr("선택"))
                                        .font(.footnote)
                                        .foregroundStyle(document.isRequired ? AnyShapeStyle(ReelBrand.accent) : AnyShapeStyle(.secondary))
                                }
                            }
                            .frame(minHeight: 58)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(agreed.contains(document) ? .isSelected : [])
                        Button { reading = document } label: {
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 44, height: 58)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(tr("\(document.title) 내용 보기"))
                    }
                    .padding(.leading, 18)
                }
            }
        } footer: {
            OnboardingPrimaryButton(
                title: tr("다음"),
                isBusy: saving,
                isReady: isReady,
                onNotReady: { warning = tr("필수 항목에 모두 동의해 주세요.") }
            ) { start() }
        }
        .sheet(item: $reading) { LegalSheet(document: $0) }
        // 첫 화면이라 뒤로 가기 대신 그만두기가 있다. 적은 것이 있으면 한 번 묻는다.
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(tr("가입 그만두기"), systemImage: "xmark") {
                    if model.phone.isEmpty { exit() } else { confirmsExit = true }
                }
                .confirmationDialog(tr("여기서 그만둘까요?"), isPresented: $confirmsExit, titleVisibility: .visible) {
                    Button(tr("그만두기"), role: .destructive) { exit() }
                    Button(tr("계속할래요"), role: .cancel) {}
                }
            }
        }
        .onAppear {
            // 이미 동의하고 돌아온 경우(또는 확인용 건너뛰기)에는 표시를 맞춘다.
            if model.hasConsented, agreed.isEmpty {
                agreed = LegalDocument.required.union(model.acceptsMarketing ? [.marketing] : [])
            }
        }
        .onChange(of: isReady) { _, ready in if !ready { model.hasConsented = false } }
    }

    private func exit() {
        Task {
            do { try await model.live?.signOut() }
            catch { store.problem = error.localizedDescription }
            model.begin(with:.apple)
            store.phase = .welcome
        }
    }

    private func row<Content: View>(isOn: Bool, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 14) {
            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                .font(.title2)
                .foregroundStyle(isOn ? AnyShapeStyle(ReelBrand.accent) : AnyShapeStyle(.tertiary))
                .contentTransition(.symbolEffect(.replace))
            content()
            Spacer(minLength: 0)
        }
    }

    private func toggle(_ document: LegalDocument) {
        Haptic.select()
        warning = nil
        withAnimation(.rState) { if agreed.remove(document) == nil { agreed.insert(document) } }
    }

    private func toggleAll() {
        Haptic.select()
        warning = nil
        withAnimation(.rState) { agreed = agreed.count == LegalDocument.allCases.count ? [] : Set(LegalDocument.allCases) }
    }

    private func start() {
        guard isReady else { return }
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await model.saveConsent()
                Haptic.success()
                warning = nil
                model.acceptsMarketing = model.live == nil && agreed.contains(.marketing)
                model.hasConsented = true
                if let state = model.live?.progress { model.applyServerState(state,into:store) }
                else { model.advance(from: nil) }
            } catch { warning = error.localizedDescription }
        }
    }
}
