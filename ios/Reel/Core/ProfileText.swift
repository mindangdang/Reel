import Foundation

enum ProfileText {
    static func normalized(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    static func valid(_ text: String, range: ClosedRange<Int>) -> Bool {
        let value = normalized(text)
        guard range.contains(value.unicodeScalars.count),
              !value.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return false }
        return value.unicodeScalars.contains {
            !$0.properties.isWhitespace && !$0.properties.isDefaultIgnorableCodePoint && $0.value != 0x2800 &&
                ![.control, .format].contains($0.properties.generalCategory)
        }
    }
}
