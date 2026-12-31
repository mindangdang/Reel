import Foundation

// 넷이서 할 것의 목록 (2026-12-31 사용자: "이런 항목은 진짜 많이 만들어서 최대한 다양하게 나오게 그리고 검색도 할 수 있게").
// 이름은 Activities.xcstrings에서 id로 찾는다(10개 언어). 서버가 정해 둔 열두 가지(MeetActivity.Kind)는 앱의 문구 파일에 이름이 있다.
// 관심사(InterestCatalog)와 같은 것은 id도 같아서, 비슷한 말 찾기(InterestSearch)를 함께 쓴다.

enum PlayCatalog {
    struct Section: Identifiable {
        let id: String
        let symbol: String
        /// 이 분야가 딸린 서버의 활동 코드. 다른 코드에 딸린 놀거리는 `others`에 적는다.
        let kind: MeetActivity.Kind
        let items: [String]
        var label: String { PlayCatalog.name(of: "cat." + id) }
        /// 분야 이름으로 쓰는 큰 글자
        var word: String {
            switch id {
            case "eat": bigLabel("맛있는거")
            case "cafe": bigLabel("카페투어")
            case "drink": bigLabel("한잔하기")
            case "play": bigLabel("게임한판")
            case "active": bigLabel("몸쓰는거")
            case "out": bigLabel("놀러가기")
            case "watch": bigLabel("전시공연")
            case "make": bigLabel("배우는거")
            case "shop": bigLabel("구경하기")
            default: bigLabel("일상수다")
            }
        }
    }

    static func name(of id: String) -> String {
        String(localized: String.LocalizationValue(id), table: "Activities", bundle: AppLanguage.shared.bundle, locale: AppLanguage.shared.locale)
    }

    /// 이 놀거리가 딸린 서버의 활동 코드와 분야의 그림. 목록에 없으면 nil이다.
    static func place(of id: String) -> (kind: MeetActivity.Kind, symbol: String)? { places[id] }
    private static let places: [String: (kind: MeetActivity.Kind, symbol: String)] = {
        var made: [String: (kind: MeetActivity.Kind, symbol: String)] = [:]
        for section in all { for id in section.items { made[id] = (section.kind, section.symbol) } }
        for (kind, ids) in others { for id in ids { made[id]?.kind = kind } }
        return made
    }()

