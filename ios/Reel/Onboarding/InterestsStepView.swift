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

    /// 화면 맨 위에 있는 분야. 여기에 따라 바탕색이 초록에서 장미까지 흐른다.
    @State private var top: String?
    @FocusState private var isSearching: Bool

    private var tone: Tone {
        guard word.isEmpty, let index = sections.firstIndex(where: { $0.id == top }) else { return .green }
        let steps = Double(max(sections.count - 1, 1))
        return Tone(160 + 210 * Double(index) / steps, 355 + 95 * Double(index) / steps)
    }

    var body: some View {
        let suggestions = suggestions()
        VibePage(
            title: tr("좋아하는 걸 골라요"),
            caption: isReady ? tr("\(model.interests.count)개 골랐어요") : tr("3개 이상 골라 주세요 (\(model.interests.count)/3)"),
            scrolls: true,
            primary: VibeButton(title: tr("다음"), isReady: isReady) { isSearching = false; model.advance(from: .interests) },
            progress: model.progress(.interests),
            tone: tone
        ) {
            VStack(spacing: 0) {
                search.padding(.horizontal, VibePageMetrics.edge).rise(0.15, distance: 36)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 30) {
                        if word.isEmpty {
                            ForEach(sections) { section in
                                VibeSection(word: Self.bigWord(section.id), label: section.category.label) { chips(section.items) }
                            }
                            if !model.serverDriven {
                                Text(tr("숫자는 같은 걸 좋아하는 사람 수예요.")).font(.footnote.weight(.medium)).frame(maxWidth: .infinity)
                            }
                        } else {
                            if !suggestions.found.isEmpty { found(tr("찾는 게 이건가요?"), suggestions.found) }
                            if !suggestions.related.isEmpty { found(tr("이런 것도 좋아할 것 같아요"), suggestions.related) }
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, VibePageMetrics.edge)
                    .padding(.top, 18)
                    .padding(.bottom, 26)
                }
                .scrollPosition(id: $top, anchor: .top)
                .scrollDismissesKeyboard(.immediately)
                .scrollIndicators(.hidden)
                .modifier(SoftEnds())
                .overlay { if !word.isEmpty, suggestions.found.isEmpty, suggestions.related.isEmpty { ContentUnavailableView.search(text: word) } }
            }
        }
    }

    /// 분야마다의 큰 글자
    private static func bigWord(_ id: String) -> String {
        switch id {
        case "food": poster("맛있는거")
        case "active": poster("몸쓰는거")
        case "out": poster("놀러가기")
        case "art": poster("전시공연")
        case "screen": poster("영화보기")
        case "music": poster("음악듣기")
        case "game": poster("게임한판")
        case "learn": poster("배우는거")
        case "style": poster("꾸미는거")
        case "nature": poster("동물자연")
        case "mind": poster("마음돌봄")
        default: poster("일상수다")
        }
    }

    private var search: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.body.weight(.semibold)).accessibilityHidden(true)
            TextField("", text: $query, prompt: Text(tr("관심사 검색")).foregroundStyle(.white.opacity(0.75)))
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($isSearching)
                .accessibilityLabel(tr("관심사 검색"))
            if !query.isEmpty {
                Button(tr("지우기"), systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 44, height: 44)
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 4)
        .frame(minHeight: 50)
        .contentShape(Capsule())
        .onTapGesture { isSearching = true }
        .onboardingGlass(in: Capsule())
    }

    private func found(_ title: String, _ items: [Entry]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            chips(items)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // 유리 칩은 한 묶음 안에서 그린다(시스템이 함께 처리해 가볍다). 칩끼리 붙어 녹아들지는 않을 만큼만 묶는다.
    private func chips(_ items: [Entry]) -> some View {
        GlassGroup(spacing: 2) {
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
            // 유리에 강조색이 스며들고, 더하기가 사라진 자리에 체크가 그어진다 (`PickMark`).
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
///   - 고르면: 유리에 강조색이 스며들고, 더하기가 사라진 뒤 체크가 한 획으로 그어진다(`PickMark`).
struct InterestChipLabel: View {
    let label: String
    let people: Int?
    let isSelected: Bool
    @Environment(\.vibe) private var vibe

    /// 고른 칩 위의 글자색. 새 느낌에서는 칩이 밝은 색으로 차므로 글자가 짙다.
    private var lit: Color { vibe?.deep ?? .white }

    var body: some View {
        HStack(spacing: vibe == nil ? 7 : 5) {
            PickMark(isOn: isSelected, plus: vibe?.ink ?? ReelBrand.accent, check: lit)
            Text(label).font(.body.weight(.medium))
            if let people {
                Text(people.formatted(.number.notation(.compactName)))
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? AnyShapeStyle(lit.opacity(0.8)) : vibe == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white.opacity(0.85)))
            }
        }
        .lineLimit(1)
        .foregroundStyle(isSelected ? lit : .primary)
        .padding(.horizontal, vibe == nil ? 15 : 12)
        .frame(minHeight: 44)
        .contentShape(Capsule())
        .onboardingGlass(in: Capsule(), selected: isSelected)
    }
}

/// 고르기 전에는 더하기, 고르면 체크. 하나가 다 옅어진 다음에 다른 하나가 나온다. 크기는 바뀌지 않는다.
/// 시스템의 기호 바꾸기는 더하기가 작은 별처럼 오그라들고 체크가 점에서 커지며 튀어나왔다
/// (2026-12-31 사용자: "채택 애니메이션 별로야 저 별 나오는거").
struct PickMark: View {
    let isOn: Bool
    let plus: Color
    let check: Color
    @ScaledMetric(relativeTo: .footnote) private var size = 12.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Image(systemName: "plus")
                .font(.footnote.weight(.bold))
                .foregroundStyle(plus)
                .opacity(isOn ? 0 : 1)
                .animation(isOn ? .easeOut(duration: 0.09) : .easeOut(duration: 0.2).delay(0.11), value: isOn)
            // 짧은 획에서 시작해 이어 긋는다. 0에서 시작하면 둥근 끝 때문에 점 하나가 먼저 찍힌다.
            CheckShape()
                .trim(from: 0, to: isOn || reduceMotion ? 1 : 0.22)
                .stroke(check, style: StrokeStyle(lineWidth: size * 0.19, lineCap: .round, lineJoin: .round))
                .frame(width: size, height: size * 0.86)
                .animation(isOn ? .easeInOut(duration: 0.28).delay(0.08) : .linear(duration: 0.01).delay(0.11), value: isOn)
                .opacity(isOn ? 1 : 0)
                .animation(isOn ? .easeOut(duration: 0.14).delay(0.08) : .easeOut(duration: 0.1), value: isOn)
        }
        .frame(minWidth: size + 2)
        .accessibilityHidden(true)
    }
}

/// 칩의 눌림. iOS 26에서는 유리가 스스로 손가락에 반응하므로 따로 줄이지 않는다. 그 전 버전에서는 살짝만 들어간다(튀지 않게).
struct ChipPressStyle: ButtonStyle {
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
