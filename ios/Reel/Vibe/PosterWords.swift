import Foundation

/// 화면 양옆의 큰 글자. 칸에 꽉 차게 그리므로 다른 언어도 여섯 글자를 넘지 않게 번역한다 (Poster.xcstrings).
func poster(_ key: String.LocalizationValue) -> String { String(localized: key, table: "Poster") }

extension String {
    /// 칸을 채울 이름. 길면 첫 낱말만, 그래도 길면 앞 글자만 쓴다.
    var posterName: String {
        let clean = trimmingCharacters(in: .whitespaces)
        if clean.count <= 5, !clean.contains(" ") { return clean }
        let first = clean.split(separator: " ").first.map(String.init) ?? clean
        return first.count <= 6 ? first : String(first.prefix(1))
    }
}
