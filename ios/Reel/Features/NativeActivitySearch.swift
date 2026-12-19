import Foundation

struct NativeActivitySearch {
    enum Slot: String, CaseIterable {
        case any = "시간 상관없음"
        case weekend = "주말"
        case weekendMorning = "주말 오전"
        case weekendAfternoon = "주말 오후"
        case weekdayMorning = "평일 오전"
        case weekdayLunch = "평일 점심"
        case weekdayAfternoon = "평일 오후"
        case weekdayEvening = "평일 저녁"

        func includes(_ date: Date, now: Date, calendar: Calendar) -> Bool {
            guard self != .any else { return true }
            guard date >= now else { return false }
            let weekend = calendar.isDateInWeekend(date)
            let hour = calendar.component(.hour, from: date)
            return switch self {
            case .any: true
            case .weekend: weekend
            case .weekendMorning: weekend && hour < 12
            case .weekendAfternoon: weekend && hour >= 12
            case .weekdayMorning: !weekend && (6..<11).contains(hour)
            case .weekdayLunch: !weekend && (11..<14).contains(hour)
            case .weekdayAfternoon: !weekend && (14..<18).contains(hour)
            case .weekdayEvening: !weekend && hour >= 18
            }
        }
    }

    enum Order: String, CaseIterable {
        case recommended = "기본 순서"
        case date = "가까운 일정 순"
        case price = "낮은 참가비 순"
    }

    struct Card {
        let title: String
        let activity: String
        let region: String
        let price: Int
        let start: Date?
        let available: Bool
        let beginner: Bool
    }

    static let timeZone = TimeZone(identifier: "Asia/Seoul")!
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    var activity = ""
    var region = ""
    var maximum = ""
    var distance = ""
    var free = false
    var available = false
    var beginner = false
    var start: Date?
    var end: Date?
    var slot: Slot = .any
    var order: Order = .recommended

    var hasDistance: Bool { !distance.isEmpty }

    var valid: Bool {
        guard (maximum.isEmpty || Self.number(maximum) != nil),
              (distance.isEmpty || Self.number(distance) != nil) else { return false }
        guard let start, let end else { return true }
        return Self.calendar.compare(start, to: end, toGranularity: .day) != .orderedDescending
    }

    func matches(_ card: Card, query: String, aliases: [String], distanceKM: Double?, now: Date) -> Bool {
        guard valid, !available || card.available, !beginner || card.beginner else { return false }
        let title = Self.key(card.title)
        let topics = ([card.activity] + aliases).map(Self.key)
        let category = Self.key(activity)
        guard category.isEmpty || topics.contains(where: { $0.contains(category) }) else { return false }
        let area = Self.key(region)
        guard area.isEmpty || Self.key(card.region) == area
                || card.region.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",·/")))
                    .contains(where: { Self.key($0) == area }) else { return false }

        let exactQuery = Self.key(query)
        let titleMatch = !exactQuery.isEmpty && title.contains(exactQuery)
        let plan = QueryPlan(query)
        let terms = plan.topic.split { $0.isWhitespace || $0 == "," }.map { Self.key(String($0)) }.filter { !$0.isEmpty }
        guard titleMatch || terms.allSatisfy({ term in title.contains(term) || topics.contains { $0.contains(term) } }) else {
            return false
        }
        if let limit = free ? 0 : Self.number(maximum) ?? plan.budget, card.price > limit { return false }
        if let limit = Self.number(distance), (distanceKM ?? .infinity) > Double(limit) { return false }

        let selectedSlot = slot == .any && !titleMatch ? plan.slot : slot
        guard selectedSlot != .any || start != nil || end != nil else { return true }
        guard let date = card.start else { return false }
        let calendar = Self.calendar
        if let start, calendar.compare(date, to: start, toGranularity: .day) == .orderedAscending { return false }
        if let end, calendar.compare(date, to: end, toGranularity: .day) == .orderedDescending { return false }
        return selectedSlot.includes(date, now: now, calendar: calendar)
    }

    private static func key(_ source: String) -> String {
        source.precomposedStringWithCompatibilityMapping.lowercased(with: Locale(identifier: "ko"))
            .filter { !$0.isWhitespace && $0 != "_" && $0 != "-" }
    }

    private static func number(_ source: String) -> Int? {
        guard (1...8).contains(source.utf8.count), source.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Int(source)
    }

    private struct QueryPlan {
        private static let timeWords = #/(?:(?:평일|주말|토요일|일요일)(?:에|의)?\s*(?:오전|아침|점심|오후|저녁)?|공강(?:\s*시간)?|수업\s*(?:전후|전|후)|(?:오전|아침|점심|오후)(?:\s*시간)?|퇴근(?:\s*후)?)(?:에는|에|\s*때)?/#
        private static let freeWords = #/무료(?:로|인)?/#
        private static let costWords = #/(?:[0-9][0-9,]*(?:\.[0-9]+)?\s*(?:[만천]?\s*원)?\s*[~–-]\s*)?([0-9][0-9,]*(?:\.[0-9]+)?)\s*(만\s*원|천\s*원|원)(?:\s*(?:이하|미만|까지|안팎|정도|대))?/#

        let slot: Slot
        let budget: Int?
        let topic: String

        init(_ text: String) {
            slot = Self.slot(for: text)
            budget = Self.budget(for: text)
            topic = text.replacing(Self.timeWords, with: " ").replacing(Self.freeWords, with: " ")
                .replacing(Self.costWords, with: " ")
                .replacing(#/짧은|90\s*분\s*(?:이하|안에)|할\s*만한\s*활동|(?:^|\s)활동(?=$|\s)/#, with: " ")
        }

        private static func slot(for text: String) -> Slot {
            if text.contains(#/주말|토요일|일요일/#) {
                if text.contains(#/오전|아침/#) { return .weekendMorning }
                if text.contains(#/점심|오후|저녁/#) { return .weekendAfternoon }
                return .weekend
            }
            if text.contains(#/오전|아침|수업\s*전(?!후)/#) { return .weekdayMorning }
            if text.contains("점심") { return .weekdayLunch }
            if text.contains(#/오후|수업\s*후/#) { return .weekdayAfternoon }
            if text.contains(#/평일.*저녁|퇴근/#) { return .weekdayEvening }
            return .any
        }

        private static func budget(for text: String) -> Int? {
            if text.contains(Self.freeWords) { return 0 }
            guard let match = text.firstMatch(of: Self.costWords),
                  let value = Double(match.1.replacingOccurrences(of: ",", with: "")) else { return nil }
            let scale = match.2.hasPrefix("만") ? 10_000.0 : match.2.hasPrefix("천") ? 1_000.0 : 1.0
            let rounded = (value * scale).rounded()
            let maximum = match.0.hasSuffix("미만") ? max(0, rounded - 1) : rounded
            return maximum <= 2_000_000 ? Int(maximum) : nil
        }
    }
}
