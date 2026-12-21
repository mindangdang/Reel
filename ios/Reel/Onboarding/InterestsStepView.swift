import SwiftUI

// A09 관심사. 분야별로 많이 늘어놓고, 검색하고, 항목마다 같은 걸 좋아하는 사람 수를 보여 준다. 3개 이상 골라야 넘어간다.
// 사람 수는 model.service가 알려 준다(시연 서비스의 숫자는 만든 값). 모르면 숫자를 숨긴다.
// 목록은 InterestCatalog.swift, 이름 번역은 Interests.xcstrings에 있다.

struct InterestsStepView: View {
    @Environment(OnboardingModel.self) private var model
    @State private var query = ""

    static let minimum = 3

    private struct Section: Identifiable {
        let category: InterestCategory
        let items: [Entry]
        var id: String { category.id }
    }
    private struct Entry: Identifiable {
        let id: String
        let label: String
        let people: Int?
    }

    private static var cached: [Section]?
    private static var cachedWithoutCounts: [Section]?
    /// 서비스는 앱이 켜져 있는 동안 바뀌지 않아서 한 번만 만든다.
    private static func sections(_ service: OnboardingService, withoutCounts: Bool) -> [Section] {
        if let cached = withoutCounts ? cachedWithoutCounts : cached { return cached }
        let made = InterestCategory.all.map { category in
            let items = category.items.map { Entry(id: $0, label: InterestCategory.label(for: $0), people: withoutCounts ? nil : service.interestPeople(for: $0)) }
            // 사람 수를 모르면 목록에 적힌 순서 그대로 둔다.
            return Section(category: category, items: items.contains { $0.people != nil } ? items.sorted { ($0.people ?? 0) > ($1.people ?? 0) } : items)
        }
        if withoutCounts { cachedWithoutCounts = made } else { cached = made }
        return made
    }
    private var sections: [Section] { Self.sections(model.service, withoutCounts: model.serverDriven) }

    private var word: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// 친 글자에 맞는 관심사. 이름이 그 글자로 시작하는 것, 그다음 많이 고른 것부터 보여 준다. 이름은 다르지만 가까운 것은 따로 모은다.
    private func suggestions() -> (found: [Entry], related: [Entry]) {
        var ranked: [(entry: Entry, rank: InterestSearch.Rank)] = []
        for section in sections {
            let isWholeCategory = InterestSearch.matchesCategory(section.category.label, query: word)
            for entry in section.items {
                let rank = InterestSearch.rank(id: entry.id, label: entry.label, query: word)
                if let rank = rank ?? (isWholeCategory ? .related : nil) { ranked.append((entry, rank)) }
            }
        }
        ranked.sort { $0.rank == $1.rank ? ($0.entry.people ?? 0) > ($1.entry.people ?? 0) : $0.rank < $1.rank }
        return (ranked.filter { $0.rank < .related }.map(\.entry), ranked.filter { $0.rank == .related }.map(\.entry))
    }

    private var isReady: Bool { model.interests.count >= Self.minimum }

    var body: some View {
        let suggestions = suggestions()
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 30) {
                if word.isEmpty {
                    if !model.serverDriven {
                        Text(tr("숫자는 같은 걸 좋아하는 사람 수예요."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(sections) { group($0.category.label, $0.category.symbol, $0.items) }
                } else {
                    if !suggestions.found.isEmpty { group(tr("찾는 게 이건가요?"), "magnifyingglass", suggestions.found) }
                    if !suggestions.related.isEmpty { group(tr("이런 것도 좋아할 것 같아요"), "sparkles", suggestions.related) }
                }
            }
            .frame(maxWidth: 640)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.immediately)
        .onboardingTopFade()
        .overlay { if !word.isEmpty, suggestions.found.isEmpty, suggestions.related.isEmpty { ContentUnavailableView.search(text: word) } }
        .background(ReelBrand.background.ignoresSafeArea())
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(tr("관심사 검색")))
        .autocorrectionDisabled()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .principal) { OnboardingTitle(text: tr("좋아하는 걸 골라요")).lineLimit(1) } }
        .onboardingBottomBar {
            Text(isReady ? tr("\(model.interests.count)개 골랐어요") : tr("3개 이상 골라 주세요 (\(model.interests.count)/3)"))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .onboardingGlass(in: Capsule())
                .animation(.rState, value: model.interests.count)
            OnboardingPrimaryButton(title: tr("다음"), isReady: isReady) { model.advance(from: .interests) }
            OnboardingProgressBar(progress: model.progress(.interests))
        }
    }

    private func group(_ title: String, _ symbol: String, _ items: [Entry]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            // 유리 칩은 한 묶음 안에서 그린다(시스템이 함께 처리해 가볍다). 칩끼리 붙어 녹아들지는 않을 만큼만 묶는다.
            GlassGroup(spacing: 2) {
                ChipFlowLayout(spacing: 8, alignment: .leading) {
                    ForEach(items) { chip($0) }
                }
            }
        }
    }

    private func chip(_ entry: Entry) -> some View {
        let isSelected = model.interests.contains(entry.id)
        return Button {
            // 고르는 순간에는 또렷하게 한 번, 빼는 순간에는 가볍게 울린다.
            if isSelected { Haptic.light() } else { UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.85) }
            // 유리에 강조색이 스며들고 더하기가 체크로 바뀐다 (`InterestChipLabel`).
            withAnimation(.smooth(duration: 0.32)) {
                if isSelected { model.interests.remove(entry.id) } else { model.interests.insert(entry.id) }
            }
        } label: {
            InterestChipLabel(label: entry.label, people: entry.people, isSelected: isSelected)
        }
        .buttonStyle(ChipPressStyle())
        .accessibilityLabel(entry.people.map { tr("\(entry.label), \($0)명이 좋아해요") } ?? entry.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("foundation-interest-" + entry.id)
    }
}

/// 관심사 칩. 리퀴드 글래스 그대로 쓴다 (2026-12-20 밤 사용자: "애니메이션이 너무 구림, 디자인도 리퀴드 글래스 가지고 가자 그냥").
/// 직접 만든 효과(색이 번지는 원, 지나가는 빛, 부풀기)는 모두 뺐다. 움직임은 시스템이 주는 것만 쓴다:
///   - 누르는 동안: 유리가 손가락에 반응한다(`interactive`).
///   - 고르면: 유리에 강조색이 스며들고, 더하기가 체크로 바뀐다(SF Symbols의 바꾸기 전환).
private struct InterestChipLabel: View {
    let label: String
    let people: Int?
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: isSelected ? "checkmark" : "plus")
                .font(.footnote.weight(.bold))
                .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(ReelBrand.accent))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 14)
            Text(label).font(.body.weight(.medium))
            if let people {
                Text(people.formatted(.number.notation(.compactName)))
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
            }
        }
        .lineLimit(1)
        .foregroundStyle(isSelected ? .white : .primary)
        .padding(.horizontal, 15)
        .frame(minHeight: 44)
        .contentShape(Capsule())
        .onboardingGlass(in: Capsule(), selected: isSelected)
    }
}

/// 칩의 눌림. iOS 26에서는 유리가 스스로 손가락에 반응하므로 따로 줄이지 않는다. 그 전 버전에서는 살짝만 들어간다(튀지 않게).
private struct ChipPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        if #available(iOS 26.0, *) {
            configuration.label
        } else {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.96 : 1)
                .animation(.spring(duration: 0.3, bounce: 0), value: configuration.isPressed)
        }
    }
}
