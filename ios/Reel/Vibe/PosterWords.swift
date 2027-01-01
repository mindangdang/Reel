import Foundation

/// 화면 양옆의 큰 글자. 칸에 꽉 차게 그리므로 다른 언어도 여섯 글자를 넘지 않게 번역한다 (Poster.xcstrings).
func poster(_ key: String.LocalizationValue) -> String { String(localized: key, table: "Poster", bundle: BigWords.bundle, locale: BigWords.locale) }

/// 읽어야 뜻이 통하는 큰 글자: 동네, 할 것, 만날 팀, 고르는 칸의 이름. 늘 화면의 말로 쓴다.
func bigLabel(_ key: String.LocalizationValue) -> String { String(localized: key, table: "Poster", bundle: AppLanguage.shared.bundle, locale: AppLanguage.shared.locale) }

/// 분위기를 내는 큰 글자(`poster`)를 어느 말로 쓸지. 바로 옆의 작은 글이 같은 뜻을 우리말로 적어 주는 낱말만 우리말 화면에서도 영어로 쓴다
/// (2027-01-01 사용자: "영어로 쓸 수 있는 부분은 영어로 써주면 좋겠는데", 다 바꾼 것을 보고 "이걸 다 영어로 하면 어케 알아먹어").
/// 만나는 요일과 시각, 날짜는 늘 화면의 말로 쓴다 (같은 날 사용자: "요일 저거 한국어버전에선 한국어로 하는게 나을듯 좀 어려워").
/// 다른 나라 말 화면의 큰 글자는 그 나라 말로 쓴다.
enum BigWords {
    static var isEnglish: Bool { ["ko", "en"].contains(AppLanguage.shared.locale.language.languageCode?.identifier) }
    static var locale: Locale { AppLanguage.shared.isKorean ? Locale(identifier: "en_US") : AppLanguage.shared.locale }
    static var bundle: Bundle { AppLanguage.shared.isKorean ? english : AppLanguage.shared.bundle }
    private static let english = Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
}

extension String {
    /// 칸을 채울 이름. 길면 첫 낱말만, 그래도 길면 앞 글자만 쓴다.
    var posterName: String {
        let clean = trimmingCharacters(in: .whitespaces)
        if clean.count <= 5, !clean.contains(" ") { return clean }
        let first = clean.split(separator: " ").first.map(String.init) ?? clean
        return first.count <= 6 ? first : String(first.prefix(1))
    }

    /// "지우랑", "소담이랑". 그래서 이름표 없이도 같이 가는 친구인 줄 안다. 영어로는 "WITH JIWOO", 다른 말에서는 이름만 쓴다.
    var withFriend: String {
        let name = posterName.uppercased()
        guard AppLanguage.shared.isKorean else { return (BigWords.isEnglish ? "WITH " : "") + name }
        guard let last = name.unicodeScalars.last?.value, (0xAC00...0xD7A3).contains(last) else { return name }
        return name + ((last - 0xAC00) % 28 == 0 ? "랑" : "이랑")
    }
}