    static let all = [
        // 먹으러 가기
        Section(id: "eat", symbol: "fork.knife", kind: .meal, items: [
            "meal", "food", "bbq", "chicken", "tteokbokki", "pizza", "gopchang", "sushi", "mala", "pasta", "burger", "brunch",
            "spicy", "hotpot", "shabu", "lamb", "clams", "seafood", "dakgalbi", "jokbal", "ramen", "noodles", "naengmyeon",
            "pho", "gukbap", "tonkatsu", "curry", "taco", "dimsum", "chinese", "hanjeongsik", "buffet", "streetfood",
            "marketfood", "oldplace", "latenight", "vegan"
        ]),
        // 카페와 디저트
        Section(id: "cafe", symbol: "cup.and.saucer.fill", kind: .coffee, items: [
            "coffee", "dessert", "bakery", "bingsu", "cake", "icecream", "donut", "waffle", "rooftopcafe", "hanokcafe",
            "oceancafe", "comiccafe", "bookcafe", "dogcafe", "catcafe", "tea", "afternoontea", "yakgwa", "convenience"
        ]),
        // 한잔하기
        Section(id: "drink", symbol: "wineglass.fill", kind: .drinks, items: [
            "drinks", "chimaek", "beer", "highball", "wine", "cocktail", "soju", "makgeolli", "whisky", "sake", "izakaya",
            "pocha", "pub", "rooftopbar", "lpbar", "jazzbar", "traditionaldrink", "zeroproof"
        ]),
        // 실내 놀거리
        Section(id: "play", symbol: "dice.fill", kind: .boardgame, items: [
            "boardgame", "escape", "karaoke", "bowling", "arcade", "billiards", "darts", "photobooth", "claw", "mafia",
            "mystery", "murder", "cards", "quiz", "puzzle", "chess", "mahjong", "trpg", "pcgame", "console", "vr",
            "screenbaseball", "screengolf", "batting", "shooting", "archery", "trampoline", "ragerom", "sauna", "tarot", "saju"
        ]),
        // 몸 쓰기
        Section(id: "active", symbol: "figure.run", kind: .exercise, items: [
            "exercise", "running", "climbing", "hiking", "cycling", "badminton", "tennis", "pingpong", "soccer", "basketball",
            "volleyball", "jokgu", "dodgeball", "squash", "frisbee", "jumprope", "iceskate", "rollerskate", "skate", "snow",
            "swimming", "surfing", "paddleboard", "kayak", "wakeboard", "snorkeling", "diving", "yoga", "pilates", "gym",
            "boxing", "dance", "golf", "horseriding", "gokart", "zipline", "paragliding", "plogging"
        ]),
        // 밖에서 놀기
        Section(id: "out", symbol: "map.fill", kind: .walk, items: [
            "walk", "picnic", "hangang", "hangangramen", "drive", "nightview", "themepark", "beach", "daytrip", "travel",
            "palace", "alley", "fortresswalk", "forest", "sunset", "sunrise", "stargazing", "blossom", "foliage", "zoo",
            "aquarium", "botanical", "strawberry", "camping", "glamping", "barbecue", "valley", "island", "fishing", "cruise",
            "duckboat", "cablecar", "observatory", "citybus", "waterpark", "hotspring", "luge", "sledding", "festival"
        ]),
        // 보러 가기
        Section(id: "watch", symbol: "theatermasks.fill", kind: .performance, items: [
            "exhibition", "performance", "culture", "movie", "musical", "theater", "concert", "musicfest", "comedy", "busking",
            "museum", "gallery", "mediaart", "indiefilm", "drivein", "jazz", "classical", "opera", "ballet", "gugak", "magic",
            "circus", "baseball", "soccerlive", "basketlive", "esports", "sportsbar", "fireworks", "lightfest", "starcenter"
        ]),
        // 만들고 배우기
        Section(id: "make", symbol: "paintpalette.fill", kind: .culture, items: [
            "cooking", "baking", "cakemaking", "pottery", "ring", "perfumemaking", "drawing", "drawingcafe", "candle",
            "flower", "leather", "glass", "tufting", "rattan", "resin", "beads", "keyring", "soap", "terrarium", "woodwork",
            "knitting", "lettering", "diary", "phonecase", "blocks", "cocktailclass", "barista", "makgeolliclass", "kimchi",
            "guitar", "band", "video"
        ]),
        // 구경하고 찍기
        Section(id: "shop", symbol: "camera.fill", kind: .photo, items: [
            "photo", "film", "selfstudio", "snapshot", "hanbok", "popup", "shopping", "vintage", "market", "goodsshop",
            "characterstore", "gacha", "figureshop", "sneakers", "bookshop", "bookstore", "recordshop", "stationery",
            "perfumeshop", "personalcolor", "nail", "flowermarket", "outlet"
        ]),
        // 이야기 나누기
        Section(id: "talk", symbol: "text.bubble.fill", kind: .coffee, items: [
            "deeptalk", "worries", "mbti", "balancegame", "liargame", "playlist", "bookclub", "study", "coworking",
            "languageexchange", "dogwalk", "volunteering", "shelter", "meditation", "bucketlist"
        ])
    ]

    /// 분야와 다른 서버 코드에 딸린 놀거리
    private static let others: [MeetActivity.Kind: [String]] = [
        .culture: [
            "karaoke", "ragerom", "sauna", "tarot", "saju", "movie", "indiefilm", "drivein", "baseball", "soccerlive",
            "basketlive", "esports", "sportsbar", "fireworks", "lightfest", "starcenter", "popup", "shopping", "vintage",
            "market", "goodsshop", "characterstore", "gacha", "figureshop", "sneakers", "bookshop", "bookstore", "recordshop",
            "stationery", "perfumeshop", "personalcolor", "nail", "flowermarket", "outlet", "bookclub", "volunteering",
            "shelter", "meditation", "bucketlist"
        ],
        .exercise: [
            "bowling", "billiards", "screenbaseball", "screengolf", "batting", "shooting", "archery", "trampoline"
        ],
        .photo: [
            "photobooth"
        ],
        .picnic: [
            "hangang", "hangangramen", "camping", "glamping", "barbecue", "valley"
        ],
        .exhibition: [
            "museum", "gallery", "mediaart"
        ],
        .boardgame: [
            "balancegame", "liargame"
        ],
        .walk: [
            "dogwalk"
        ]
    ]
}
