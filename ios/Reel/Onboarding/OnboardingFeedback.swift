import SwiftUI

/// 온보딩 글은 한국어 원문을 열쇠로 Onboarding.xcstrings에서 찾는다. 새 문구를 쓰면 그 파일에도 10개 언어를 넣는다.
func tr(_ key: String.LocalizationValue) -> String { String(localized: key, table: "Onboarding", bundle: AppLanguage.shared.bundle, locale: AppLanguage.shared.locale) }
