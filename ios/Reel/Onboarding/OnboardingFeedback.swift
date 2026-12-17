import SwiftUI

/// 온보딩 글은 한국어 원문을 열쇠로 Onboarding.xcstrings에서 찾는다. 새 문구를 쓰면 그 파일에도 10개 언어를 넣는다.
func tr(_ key: String.LocalizationValue) -> String { String(localized: key, table: "Onboarding") }

/// 사진 위에 얹는 확인 표시. 파란 유리 원에 체크가 커지며 나타난다.
struct GlassCheck: View {
    var size: CGFloat = 56
    var body: some View {
        Image(systemName: "checkmark")
            .font(size > 48 ? .title2.bold() : .headline.bold())
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .onboardingGlass(in: Circle(), selected: true)
            .transition(.scale.combined(with: .opacity))
            .accessibilityHidden(true)
    }
}
