import SwiftUI

// 둘러보기. 한 팀이 화면 한 장을 다 쓰고, 위로 넘기면 다음 팀이 올라온다.
// (2026-12-31 사용자: 사진 두 장·이름·정보 칸·단추를 차례로 쌓은 앞의 화면을 두고 "이 화면 전체도 그냥 너무 마음에 안들어")
//   TeamWall: 위로 넘기는 줄. 넘기는 만큼 화면 색과 사진의 경계가 함께 움직인다.
//   TeamSpread: 한 장. 두 사람의 사진이 화면 끝까지 엇갈려 놓이고, 남은 두 자리에 몇 시인지와 뭐 하는지가 큰 글자로 들어간다.
//               사진을 누르면 그 사람이 화면을 채우며 자기를 소개한다.

struct TeamWall<Page: View>: View {
    let teams: [CandidateTeam]
    /// 지금 보고 있는 팀
    @Binding var shown: String?
    /// 목록에서 팀이 빠진 횟수. 바뀔 때마다 줄을 새로 만든다(사라지던 줄이 그대로 다시 쓰이면 보이는 팀과 답하는 팀이 어긋난다).
    let cuts: Int
    /// 넘긴 정도 (0: 첫 팀, 1: 둘째 팀 …)
    @Binding var page: CGFloat
    /// 끝에 가까워졌다. 다음 묶음을 부를 때다.
    let onNearEnd: @MainActor () async -> Void
    /// 팀과, 화면에서 얼마나 떨어져 있는지(0: 지금 보는 팀, 1: 바로 아래)
    @ViewBuilder let sheet: (CandidateTeam, CGFloat) -> Page
    /// 첫 팀이 자리를 잡았다. 그 뒤로 넘겨서 만나는 팀은 처음부터 다 그려져 있다.
    @State private var isSettled = false

    var body: some View {
        GeometryReader { proxy in
            let cut = cuts
            ScrollViewReader { scroller in
                ScrollView(.vertical) {
                    VStack(spacing: 0) {
                        ForEach(Array(teams.enumerated()), id: \.element.id) { index, team in
                            let away = CGFloat(index) - page
                            Group {
                                // 빠르게 연달아 넘겨도 빈 화면이 보이지 않게, 서서히 띄우지 않고 바로 그린다.
                                if abs(away) < 2.1 { sheet(team, away).transition(.identity) } else { Color.clear.transition(.identity) }
                            }
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .allowsHitTesting(abs(away) < 0.5)
                            .accessibilityHidden(abs(away) >= 0.5)
                            .environment(\.skipsRise, isSettled)
                            .id(team.id)
                            .transition(.identity)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: Binding { shown } set: { if cut == cuts { shown = $0 } })
                .scrollIndicators(.hidden)
                .modifier(PlainEdges())
                .modifier(KeepsPlace())
                .modifier(PageReader(page: Binding { page } set: { if cut == cuts { page = $0 } }, step: proxy.size.height, axis: .vertical))
                .onAppear {
                    page = CGFloat(teams.firstIndex { $0.id == shown } ?? 0)
                    if let shown, shown != teams.first?.id { scroller.scrollTo(shown, anchor: .top) }
                }
                .id(cut)
                .onChange(of: cuts) { page = CGFloat(teams.firstIndex { $0.id == shown } ?? 0) }
                .onChange(of: [shown ?? ""] + teams.map(\.id), initial: true) {
                    // 넘긴 정도를 읽지 못하는 iOS 17에서는 멈춘 자리만 안다.
                    if #unavailable(iOS 18.0), let index = teams.firstIndex(where: { $0.id == shown }) {
                        withAnimation(.smooth(duration: 0.5)) { page = CGFloat(index) }
                    }
                }
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(0.8))
            isSettled = true
        }
        .task(id: teams.map(\.id)) {
            await Glyph.prepare(teams.flatMap { team in
                [team.name] + (team.plan.map { plan in plan.activities.prefix(3).map(\.bigWord) + [plan.bigHour ?? ""] } ?? Array(team.activities.prefix(3)))
            })
        }
        .task(id: [shown ?? ""] + teams.map(\.id)) {
            guard let index = teams.firstIndex(where: { $0.id == shown }), index >= teams.count - 3 else { return }
            await onNearEnd()
        }
    }
}

/// 끝까지 넘긴 순간에 다음 묶음이 이어 붙어도 보던 자리를 지킨다. 그러지 않으면 새로 생긴 끝으로 끌려가 팀을 건너뛴다.
private struct KeepsPlace: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) { content.defaultScrollAnchor(.top, for: .sizeChanges) } else { content }
    }
}

