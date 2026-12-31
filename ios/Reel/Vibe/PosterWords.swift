import Foundation

/// 화면 양옆의 큰 글자. 칸에 꽉 차게 그리므로 다른 언어도 여섯 글자를 넘지 않게 번역한다 (Poster.xcstrings).
func poster(_ key: String.LocalizationValue) -> String { String(localized: key, table: "Poster", bundle: AppLanguage.shared.bundle, locale: AppLanguage.shared.locale) }

extension String {
    /// 칸을 채울 이름. 길면 첫 낱말만, 그래도 길면 앞 글자만 쓴다.
    var posterName: String {
        let clean = trimmingCharacters(in: .whitespaces)
        if clean.count <= 5, !clean.contains(" ") { return clean }
        let first = clean.split(separator: " ").first.map(String.init) ?? clean
        return first.count <= 6 ? first : String(first.prefix(1))
    }

    /// "지우랑", "소담이랑". 우리말 이름에만 붙고, 다른 글자의 이름은 그대로 쓴다. 그래서 이름표 없이도 같이 가는 친구인 줄 안다.
    var withFriend: String {
        let name = posterName
        guard AppLanguage.shared.isKorean, let last = name.unicodeScalars.last?.value, (0xAC00...0xD7A3).contains(last) else { return name }
        return name + ((last - 0xAC00) % 28 == 0 ? "랑" : "이랑")
    }
}
