// 관심사 목록. 이름은 Interests.xcstrings에서 id로 찾는다(10개 언어). 여기 주석의 한국어는 알아보기 위한 것이다.
// coffee·walk·photo·run·show·book·movie·food·music·game은 민준님 저장소 config.ts의 id와 같다. 나머지는 서버에도 더해야 한다.
import Foundation

struct InterestCategory: Identifiable {
    let id: String
    let symbol: String
    let items: [String]
    var label: String { Self.label(for: "cat." + id) }

    static func label(for id: String) -> String {
        String(localized: String.LocalizationValue(id), table: "Interests", bundle: AppLanguage.shared.bundle, locale: AppLanguage.shared.locale)
    }

    static let all = [
        // 먹고 마시기
        InterestCategory(id: "food", symbol: "fork.knife", items: [
            "coffee", "food", "dessert", "bakery", "brunch", "cooking", "baking", "homecafe", "tea", "wine", "cocktail", "beer",
            "whisky", "makgeolli", "spicy", "streetfood", "tteokbokki", "bbq", "sushi", "noodles", "vegan", "latenight"
        ]),
        // 몸 쓰기
        InterestCategory(id: "active", symbol: "figure.run", items: [
            "run", "hiking", "climbing", "gym", "yoga", "pilates", "swimming", "cycling", "tennis", "badminton", "pingpong",
            "soccer", "basketball", "baseball", "bowling", "golf", "surfing", "snow", "skate", "boxing", "dance", "diving"
        ]),
        // 나들이
        InterestCategory(id: "out", symbol: "map.fill", items: [
            "walk", "hangang", "travel", "daytrip", "drive", "camping", "beach", "nightview", "stargazing", "themepark", "popup",
            "market", "palace", "festival", "fishing", "sauna", "alley"
        ]),
        // 보고 만들기
        InterestCategory(id: "art", symbol: "paintpalette.fill", items: [
            "show", "photo", "film", "drawing", "lettering", "pottery", "knitting", "woodwork", "flower", "diary", "candle",
            "blocks", "design", "architecture", "video"
        ]),
        // 영화·드라마
        InterestCategory(id: "screen", symbol: "film.fill", items: [
            "movie", "kdrama", "binge", "anime", "romcom", "horror", "thriller", "scifi", "indiefilm", "documentary", "variety",
            "webtoon", "musical", "theater", "comedy"
        ]),
        // 음악
        InterestCategory(id: "music", symbol: "music.note", items: [
            "music", "concert", "musicfest", "kpop", "hiphop", "rnb", "indiemusic", "rock", "jazz", "classical", "edm", "karaoke",
            "guitar", "piano", "vinyl", "songwriting", "busking"
        ]),
        // 게임
        InterestCategory(id: "game", symbol: "dice.fill", items: [
            "game", "escape", "console", "pcgame", "mobilegame", "arcade", "darts", "billiards", "puzzle", "cards", "mafia",
            "mystery", "quiz", "chess"
        ]),
        // 읽고 배우기
        InterestCategory(id: "learn", symbol: "book.fill", items: [
            "book", "novel", "poetry", "bookshop", "writing", "language", "history", "science", "space", "philosophy",
            "psychology", "money", "podcast", "coding", "ai", "startup"
        ]),
        // 스타일
        InterestCategory(id: "style", symbol: "tshirt.fill", items: [
            "fashion", "vintage", "sneakers", "makeup", "skincare", "perfume", "nail", "tattoo", "accessory", "interior",
            "minimal", "stationery"
        ]),
        // 동물·자연
        InterestCategory(id: "nature", symbol: "pawprint.fill", items: [
            "dog", "cat", "smallpets", "aquarium", "birds", "plants", "garden", "forest", "shelter", "environment"
        ]),
        // 마음·취향
        InterestCategory(id: "mind", symbol: "sparkles", items: [
            "mbti", "astrology", "tarot", "saju", "meditation", "journaling", "volunteering", "morning", "napping"
        ]),
        // 일상
        InterestCategory(id: "daily", symbol: "bubble.left.and.bubble.right.fill", items: [
            "deeptalk", "memes", "jokes", "homebody", "convenience", "photobooth", "gadgets", "cars", "collecting"
        ])
    ]
}
