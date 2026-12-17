import SwiftUI

// A09 관심사. 분야별로 많이 늘어놓고, 검색하고, 항목마다 같은 걸 좋아하는 사람 수를 보여 준다. 3개 이상 골라야 넘어간다.
// 목록은 InterestCatalog.swift, 이름 번역은 Interests.xcstrings에 있다.

/// 항목마다 몇 명이 골랐는지. 서버가 생기면 여기만 바꾼다. 지금 숫자는 시연용이며 실제 인원이 아니다.
enum InterestStats {
    static func people(for id: String) -> Int {
        let seed = id.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return popular.contains(id) ? 42_000 + Int(seed % 46_000) : 1_200 + Int(seed % 36_000)
    }
    private static let popular: Set<String> = [
        "coffee", "food", "dessert", "run", "gym", "hiking", "travel", "walk", "hangang", "show", "photo", "movie", "kdrama", "binge",
        "music", "concert", "kpop", "game", "escape", "book", "language", "fashion", "perfume", "dog", "cat", "mbti", "deeptalk", "memes"
    ]
}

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
        let people: Int
    }

    private static let sections: [Section] = InterestCategory.all.map { category in
        Section(category: category, items: category.items.map {
            Entry(id: $0, label: InterestCategory.label(for: $0), people: InterestStats.people(for: $0))
        }.sorted { $0.people > $1.people })
    }

    private var word: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var results: [Section] {
        guard !word.isEmpty else { return Self.sections }
        return Self.sections.compactMap { section in
            if section.category.label.localizedStandardContains(word) { return section }
            // id가 영어 낱말이라 한국어 화면에서 "run"을 쳐도 찾는다.
            let items = section.items.filter { $0.label.localizedStandardContains(word) || $0.id.hasPrefix(word.lowercased()) }
            return items.isEmpty ? nil : Section(category: section.category, items: items)
        }
    }

    private var isReady: Bool { model.interests.count >= Self.minimum }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 30) {
                if word.isEmpty {
                    Text(tr("숫자는 같은 걸 좋아하는 사람 수예요."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(results) { section in
                    VStack(alignment: .leading, spacing: 14) {
                        Label(section.category.label, systemImage: section.category.symbol)
                            .font(.headline)
                            .foregroundStyle(.secondary)
                            .accessibilityAddTraits(.isHeader)
                        ChipFlowLayout(spacing: 8, alignment: .leading) {
                            ForEach(section.items) { chip($0) }
                        }
                    }
                }
            }
            .frame(maxWidth: 640)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.immediately)
        .overlay { if results.isEmpty { ContentUnavailableView.search(text: word) } }
        .background(ReelBrand.background.ignoresSafeArea())
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(tr("관심사 검색")))
        .autocorrectionDisabled()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .principal) { OnboardingTitle(text: tr("요즘 뭐에 빠졌어요?")).lineLimit(1) } }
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
            OnboardingProgressBar(progress: OnboardingStep.interests.progress)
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
                Text(entry.people.formatted(.number.notation(.compactName)))
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
            }
            .lineLimit(1)
            .foregroundStyle(isSelected ? .white : .primary)
            .padding(.horizontal, 15)
            .frame(minHeight: 44)
            .background(isSelected ? AnyShapeStyle(ReelBrand.accent) : AnyShapeStyle(.primary.opacity(0.09)), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(TapStyle(scale: 0.93, hasHaptic: false))
        .accessibilityLabel(tr("\(entry.label), \(entry.people)명이 좋아해요"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
