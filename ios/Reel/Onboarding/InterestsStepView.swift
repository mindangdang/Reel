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
    /// 서비스는 앱이 켜져 있는 동안 바뀌지 않아서 한 번만 만든다.
    private static func sections(_ service: OnboardingService) -> [Section] {
        if let cached { return cached }
        let made = InterestCategory.all.map { category in
            let items = category.items.map { Entry(id: $0, label: InterestCategory.label(for: $0), people: service.interestPeople(for: $0)) }
            // 사람 수를 모르면 목록에 적힌 순서 그대로 둔다.
            return Section(category: category, items: items.contains { $0.people != nil } ? items.sorted { ($0.people ?? 0) > ($1.people ?? 0) } : items)
        }
        cached = made
        return made
    }
    private var sections: [Section] { Self.sections(model.service) }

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
                    Text(tr("숫자는 같은 걸 좋아하는 사람 수예요."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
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
                .background(.regularMaterial, in: Capsule())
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
            ChipFlowLayout(spacing: 8, alignment: .leading) {
                ForEach(items) { chip($0) }
            }
        }
    }

    private func chip(_ entry: Entry) -> some View {
        let isSelected = model.interests.contains(entry.id)
        return Button {
            Haptic.select()
            withAnimation(.rState) {
                if isSelected { model.interests.remove(entry.id) } else { model.interests.insert(entry.id) }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isSelected ? "checkmark" : "plus")
                    .font(.footnote.weight(.bold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 14)
                    .foregroundStyle(isSelected ? .white : ReelBrand.accent)
                Text(entry.label).font(.body.weight(.medium))
                if let people = entry.people {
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
            .background(isSelected ? AnyShapeStyle(ReelBrand.accent) : AnyShapeStyle(.primary.opacity(0.09)), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(TapStyle(scale: 0.93, hasHaptic: false))
        .accessibilityLabel(entry.people.map { tr("\(entry.label), \($0)명이 좋아해요") } ?? entry.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
