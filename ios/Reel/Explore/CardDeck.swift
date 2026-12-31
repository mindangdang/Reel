import SwiftUI

// 카드를 넘겨 보는 화면들이 함께 쓰는 조각들. 우리 앱의 둘러보기·신청 현황(Explore)과, 서버와 이어진 둘러보기·신청(Plan)이 같은 것을 쓴다.
//   CardDeck: 3D 팀 카드를 옆으로 넘기는 줄. 옆 카드가 가장자리에 걸쳐 보인다.
//   CardPager: 화면 너비만 한 장을 한 장씩 넘기는 줄
//   FittedSheet: 내용의 높이만큼만 올라오는 창
//   BrowseNotice: 보여 줄 카드가 없을 때, 까닭과 할 일 하나

// MARK: - 카드 줄

/// 옆 카드가 가장자리에 걸쳐 있어서 넘길 수 있다는 것이 보인다. 한 번에 한 장씩 넘어간다.
struct CardDeck<Top: View, Terms: View, Action: View>: View {
    let teams: [CandidateTeam]
    /// 지금 가운데 있는 팀
    @Binding var shown: String?
    /// 목록에서 팀이 빠지거나 차례가 바뀐 횟수. 바뀔 때마다 줄을 새로 만든다.
    @Binding var cuts: Int
    var info: @MainActor (CandidateTeam) -> ProfileCardInfo = { CandidateArt.info(for: $0) }
    /// 첫 카드가 그려졌다.
    let onDraw: () -> Void
    /// 끝에 가까워졌다. 다음 묶음을 부를 때다.
    let onNearEnd: @MainActor () async -> Void
    /// 카드 위의 글
    @ViewBuilder let top: (CandidateTeam) -> Top
    /// 카드 아래의 글: 그 팀과 만나면 정해지는 조건
    @ViewBuilder let terms: (CandidateTeam) -> Terms
    /// 맨 아래 단추
    @ViewBuilder let action: (CandidateTeam) -> Action
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 팀마다 구워 둔 카드 내용
    @State private var cards: [String: ProfileCardInfo] = [:]
    /// 그 카드를 구울 때의 팀. 그 팀이 약속이나 소개를 바꿨으면 다시 굽는다.
    @State private var baked: [String: CandidateTeam] = [:]
    /// 옆으로 넘긴 정도 (0: 첫 팀, 1: 둘째 팀 …). 넘기는 중에는 소수다.
    @State private var page: CGFloat = 0
    /// 넘기기가 멈춘 자리. 이 둘레의 카드만 만들어 둔다. 넘기는 도중에 3D 카드를 새로 만들면 움직임이 걸린다.
    @State private var center = 0

    /// 3D 카드의 틀은 320×430이고 그 안의 카드는 252×353이다.
    private let frame = CGSize(width: 320, height: 430)
    private let card = CGSize(width: 252, height: 353)
    /// 카드 사이의 틈과, 옆 카드가 가장자리에 걸쳐 보이는 폭. 옆 카드는 작아지고 돌아서면서 바깥으로 더 물러나므로 틈을 좁게 둔다.
    private let gap: CGFloat = 6
    private let peek: CGFloat = 40
    /// 카드 위아래에 글이 놓이는 높이
    private let textRoom: CGFloat = 54

