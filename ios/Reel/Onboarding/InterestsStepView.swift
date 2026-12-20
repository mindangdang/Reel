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
            // 고르는 순간에는 또렷하게 한 번, 빼는 순간에는 가볍게 울린다.
            if isSelected { Haptic.light() } else { UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.85) }
            // 색이 더하기 자리에서부터 번져 나가며 차고, 체크가 그려지고, 칩이 한 번 살짝 부풀었다 가라앉는다 (`InterestChipLabel`).
            if isSelected { model.interests.remove(entry.id) } else { model.interests.insert(entry.id) }
        } label: {
            InterestChipLabel(label: entry.label, people: entry.people, isSelected: isSelected)
        }
        .buttonStyle(TapStyle(scale: 0.95, hasHaptic: false, bounce: 0.15))
        .accessibilityLabel(entry.people.map { tr("\(entry.label), \($0)명이 좋아해요") } ?? entry.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 관심사 칩의 모습. 고르는 순간의 효과를 여기서 낸다 (2026-12-20 밤 사용자 요청: 항목 고를 때 이펙트가 좀 더 들어가면 좋겠다).
///   1. 강조색이 왼쪽 더하기 자리에서부터 물처럼 번져 나가며 칩을 채운다.
///   2. 더하기가 돌아 들어가고, 그 자리에 체크가 펜으로 긋듯 그려진다.
///   3. 칩이 한 번 살짝 부풀었다 가라앉고, 빛 한 줄기가 칩 위를 지나간다.
/// 뺄 때는 색이 같은 자리로 조용히 걷힌다. 폭죽·반짝이·튀는 움직임은 쓰지 않는다 (2026-12-20 사용자 결정).
private struct InterestChipLabel: View {
    let label: String
    let people: Int?
    let isSelected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 색이 번진 정도 (0…1)
    @State private var fill: CGFloat = 0
    @State private var drawn: CGFloat = 0
    @State private var swells = false
    /// 지나가는 빛의 자리 (0: 왼쪽 바깥, 1: 오른쪽 바깥)
    @State private var sheen: CGFloat = 0
    @State private var shines = false

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Image(systemName: "plus")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(ReelBrand.accent)
                    .rotationEffect(.degrees(isSelected ? 90 : 0))
                    .scaleEffect(isSelected ? 0.4 : 1)
                    .opacity(isSelected ? 0 : 1)
                CheckShape()
                    .trim(from: 0, to: drawn)
                    .stroke(.white, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                    .frame(width: 12, height: 10.5)
            }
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
        .background {
            GeometryReader { proxy in
                let reach = proxy.size.width * 2 + 20
                ZStack {
                    Color.primary.opacity(0.09)
                    // 더하기 자리(왼쪽에서 22pt)를 가운데로 커지는 원. 다 커지면 칩 전체를 덮는다.
                    Circle()
                        .fill(ReelBrand.accent)
                        .frame(width: reach, height: reach)
                        .scaleEffect(max(fill, 0.001))
                        .position(x: 22, y: proxy.size.height / 2)
                    if shines {
                        LinearGradient(colors: [.white.opacity(0), .white.opacity(0.3), .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                            .frame(width: 46)
                            .rotationEffect(.degrees(18))
                            .position(x: -40 + (proxy.size.width + 80) * sheen, y: proxy.size.height / 2)
                            .blendMode(.plusLighter)
                    }
                }
            }
            .clipShape(Capsule())
        }
        .contentShape(Capsule())
        .scaleEffect(swells ? 1.05 : 1)
        .animation(reduceMotion ? nil : .snappy(duration: 0.22, extraBounce: 0), value: isSelected)
        .onAppear {
            // 이미 골라 둔 칩은 처음부터 찬 채로 보인다.
            fill = isSelected ? 1 : 0
            drawn = isSelected ? 1 : 0
        }
        .onChange(of: isSelected) { _, picked in
            if reduceMotion {
                fill = picked ? 1 : 0
                drawn = picked ? 1 : 0
                return
            }
            if picked {
                withAnimation(.easeOut(duration: 0.36)) { fill = 1 }
                withAnimation(.easeOut(duration: 0.26).delay(0.12)) { drawn = 1 }
                withAnimation(.easeOut(duration: 0.14)) { swells = true }
                withAnimation(.smooth(duration: 0.36).delay(0.14)) { swells = false }
                sheen = 0
                shines = true
                withAnimation(.easeInOut(duration: 0.55).delay(0.16)) { sheen = 1 }
            } else {
                shines = false
                withAnimation(.easeOut(duration: 0.14)) { drawn = 0 }
                withAnimation(.easeInOut(duration: 0.26)) { fill = 0 }
            }
        }
    }
}
