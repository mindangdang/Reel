import SwiftUI

/// 설정·알림처럼 줄이 많은 화면. 시스템 목록 그대로 쓰고 색만 새 느낌으로 맞춘다: 바탕은 그 창의 색, 줄은 한 단계 짙은 칸이다.
struct VibeList: ViewModifier {
    @Environment(\.vibe) private var vibe

    func body(content: Content) -> some View {
        if let vibe {
            content
                .scrollContentBackground(.hidden)
                .background { Ground(tone: vibe).ignoresSafeArea() }
                .foregroundStyle(.white)
                .labeledContentStyle(VibeLabeled())
                .toolbarBackground(.hidden, for: .navigationBar)
                .tint(.white)
        } else {
            content.scrollContentBackground(.hidden).background(ReelBrand.background.ignoresSafeArea())
        }
    }
}

/// 줄의 오른쪽 값도 색 바탕 위에서 읽히게 흰색으로 둔다.
struct VibeLabeled: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) { configuration.label }
            Spacer(minLength: 8)
            configuration.content.foregroundStyle(.white.opacity(0.85))
        }
    }
}

/// 창 위쪽의 글자 단추. 반 높이 창에서는 시스템 유리가 거의 검게 보여서, 창의 색을 입히고 글자는 흰색으로 둔다.
struct VibeBarButton: View {
    let title: String
    let action: () -> Void
    @Environment(\.vibe) private var vibe
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        if #available(iOS 26.0, *), let vibe {
            Button(action: action) { Text(title).fontWeight(.semibold).foregroundStyle(.white.opacity(isEnabled ? 1 : 0.5)) }
                .buttonStyle(.glassProminent)
                .tint(vibe.plate)
        } else {
            Button(title, action: action)
        }
    }
}

/// 아직 아무것도 없는 화면: 한 낱말이 화면 폭을 채우고, 언제 생기는지를 아래에 적는다. title은 읽어 주기에만 쓴다(큰 글자와 같은 말이다).
struct VibeEmpty: View {
    let word: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 0) {
            WordBanner(word: word, height: 150, isClear: false).accessibilityHidden(true)
            Text(detail).font(.body.weight(.semibold)).padding(.top, 24)
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.white)
        .padding(.horizontal, VibePageMetrics.edge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title + ". " + detail)
        .accessibilityAddTraits(.isStaticText)
    }
}

extension Tone {
    /// 목록의 줄 바탕
    var row: Color { well }
}