    /// 지금 눈에 보이는 팀. 아래 단추는 이 팀에 신청하므로, 보내려던 자리(shown)보다 실제로 멈춰 있는 자리를 먼저 믿는다.
    private var current: CandidateTeam? {
        if #available(iOS 18.0, *), !teams.isEmpty { return teams[min(max(Int(page.rounded()), 0), teams.count - 1)] }
        return teams.first { $0.id == shown } ?? teams.first
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let wide = (proxy.size.width - 2 * (gap + peek)) / card.width
                let tall = (proxy.size.height - 2 * textRoom) / card.height
                let scale = max(0.6, min(wide, tall)), room = max(0, (proxy.size.height - card.height * scale) / 2)
                deck(size: CGSize(width: (frame.width * scale).rounded(), height: (frame.height * scale).rounded()), room: proxy.size)
                    .overlay(alignment: .top) { if let current { top(current).frame(height: room) } }
                    .overlay(alignment: .bottom) {
                        if let current {
                            terms(current)
                                .id(current.id)
                                .transition(.opacity)
                                .animation(.smooth(duration: 0.25), value: current.id)
                                .frame(height: room)
                        }
                    }
            }
            ZStack { if let current { action(current) } }
                .padding(.top, 10)
                .padding(.bottom, 16)
        }
        .task(id: teams) {
            for team in teams where baked[team.id] != team {
                cards[team.id] = info(team)
                baked[team.id] = team
                await Task.yield()
            }
            // 빠진 팀의 카드는 남겨 두지 않는다.
            let known = Set(teams.map(\.id))
            guard !Task.isCancelled, cards.keys.contains(where: { !known.contains($0) }) else { return }
            cards = cards.filter { known.contains($0.key) }
            baked = baked.filter { known.contains($0.key) }
        }
        .onAppear {
            center = teams.firstIndex { $0.id == shown } ?? 0
            page = CGFloat(center)
        }
        // 넘기기가 멈추면 그 둘레의 카드를 만들고, 끝에 가까우면 다음 묶음을 부른다.
        .task(id: [shown ?? ""] + teams.map(\.id)) {
            guard let index = teams.firstIndex(where: { $0.id == shown }) else { return }
            if center != index, (try? await Task.sleep(for: .seconds(0.3))) == nil { return }
            center = index
            if index >= teams.count - 2 { await onNearEnd() }
        }
    }

    private func deck(size: CGSize, room: CGSize) -> some View {
        // 카드 틀의 양옆 빈 곳만큼 겹쳐야 보이는 카드 사이가 gap이 된다.
        let overlap = size.width * (1 - card.width / frame.width) - gap
        // 줄을 새로 만든 뒤에도 사라지는 중인 앞 줄이 잠깐 자기 자리를 알려 온다. 지금 줄이 알려 준 것만 받는다.
        let cut = cuts
        return ScrollViewReader { scroller in
            ScrollView(.horizontal) {
                HStack(spacing: -overlap) {
                    ForEach(Array(teams.enumerated()), id: \.element.id) { index, team in
                        card(team, at: index)
                            .frame(width: size.width, height: size.height)
                            .id(team.id)
                    }
                }
                .scrollTargetLayout()
                .frame(height: room.height)
            }
            .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
            .scrollPosition(id: Binding { shown } set: { if cut == cuts { shown = $0 } })
            .contentMargins(.horizontal, max(0, (room.width - size.width) / 2), for: .scrollContent)
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .modifier(PageReader(page: Binding { page } set: { if cut == cuts { page = $0 } }, step: size.width - overlap))
            // 새로 만든 줄은 첫 팀에서 시작한다. 보던 팀으로 바로 옮겨 놓는다.
            .onAppear { if let shown, shown != teams.first?.id { scroller.scrollTo(shown, anchor: .center) } }
            // 팀이 빠지면 줄을 새로 만든다. 빠지는 일과 옆으로 옮기는 일이 겹치면 한 칸을 더 넘어간다.
            .id(cut)
            .onChange(of: cuts) { page = CGFloat(teams.firstIndex { $0.id == shown } ?? 0) }
            .onChange(of: [shown ?? ""] + teams.map(\.id), initial: true) {
                // 넘긴 정도를 읽지 못하는 iOS 17에서는 멈춘 자리만 안다. 목록이 바뀌어 그 팀의 자리가 달라졌을 때도 다시 맞춘다.
                if #unavailable(iOS 18.0), let index = teams.firstIndex(where: { $0.id == shown }) {
                    withAnimation(.smooth(duration: 0.3)) { page = CGFloat(index) }
                }
            }
        }
    }

    /// 팀 한 장. 가운데에서 멀어질수록 가운데 쪽으로 돌아서고, 조금 작고 흐려진다.
    @ViewBuilder
    private func card(_ team: CandidateTeam, at index: Int) -> some View {
        let away = CGFloat(index) - page, far = min(1, abs(away))
        let turn: Double = reduceMotion ? 0 : Double(max(-1.3, min(1.3, away))) * -0.4
        if let info = cards[team.id], abs(index - center) <= 2 || abs(away) < 1.3 {
            ProfileCard(info: info, allowsTurning: false, yaw: turn, isPaused: abs(away) > 0.97, skipsEntrance: true,
                        onDraw: { if index == center { onDraw() } })
                .scaleEffect(1 - far * 0.08)
                .opacity(Double(1 - far * 0.42))
                // 옆에 걸친 카드는 손을 받지 않는다. 그 자리를 끌면 그대로 넘어간다.
                .allowsHitTesting(abs(away) < 0.5)
                .accessibilityHint(tr("카드를 눌러 뒷면도 볼 수 있어요."))
        } else {
            Color.clear
        }
    }
}

/// 카드 위의 조작 안내
struct DeckGuide: View {
    let count: Int

    var body: some View {
        Text(count > 1 ? tr("옆으로 넘기고, 톡 누르면 뒷면이에요") : tr("톡 누르면 뒷면도 볼 수 있어요"))
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 24)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// 카드 아래의 만남 조건 두 줄. 이 팀과 만나면 언제, 어디서, 뭐 하는지. 신청하면 이 조건으로 만난다.
struct DeckTerms: View {
    let when: String
    let what: String

