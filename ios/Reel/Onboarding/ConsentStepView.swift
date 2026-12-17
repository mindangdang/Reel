import SwiftUI

// 마지막 확인. 필수 항목에 모두 동의해야 Reel을 시작한다 (2026-12-18 사용자 요청).

struct ConsentStepView: View {
    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var model
    @State private var agreed: Set<LegalDocument> = []
    @State private var reading: LegalDocument?
    @State private var isSaving = false
    @State private var warning: String?

    private var isReady: Bool { LegalDocument.required.isSubset(of: agreed) }

    var body: some View {
        OnboardingPage(
            title: tr("마지막! 이것만 확인해요"),
            subtitle: warning ?? tr("필수 항목에 모두 동의하면 시작할 수 있어요."),
            isWarning: warning != nil,
            progress: OnboardingStep.consent.progress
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

                ForEach(LegalDocument.allCases) { document in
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
                title: tr("시작하기"),
                isBusy: isSaving,
                isReady: isReady,
                onNotReady: { warning = tr("필수 항목에 모두 동의해 주세요.") },
                demo: [("저장 실패", { start(fails: true) })]
            ) { start(fails: false) }
        }
        .onboardingBackHidden(isSaving)
        .sheet(item: $reading) { LegalSheet(document: $0) }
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

    private func start(fails: Bool) {
        guard !isSaving else { return }
        Task {
            isSaving = true
            warning = nil
            try? await Task.sleep(for: .seconds(1.0))
            isSaving = false
            if fails {
                Haptic.warning()
                warning = tr("저장하지 못했어요. 연결을 확인하고 다시 눌러 주세요.")
            } else {
                Haptic.success()
                model.acceptsMarketing = agreed.contains(.marketing)
                model.finish(into: store)
            }
        }
    }
}
