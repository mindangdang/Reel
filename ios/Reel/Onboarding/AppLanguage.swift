import SwiftUI

/// 앱이 지금 쓰는 말. 시스템이 고른 말(설정 > 앱 > Reel > 언어)을 그대로 따른다.
/// 글(tr, poster)과 날짜가 모두 여기를 보므로, 켜 둔 채로 말을 바꾸는 기능을 넣게 되면 이 한 곳만 고치면 된다.
final class AppLanguage: Sendable {
    static let shared = AppLanguage()

    var locale: Locale { .current }
    var bundle: Bundle { .main }
    var isKorean: Bool { locale.language.languageCode?.identifier == "ko" }
}

extension FormatStyle where Self == Date.FormatStyle {
    /// 앱이 쓰는 말로 적는 날짜. `.dateTime` 대신 쓴다.
    static var inApp: Date.FormatStyle { Date.FormatStyle.dateTime.locale(AppLanguage.shared.locale) }
}

extension Date {
    /// "오후 6:00"
    var clockText: String { formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: AppLanguage.shared.locale)) }
}
