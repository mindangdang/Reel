import SwiftUI

// 카드를 넘겨 보는 화면들이 함께 쓰는 조각들. 우리 앱의 둘러보기·신청 현황(Explore)과, 서버와 이어진 둘러보기·신청(Plan)이 같은 것을 쓴다.
//   CardPager: 화면 너비만 한 장을 한 장씩 넘기는 줄
//   FittedSheet: 내용의 높이만큼만 올라오는 창
//   BrowseNotice: 보여 줄 카드가 없을 때, 까닭과 할 일 하나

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
                    // 카드 줄은 화면 끝까지 늘어나 아래 단추 자리까지 덮는다. 읽어 줄 때 그 자리는 단추의 것으로 비워 둔다.
                    .contentShape(.accessibility, Rectangle().size(width: 0, height: 0))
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

enum FittedMetrics { static let side: CGFloat = 24 }

struct FittedSheet<Content: View>: View {
    /// 보내는 중에는 창을 내릴 수 없다.
    var isBusy = false
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 460

    var body: some View {
        ScrollView {
            VStack(spacing: 22) { content }
                .padding(.horizontal, FittedMetrics.side)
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
    /// 있으면 화면을 끌어 내려 새로 고칠 수 있다.
    var onRefresh: (@MainActor () async -> Void)?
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
                .scrollBounceBehavior(onRefresh == nil ? .basedOnSize : .always)
                .scrollIndicators(.hidden)
                .modifier(Refreshes(action: onRefresh))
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
