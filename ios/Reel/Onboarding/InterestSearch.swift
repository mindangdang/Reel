import Foundation

// 관심사 검색. "ㅁ"만 쳐도 막걸리와 전·면 요리가, "ㅁㄱㄹ"이나 "막걸"을 치는 중에도 막걸리와 전이 나온다.
// 이름에 없는 말("술", "바다 운동")은 아래 비슷한 말 목록에서 찾는다.

enum InterestSearch {
    /// 낮을수록 먼저 보여 준다.
    enum Rank: Int, Comparable {
        case start, word, inside, related
        static func < (a: Rank, b: Rank) -> Bool { a.rawValue < b.rawValue }
    }

    static func rank(id: String, label: String, query: String) -> Rank? {
        if let whole = rank(id: id, label: label, word: clean(query)) { return whole }
        // 띄어 쓴 여러 낱말("바다 운동")은 낱말마다 찾는다. 모두 맞으면 그 순위로, 일부만 맞으면 비슷한 것으로 보여 준다.
        let words = query.split(whereSeparator: \.isWhitespace).map { clean(String($0)) }.filter { !$0.isEmpty }
        guard words.count > 1 else { return nil }
        // 한 글자 낱말("전")은 이름 속 아무 데나 걸리므로 비슷한 말 목록에서만 찾는다.
        let ranks = words.compactMap { $0.count > 1 ? rank(id: id, label: label, word: $0) : related(to: $0).contains(id) ? .related : nil }
        guard let best = ranks.min() else { return nil }
        return ranks.count == words.count ? best : .related
    }

    private static func rank(id: String, label: String, word: [Character]) -> Rank? {
        guard !word.isEmpty else { return nil }
        if let found = find(word, in: label) { return found }
        // id가 영어 낱말이라 한국어 화면에서 "run"을 쳐도 찾는다. 다른 언어에서는 그 언어 이름으로만 찾는다.
        if isKorean, word.count > 1, id.hasPrefix(String(word)) { return .word }
        return related(to: word).contains(id) ? .related : nil
    }

    private static var isKorean: Bool { AppLanguage.shared.isKorean }

    /// 분야 이름("음악", "게임")을 쳤는지. 한 글자나 첫소리만으로는 분야 전체를 보여 주지 않는다.
    static func matchesCategory(_ label: String, query: String) -> Bool {
        let word = clean(query)
        guard word.count > 1, !word.contains(where: isConsonant), let found = find(word, in: label) else { return false }
        return found <= .word
    }

    // MARK: 글자 맞추기

    private static func find(_ word: [Character], in label: String) -> Rank? {
        let parts = label.folded.split(whereSeparator: { $0.isWhitespace || "·-&".contains($0) }).map(Array.init)
        let text = parts.flatMap { $0 }
        var starts: Set<Int> = []
        var count = 0
        for part in parts { starts.insert(count); count += part.count }
        // 첫소리만 치면 걸리는 것이 많아서 낱말의 첫 글자부터 본다.
        let onlyStarts = word.allSatisfy(isConsonant)
        var best: Rank?
        for index in text.indices where starts.contains(index) || !onlyStarts {
            guard matches(word, text[index...]) else { continue }
            let rank: Rank = index == 0 ? .start : starts.contains(index) ? .word : .inside
            best = min(best ?? rank, rank)
        }
        return best
    }

    private static func matches(_ word: [Character], _ text: ArraySlice<Character>) -> Bool {
        guard word.count <= text.count else { return false }
        for (offset, (typed, real)) in zip(word, text).enumerated() {
            if typed == real { continue }
            if isConsonant(typed) {
                guard initial(of: real) == typed else { return false }
            } else {
                // 마지막 글자는 아직 쓰는 중이다. "막"의 "마", 다음 글자의 첫소리가 받침으로 붙은 "맟"(마차)도 맞다고 본다.
                guard offset == word.count - 1 else { return false }
                let rest = text.dropFirst(offset).prefix(2).flatMap(jamo)
                return rest.starts(with: jamo(typed))
            }
        }
        return true
    }

    private static func clean(_ query: String) -> [Character] {
        // 천지인 자판은 모음을 만드는 동안 가운뎃점을 넣는다. 겹받침 낱자(ㄳ)는 둘로 나눈다.
        query.folded.filter { !$0.isWhitespace && !"·-&ㆍᆞᆢ‥".contains($0) }.flatMap { character -> [Character] in
            if let pair = pairs[character] { return Array(pair) }
            // 다른 자판이 주는 첫소리 전용 낱자(ᄆ)도 같은 글자로 본다.
            if let value = character.unicodeScalars.first?.value, character.unicodeScalars.count == 1, (0x1100...0x1112).contains(value) { return [initials[Int(value) - 0x1100]] }
            return [character]
        }
    }

    // MARK: 한글 낱자