    var body: some View {
        VStack(spacing: 3) {
            Text(when).font(.subheadline.weight(.semibold))
            Text(what).font(.subheadline).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 24)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 한 장씩 넘겨 보기

/// 화면 너비만 한 장을 옆으로 한 장씩 넘겨 본다.
struct CardPager<Item: Identifiable, Page: View>: View where Item.ID == String {
    let items: [Item]
    /// 목록에서 빠진 것들. 하나가 빠질 때마다 카드 줄을 새로 만든다: 빠지는 일과 옆으로 옮기는 일이 겹치면 한 칸을 더 넘어가, 보이는 것과 답하는 것이 어긋났다.
    @Binding var gone: [String]
    /// 보여 주려는 것
    @Binding var current: String?
    /// 옆으로 넘긴 정도 (0: 첫 장, 1: 둘째 장 …). iOS 18부터 읽을 수 있다.
    @Binding var page: CGFloat
    var isLocked = false
    @ViewBuilder let content: (Item) -> Page

    var body: some View {
        GeometryReader { proxy in
            // 사라지는 중인 앞 줄도 잠깐 자기 자리를 알려 온다. 지금 줄이 알려 준 것만 받는다.
            let made = gone
            ScrollViewReader { scroller in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(items) { one in
                            content(one).frame(width: proxy.size.width, height: proxy.size.height)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: Binding { current } set: { if made == gone { current = $0 } })
                .scrollIndicators(.hidden)
                .scrollDisabled(isLocked || items.count < 2)
                .modifier(PageReader(page: Binding { page } set: { if made == gone { page = $0 } }, step: proxy.size.width))
                // 새로 만든 줄은 첫 장에서 시작한다. 보여 주려던 장으로 바로 옮겨 놓는다.
                .onAppear { if let current, current != items.first?.id { scroller.scrollTo(current, anchor: .center) } }
                .id(gone)
                .transition(.opacity)
            }
        }
    }

    /// 지금 눈에 보이는 것. 아래 단추는 모두 여기에 답하므로, 보내려던 자리(current)보다 실제로 멈춰 있는 자리를 먼저 믿는다.
    static func shown(in items: [Item], page: CGFloat, current: String?) -> Item? {
        if #available(iOS 18.0, *), !items.isEmpty { return items[min(max(Int(page.rounded()), 0), items.count - 1)] }
        return items.first { $0.id == current } ?? items.first
    }
}

// MARK: - 내용만큼 올라오는 창

struct FittedSheet<Content: View>: View {
    /// 보내는 중에는 창을 내릴 수 없다.
    var isBusy = false
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 460

    var body: some View {
        ScrollView {
            VStack(spacing: 22) { content }
                .padding(.horizontal, 24)
                .padding(.top, 38)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .modifier(FittedBackground())
        .interactiveDismissDisabled(isBusy)
    }
}

private struct FittedBackground: ViewModifier {
    @Environment(\.vibe) private var vibe
    func body(content: Content) -> some View {
        // 뒤에 카드와 파란 단추가 있어서, 시스템 유리로 두면 그 모양이 글 뒤로 얼룩처럼 비친다.
        if vibe == nil { content.presentationBackground(.thickMaterial) } else { content.modifier(VibeSheet()) }
    }
}

// MARK: - 보여 줄 카드가 없을 때

/// 엎어 놓은 카드 두 장. 아직 만나지 않은 팀들이다.
private struct FaceDownCards: View {
    var body: some View {
        ZStack {
            TeamCardCover().rotationEffect(.degrees(7)).offset(x: 34, y: 6)
            TeamCardCover().rotationEffect(.degrees(-6)).offset(x: -34)
        }
        .frame(width: 118)
        .shadow(color: .black.opacity(0.3), radius: 16, y: 10)
        .padding(.bottom, 22)
        .accessibilityHidden(true)
    }
}

/// 까닭과 할 일 하나
struct BrowseNotice<Action: View>: View {
    let title: String
    let detail: String
    var showsCards = false
    /// 새 느낌의 화면에서 가운데를 채우는 큰 낱말
    var word = ""
    /// 기다리는 중이면 글자가 천천히 숨 쉰다.
    var isWaiting = false
    @ViewBuilder var action: Action
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.vibe) private var vibe

    var body: some View {
        if vibe == nil { plain } else {
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 14) {
                        VibeHeader(title: title.replacingOccurrences(of: "\n", with: " "), caption: detail, minHeight: 28, side: 10).padding(.top, 66)
                        WordBanner(word: word, height: min(330, max(150, proxy.size.height * 0.42)), isClear: isWaiting, isWaiting: isWaiting)
                            .frame(maxHeight: .infinity)
                        action.dynamicTypeSize(...DynamicTypeSize.accessibility2).rise(0.9)
                    }
                    .padding(.horizontal, VibePageMetrics.edge)
                    .padding(.bottom, 14)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
            }
        }
    }

    private var plain: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 10) {
                    if showsCards, !typeSize.isAccessibilitySize { FaceDownCards() }
                    OnboardingTitle(text: title)
                    OnboardingCaption(text: detail)
                    action.padding(.top, 14)
                }
                .padding(.horizontal, 32)
                .padding(.vertical, 60)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
    }
}
