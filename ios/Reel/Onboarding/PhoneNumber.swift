import Foundation

struct PhoneCountry: Identifiable, Hashable {
    let id: String
    let flag: String
    let code: String
    /// 숫자 자리는 0, 나머지는 그대로 끼워 넣는다.
    let pattern: String
    /// 나라 이름은 시스템이 쓰는 언어로 준다.
    var name: String { Locale.current.localizedString(forRegionCode: id) ?? id }

    static let all = [
        PhoneCountry(id: "KR", flag: "🇰🇷", code: "+82", pattern: "010-0000-0000"),
        PhoneCountry(id: "US", flag: "🇺🇸", code: "+1", pattern: "000-000-0000"),
        PhoneCountry(id: "JP", flag: "🇯🇵", code: "+81", pattern: "090-0000-0000"),
        PhoneCountry(id: "CN", flag: "🇨🇳", code: "+86", pattern: "100-0000-0000"),
        PhoneCountry(id: "TW", flag: "🇹🇼", code: "+886", pattern: "0900-000-000"),
        PhoneCountry(id: "VN", flag: "🇻🇳", code: "+84", pattern: "090-000-0000"),
        PhoneCountry(id: "TH", flag: "🇹🇭", code: "+66", pattern: "080-000-0000")
    ]

    var digitCount: Int { pattern.filter(\.isNumber).count }

    /// 자동 완성이 "+82 10-…"처럼 국가 번호까지 넣어 줘도 받아들인다.
    func digits(from raw: String) -> String {
        var digits = raw.plainDigits
        let prefix = code.dropFirst()
        if raw.contains("+"), digits.hasPrefix(prefix) {
            digits.removeFirst(prefix.count)
            if pattern.hasPrefix("0"), id != "US", !digits.hasPrefix("0") { digits = "0" + digits }
        }
        return String(digits.prefix(digitCount))
    }

    func format(_ digits: String) -> String {
        var rest = digits[...]
        var result = ""
        for mark in pattern {
            guard let next = rest.first else { break }
            if mark.isNumber { result.append(next); rest.removeFirst() } else { result.append(mark) }
        }
        return result
    }

    /// 같은 번호인지 가릴 때 쓴다. "010-1234-5678"과 "+82 10-1234-5678"은 같다. 국가 번호가 없으면 이 나라 번호로 본다.
    func key(_ raw: String) -> String {
        let digits = raw.plainDigits
        let prefix = String(code.dropFirst())
        let isFull = raw.contains("+")
        guard !isFull || digits.hasPrefix(prefix) else { return digits }
        return prefix + (isFull ? digits.dropFirst(prefix.count) : digits[...]).drop { $0 == "0" }
    }

    func isValid(_ digits: String) -> Bool {
        digits.count == digitCount && (id != "KR" || digits.hasPrefix("010"))
    }
}