    private static let initials = Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ")
    private static let vowels = ["ㅏ", "ㅐ", "ㅑ", "ㅒ", "ㅓ", "ㅔ", "ㅕ", "ㅖ", "ㅗ", "ㅗㅏ", "ㅗㅐ", "ㅗㅣ", "ㅛ", "ㅜ", "ㅜㅓ", "ㅜㅔ", "ㅜㅣ", "ㅠ", "ㅡ", "ㅡㅣ", "ㅣ"].map(Array.init)
    private static let finals = ["", "ㄱ", "ㄲ", "ㄱㅅ", "ㄴ", "ㄴㅈ", "ㄴㅎ", "ㄷ", "ㄹ", "ㄹㄱ", "ㄹㅁ", "ㄹㅂ", "ㄹㅅ", "ㄹㅌ", "ㄹㅍ", "ㄹㅎ", "ㅁ", "ㅂ", "ㅂㅅ", "ㅅ", "ㅆ", "ㅇ", "ㅈ", "ㅊ", "ㅋ", "ㅌ", "ㅍ", "ㅎ"].map(Array.init)
    private static let pairs: [Character: String] = ["ㄳ": "ㄱㅅ", "ㄵ": "ㄴㅈ", "ㄶ": "ㄴㅎ", "ㄺ": "ㄹㄱ", "ㄻ": "ㄹㅁ", "ㄼ": "ㄹㅂ", "ㄽ": "ㄹㅅ", "ㄾ": "ㄹㅌ", "ㄿ": "ㄹㅍ", "ㅀ": "ㄹㅎ", "ㅄ": "ㅂㅅ"]

    private static func isConsonant(_ character: Character) -> Bool { initials.contains(character) }

    private static func syllable(_ character: Character) -> Int? {
        guard let value = character.unicodeScalars.first?.value, character.unicodeScalars.count == 1, (0xAC00...0xD7A3).contains(value) else { return nil }
        return Int(value) - 0xAC00
    }

    private static func initial(of character: Character) -> Character { syllable(character).map { initials[$0 / 588] } ?? character }

    private static func jamo(_ character: Character) -> [Character] {
        guard let index = syllable(character) else { return [character] }
        return [initials[index / 588]] + vowels[index % 588 / 28] + finals[index % 28]
    }

    // MARK: 비슷한 말

    private static func related(to word: [Character]) -> Set<String> {
        guard !word.contains(where: isConsonant) else { return [] }
        let word = String(word)
        func ids(_ isMatch: (Substring) -> Bool) -> Set<String> {
            similar.reduce(into: []) { if $1.key.split(separator: " ").contains(where: isMatch) { $0.formUnion($1.value) } }
        }
        let exact = ids { $0 == word }
        guard exact.isEmpty, word.count > 1 else { return exact }
        let starting = ids { $0.hasPrefix(word) }
        if !starting.isEmpty { return starting }
        // 붙여 쓴 말("술한잔")은 아는 낱말로 남김없이 나뉠 때만 찾는다.
        let known = Set(similar.keys.flatMap { $0.split(separator: " ") })
        func pieces(_ rest: Substring) -> [Substring]? {
            if rest.isEmpty { return [] }
            for length in stride(from: rest.count, to: 0, by: -1) {
                let head = rest.prefix(length)
                if known.contains(head), let tail = pieces(rest.dropFirst(length)) { return [head] + tail }
            }
            return nil
        }
        guard let found = pieces(Substring(word)), found.count > 1 else { return [] }
        return ids { found.contains($0) }
    }