struct TeamSpread<When: View, Action: View>: View {
    let team: CandidateTeam
    /// 이 팀과 만나면 정해지는 조건. 없으면 그 팀이 올린 약속을 쓴다.
    let terms: TeamPlan?
    /// 화면 끝에서 안전한 자리까지의 여백
    let insets: EdgeInsets
    /// 안전한 자리 아래에서 위쪽 단추들이 차지하는 높이. 시스템 막대가 있는 화면에서는 막대가 이미 insets에 들어 있어서 작다.
    var bar: CGFloat = 64
    let away: CGFloat
    /// 팀 이름 아래의 한마디
    let line: String
    /// 시각 위에 놓이는 날짜(약속이 여럿이면 누르는 메뉴다)
    @ViewBuilder let when: When
    @ViewBuilder let action: Action
    @Environment(\.vibe) private var vibe
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var calm
    /// 앞으로 나와 소개하는 사람
    @State private var focus: Int?

    private var plan: TeamPlan? { terms ?? team.plan }
    private let gap = VibePageMetrics.gap, edge = VibePageMetrics.edge

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size, rows = TeamNameWord.rows(team.name).count
            let isLarge = typeSize.isAccessibilitySize
            let word: CGFloat = min(1, size.height / 860) * 106
            let nameHeight: CGFloat = rows == 0 ? word * 0.8 : rows == 1 ? word : word * 0.78 * 2 + gap
            let rowHeight: CGFloat = isLarge ? 148 : 58
            let bottom: CGFloat = size.height - max(insets.bottom, 12) - 6
            /// 사진이 끝나는 높이
            let floor: CGFloat = bottom - rowHeight - 14 - nameHeight - 14
            // 넘기는 동안 두 사진의 경계가 밀려난다.
            let middle: CGFloat = floor * (0.5 + (calm ? 0 : max(-0.6, min(0.6, away)) * 0.34))
            let wide: CGFloat = size.width * 0.615, side: CGFloat = size.width - wide - gap
            let boxes = boxes(size: size, floor: floor, middle: middle, wide: wide)
            ZStack(alignment: .topLeading) {
                Group {
                    clock
                        .frame(width: side - edge, height: max(0, middle - insets.top - bar - 2), alignment: .top)
                        .offset(x: wide + gap, y: insets.top + bar)
                    doing(width: side - edge)
                        .frame(width: side - edge, height: max(0, floor - middle - gap / 2 - 16), alignment: .top)
                        .offset(x: edge, y: middle + gap / 2 + 16)
                }
                .opacity(focus == nil ? 1 : 0)
                .allowsHitTesting(focus == nil)
                ForEach(Array(team.members.prefix(2).enumerated()), id: \.element.id) { index, person in
                    photo(person, index: index, box: boxes[index])
                        // 작아진 사진이 늘 위에 있다. 나란히 있을 때는 겹치지 않아서 차례가 바뀌어도 보이지 않는다.
                        .zIndex(focus == nil || focus == index ? 0 : 1)
                }
                VStack(alignment: .leading, spacing: 14) {
                    TeamNameWord(name: team.name, height: word)
                        .frame(height: nameHeight)
                        // 고무판처럼, 넘기는 만큼 글자가 늘어난다.
                        .scaleEffect(y: calm ? 1 : 1 + min(0.5, abs(away)) * 0.5, anchor: away > 0 ? .top : .bottom)
                    foot.frame(height: rowHeight)
                }
                .rise(0.6, distance: 84)
                .padding(.horizontal, edge)
                .frame(width: size.width, height: nameHeight + 14 + rowHeight)
                .offset(y: floor + 14)
            }
        }
        .foregroundStyle(.white)
        .onChange(of: abs(away) > 0.7) { _, isGone in if isGone { focus = nil } }
        .accessibilityElement(children: .contain)
    }

    // MARK: 사진

    private struct Box { var rect: CGRect, corners: RectangleCornerRadii }

    private func boxes(size: CGSize, floor: CGFloat, middle: CGFloat, wide: CGFloat) -> [Box] {
        let round = VibePageMetrics.corner + 6
        if let focus {
            let big = Box(rect: CGRect(x: 0, y: 0, width: size.width, height: floor), corners: .init(bottomLeading: round, bottomTrailing: round))
            let width: CGFloat = size.width * 0.25, height: CGFloat = width * 1.26
            let small = Box(rect: CGRect(x: size.width - edge - width, y: floor - edge - height, width: width, height: height),
                            corners: .init(topLeading: 22, bottomLeading: 22, bottomTrailing: 22, topTrailing: 22))
            return focus == 0 ? [big, small] : [small, big]
        }
        // 화면 끝에 닿는 모서리는 각지고, 안쪽 모서리만 둥글다.
        return [Box(rect: CGRect(x: 0, y: 0, width: wide, height: middle - gap / 2), corners: .init(bottomTrailing: round)),
                Box(rect: CGRect(x: size.width - wide, y: middle + gap / 2, width: wide, height: floor - middle - gap / 2), corners: .init(topLeading: round, bottomLeading: round))]
    }

    private func photo(_ person: MatchPerson, index: Int, box: Box) -> some View {
        let shape = UnevenRoundedRectangle(cornerRadii: box.corners, style: .continuous)
        let isBig = focus == index, isSmall = focus != nil && !isBig, tone = vibe ?? .green
        return ZStack {
            if let photo = person.photo {
                VibePhoto(image: photo, corner: 0)
            } else {
                tone.well
                Letters(word: person.name.posterName, axis: .horizontal, gap: 5, isStill: true)
                    .frame(maxHeight: isSmall ? 40 : 130)
                    .padding(isSmall ? 12 : 26)
            }
        }
        .overlay {
            // 소개 글 뒤로만 화면 색이 올라온다.
            LinearGradient(stops: [.init(color: tone.ground.opacity(0), location: 0.56), .init(color: tone.ground.opacity(0.58), location: 0.78), .init(color: tone.ground, location: 1)], startPoint: .top, endPoint: .bottom)
                .opacity(isBig ? 1 : 0)
        }
        .overlay(alignment: .top) {
            // 밝은 사진 위에서도 시계가 읽힌다.
            if index == 0 || isBig { LinearGradient(colors: [tone.ground.opacity(0.75), tone.ground.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: insets.top + 26).opacity(isSmall ? 0 : 1) }
        }
        .overlay(alignment: .bottomLeading) {
            if isBig {
                story(person).padding(.leading, edge + 4).padding(.trailing, box.rect.width * 0.25 + edge * 2).padding(.bottom, edge + 4).transition(.opacity)
            } else if !isSmall {
                PhotoLabel(name: person.name, age: person.age, isAI: person.isAIPhoto, hasOtherAI: person.hasOtherAIPhoto)
                    .padding(.leading, index == 0 ? edge : 12)
                    .padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
        .frame(width: box.rect.width, height: box.rect.height)
        .clipShape(shape)
        // 큰 사진 위에 놓인 작은 사진은 바탕색 틈으로 갈라 놓는다.
        .background { if isSmall { shape.fill(tone.ground).padding(-6) } }
        .contentShape(shape)
        .onTapGesture {
            Haptic.select()
            withAnimation(calm ? .easeOut(duration: 0.25) : .smooth(duration: 0.75)) { focus = isBig ? nil : index }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([person.name, person.age > 0 ? tr("만 \(person.age)세") : "", person.bio, person.tags.dotted(), person.aiNote].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .rise(index == 0 ? 0.05 : 0.35, distance: 96)
        .offset(x: box.rect.minX, y: box.rect.minY)
    }

    private func story(_ person: MatchPerson) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Text(person.name).font(.title2.weight(.bold))
                if person.age > 0 { Text(verbatim: "\(person.age)").font(.title2.weight(.semibold)) }
            }
            if !person.bio.isEmpty { Text(person.bio).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true) }
            if !person.tags.isEmpty { Text(person.tags.prefix(4).dotted()).font(.subheadline.weight(.semibold)).opacity(0.9) }
            if !person.aiNote.isEmpty { Text(person.aiNote).font(.footnote.weight(.semibold)).opacity(0.9) }
        }
        .multilineTextAlignment(.leading)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    // MARK: 남은 두 자리

    /// 오른쪽 위: 날짜, 큰 글자로 몇 시, 언제까지
    private var clock: some View {
        VStack(alignment: .leading, spacing: 7) {
            when
            if let plan {
                Group {
                    if let word = plan.bigHour {
                        Letters(word: word, axis: .horizontal, gap: 5, isStill: true).frame(maxWidth: CGFloat(word.count) * 76, minHeight: 40, maxHeight: 104)
                    } else {
                        Text(plan.clock(plan.start)).font(.title.weight(.bold)).foregroundStyle((vibe ?? .green).ink).lineLimit(2).minimumScaleFactor(0.6)
                    }
                }
                .accessibilityHidden(true)
                if let time = plan.timeText { Text(time).font(.footnote.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.8) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .rise(0.2, distance: 60)
    }

    /// 왼쪽 아래: 동네와, 큰 글자로 같이 할 것(세 개까지)
    private func doing(width: CGFloat) -> some View {
        let words = plan.map { $0.activities.prefix(3).map(\.bigWord) } ?? team.activities.prefix(3).map { $0 }
        let isBig = words.allSatisfy { FitWord.fits($0, limit: BlockWord.isSquare($0) ? 5 : 10) }
        return VStack(alignment: .leading, spacing: 9) {
            Text(plan?.place?.title ?? Districts.shown(team.area)).font(.footnote.weight(.bold)).lineLimit(2).minimumScaleFactor(0.8)
            ForEach(words, id: \.self) { word in
                if isBig {
                    // 두 글자든 다섯 글자든 획이 비슷한 굵기로 보이게, 글자 수에 맞춰 높이를 줄인다.
                    Letters(word: word, axis: .horizontal, gap: 4, isStill: true).frame(minHeight: 24, maxHeight: max(34, min(76, width / CGFloat(word.count) * 1.25)))
                } else {
                    Text(word).font(.title2.weight(.bold)).foregroundStyle((vibe ?? .green).ink).lineLimit(2).minimumScaleFactor(0.6)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(plan?.whereAndWhat ?? team.activities.dotted())
        .rise(0.5, distance: 60)
    }

    /// 맨 아래: 이 팀의 한마디와 단추
    private var foot: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 14))
        return layout {
            Text(line)
                .font(.headline)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentTransition(.opacity)
            action.fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}