    /// 한국어만 있다. 낱말을 더할 때는 InterestCatalog.swift(관심사)와 PlayCatalog.swift(넷이서 할 것)의 id를 쓴다. 두 목록에서 같은 것은 id도 같다.
    private static let similar: [String: [String]] = [
        "술 한잔 안주 혼술": ["wine", "cocktail", "beer", "whisky", "makgeolli", "drinks", "soju", "highball", "chimaek", "izakaya", "pocha", "pub", "sake"],
        "커피 라떼": ["coffee", "homecafe", "barista", "rooftopcafe", "hanokcafe"],
        "빵 케이크 과자": ["bakery", "baking", "dessert", "brunch", "cake", "cakemaking", "donut", "waffle", "yakgwa"],
        "고기 삼겹살": ["bbq", "barbecue", "gopchang", "lamb", "jokbal", "dakgalbi"], "회 스시": ["sushi", "seafood"],
        "라면 국수 파스타 냉면": ["noodles", "ramen", "pasta", "naengmyeon", "pho", "hangangramen"], "치킨 피자 배달": ["latenight", "beer", "chicken", "pizza", "chimaek"],
        "마라 마라탕 불닭": ["spicy", "mala", "hotpot"], "음식 먹방 밥 저녁 점심": ["food", "streetfood", "latenight", "cooking", "spicy", "meal", "marketfood", "oldplace", "buffet"],
        "중국집 짜장면 짬뽕": ["chinese", "dimsum"], "국물 해장": ["gukbap", "hotpot", "shabu", "pho"], "분식": ["tteokbokki", "streetfood", "marketfood"], "아이스크림 빙수 시원한": ["icecream", "bingsu", "naengmyeon"],
        "운동 다이어트": ["gym", "run", "pilates", "yoga", "swimming", "climbing", "tennis", "cycling", "exercise", "running", "badminton"],
        "달리기 조깅 마라톤": ["run", "running", "plogging"], "공놀이 구기": ["soccer", "basketball", "baseball", "tennis", "volleyball", "jokgu", "dodgeball"],
        "보드 겨울": ["snow", "iceskate", "sledding"], "물놀이 여름": ["swimming", "surfing", "beach", "diving", "waterpark", "valley", "paddleboard", "kayak", "wakeboard", "snorkeling"], "댄스": ["dance"],
        "스릴 액티비티 레저": ["gokart", "zipline", "paragliding", "luge", "surfing", "wakeboard", "themepark", "trampoline"],
        "데이트": ["nightview", "show", "movie", "walk", "photobooth", "themepark", "exhibition", "aquarium"],
        "힐링 휴식": ["forest", "sauna", "meditation", "walk", "napping", "hotspring", "botanical"],
        "해외 호캉스 비행기": ["travel"], "놀이동산 테마파크 롤러코스터": ["themepark"], "쇼핑": ["popup", "market", "vintage", "fashion", "shopping", "goodsshop", "outlet"],
        "미술 미술관 박물관": ["show", "drawing", "exhibition", "gallery", "museum", "mediaart"],
        "공예 만들기 원데이클래스 클래스": ["pottery", "knitting", "woodwork", "candle", "ring", "leather", "glass", "tufting", "rattan", "resin", "beads", "keyring", "perfumemaking", "soap"], "레고": ["blocks"],
        "넷플릭스 드라마 티비": ["kdrama", "binge", "variety"], "유튜브 브이로그": ["video", "variety"], "만화": ["webtoon", "anime", "comiccafe"], "공연": ["concert", "musical", "theater", "busking", "performance", "comedy", "ballet", "gugak"],
        "아이돌 덕질 굿즈": ["kpop", "concert", "characterstore", "figureshop", "gacha"], "노래 코노 코인노래방": ["karaoke", "music", "songwriting", "playlist"], "악기 밴드": ["guitar", "piano", "rock", "indiemusic", "band"], "페스티벌 축제": ["musicfest", "festival", "lightfest", "fireworks"],
        "롤 배그 피시방": ["pcgame"], "닌텐도 플스": ["console"], "포켓볼": ["billiards"], "실내 비오는날 비": ["boardgame", "escape", "karaoke", "bowling", "comiccafe", "arcade", "sauna", "movie", "aquarium"],
        "스포츠 야구 축구 응원": ["baseball", "soccerlive", "basketlive", "esports", "sportsbar", "screenbaseball", "batting", "soccer"],
        "책": ["book", "novel", "bookshop", "bookstore", "bookcafe", "bookclub"], "영어 일본어 언어": ["language", "languageexchange"], "공부 스터디": ["language", "book", "coding", "history", "study", "coworking"], "주식 투자 돈 부동산": ["money"], "개발 프로그래밍": ["coding"],
        "옷 코디": ["fashion", "vintage", "shopping", "personalcolor"], "신발 운동화": ["sneakers"], "화장 화장품 뷰티": ["makeup", "skincare", "nail", "personalcolor"], "방꾸미기 집꾸미기": ["interior"],
        "강쥐 댕댕이 멍멍이 반려동물 애완동물 강아지": ["dog", "cat", "smallpets", "dogcafe", "catcafe", "dogwalk"], "냥이 야옹이": ["cat", "catcafe"], "물고기": ["aquarium", "fishing"], "자연": ["forest", "hiking", "camping", "plants", "valley", "botanical", "island"],
        "한강 공원": ["hangang", "hangangramen", "picnic", "cycling", "duckboat", "walk"], "꽃 봄": ["blossom", "flower", "flowermarket", "botanical", "strawberry"], "가을": ["foliage", "palace", "hiking"], "밤 야경": ["nightview", "stargazing", "observatory", "sunset"],
        "운세 점": ["saju", "tarot", "astrology"], "성격": ["mbti", "psychology"], "수다 고민 대화": ["deeptalk", "jokes", "worries", "balancegame"], "집순이 집돌이 집콕": ["homebody", "napping", "binge"],
        "인생네컷 셀카 사진관": ["photobooth", "photo", "selfstudio", "snapshot"], "아이폰 애플 컴퓨터": ["gadgets"], "운전 차": ["drive", "cars", "gokart", "drivein"]
    ]
}

private extension String {
    /// 대소문자, 악센트, 전각과 반각의 차이를 없앤다. 호환 정규화(NFKC)는 쓰지 않는다. 자판이 주는 낱자 "ㅁ"을 다른 글자로 바꿔 버린다.
    /// 일본어 자판은 히라가나로 먼저 써지므로("かふぇ") 가타카나로 맞춘다.
    var folded: String {
        let text = folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current).precomposedStringWithCanonicalMapping
        return text.applyingTransform(.hiraganaToKatakana, reverse: false) ?? text
    }
}
