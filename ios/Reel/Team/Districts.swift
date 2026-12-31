import CoreLocation
import Foundation

/// 우리나라의 구·시·군 이름. 끝 글자만 보면 "홍대입구"와 "동탄신도시"도 구·시로 보여서, 약속에 적은 이름은 이 목록과 맞춰 본다.
/// 목록에 없는 새 이름이라도 지도의 추천에서 고르면 쓸 수 있다(PlanPlaceView).
enum Districts {
    static let all: Set<String> = Set("""
    종로구 중구 용산구 성동구 광진구 동대문구 중랑구 성북구 강북구 도봉구 노원구 은평구 서대문구 마포구 양천구 강서구 구로구 금천구 영등포구 동작구 관악구 서초구 강남구 송파구 강동구
    서구 동구 남구 북구 영도구 부산진구 동래구 해운대구 사하구 금정구 연제구 수영구 사상구 기장군
    수성구 달서구 달성군 군위군
    미추홀구 연수구 남동구 부평구 계양구 제물포구 영종구 검단구 서해구 강화군 옹진군
    광산구 유성구 대덕구 울주군 세종시 세종특별자치시
    수원시 성남시 의정부시 안양시 부천시 광명시 평택시 동두천시 안산시 고양시 과천시 구리시 남양주시 오산시 시흥시 군포시 의왕시 하남시 용인시 파주시 이천시 안성시 김포시 화성시 광주시 양주시 포천시 여주시 연천군 가평군 양평군
    장안구 권선구 팔달구 영통구 수정구 중원구 분당구 만안구 동안구 원미구 소사구 오정구 상록구 단원구 덕양구 일산동구 일산서구 처인구 기흥구 수지구 만세구 효행구 병점구 동탄구
    춘천시 원주시 강릉시 동해시 태백시 속초시 삼척시 홍천군 횡성군 영월군 평창군 정선군 철원군 화천군 양구군 인제군 고성군 양양군
    청주시 충주시 제천시 보은군 옥천군 영동군 증평군 진천군 괴산군 음성군 단양군 상당구 서원구 흥덕구 청원구
    천안시 공주시 보령시 아산시 서산시 논산시 계룡시 당진시 금산군 부여군 서천군 청양군 홍성군 예산군 태안군 동남구 서북구
    전주시 군산시 익산시 정읍시 남원시 김제시 완주군 진안군 무주군 장수군 임실군 순창군 고창군 부안군 완산구 덕진구
    목포시 여수시 순천시 나주시 광양시 담양군 곡성군 구례군 고흥군 보성군 화순군 장흥군 강진군 해남군 영암군 무안군 함평군 영광군 장성군 완도군 진도군 신안군
    포항시 경주시 김천시 안동시 구미시 영주시 영천시 상주시 문경시 경산시 의성군 청송군 영양군 영덕군 청도군 고령군 성주군 칠곡군 예천군 봉화군 울진군 울릉군
    창원시 진주시 통영시 사천시 김해시 밀양시 거제시 양산시 의령군 함안군 창녕군 남해군 하동군 산청군 함양군 거창군 합천군 의창구 성산구 마산합포구 마산회원구 진해구
    제주시 서귀포시
    """.split(whereSeparator: \.isWhitespace).map(String.init))
}

// MARK: - 다른 나라 말 화면의 동네 이름

/// 저장하는 값, 서버에 보내는 값, 지도에서 찾는 이름은 늘 한국어다("마포구"). 다른 나라 말 화면에서 보여 줄 때만 로마자로 적는다("Mapo-gu").
extension Districts {
    static var usesKorean: Bool { AppLanguage.shared.isKorean }

    /// 화면에 보이는 이름. 표에 없는 곳은 한국어 이름 그대로 둔다.
    static func shown(_ name: String) -> String { usesKorean ? name : roman(name) ?? name }

    /// 로마자 이름. 표에 없으면 nil이다.
    static func roman(_ name: String) -> String? { latin[name] }

    /// 큰 글자로 보이는 짧은 이름: "Mapo-gu"에서 "Mapo"만
    static func short(_ name: String) -> String { shown(name).split(separator: "-").first.map(String.init) ?? name }

    /// 적은 글자가 로마자로 적은 동네 이름이면 한국어 이름으로, 아니면 그대로 돌려준다. "mapo-gu"와 "Mapo gu"를 같게 본다.
    static func stored(_ typed: String) -> String {
        korean[key(typed)] ?? typed
    }

    /// 이 글자로 시작하는 서울의 구. 한국어와 로마자를 모두 찾는다.
    static func seoul(startingWith typed: String) -> [String] {
        let plain = key(typed)
        return RegionStepView.seoulDistricts.filter { $0.hasPrefix(typed) || !plain.isEmpty && key(latin[$0] ?? "").hasPrefix(plain) }
    }

    private static func key(_ text: String) -> String { text.lowercased().filter { $0.isASCII && $0.isLetter } }

    /// 로마자로 적은 이름에서 한국어 이름을 찾는 표. 세종처럼 표기가 겹치면 짧은 이름을 쓴다.
    private static let korean: [String: String] = Dictionary(latin.map { (key($0.value), $0.key) }, uniquingKeysWith: { $0.count <= $1.count ? $0 : $1 })

    /// `all`의 이름을 국어의 로마자 표기법대로 적은 것(공식 영문 이름과 같다)
    private static let latin: [String: String] = [
        "종로구": "Jongno-gu", "중구": "Jung-gu", "용산구": "Yongsan-gu", "성동구": "Seongdong-gu", "광진구": "Gwangjin-gu", "동대문구": "Dongdaemun-gu",
        "중랑구": "Jungnang-gu", "성북구": "Seongbuk-gu", "강북구": "Gangbuk-gu", "도봉구": "Dobong-gu", "노원구": "Nowon-gu", "은평구": "Eunpyeong-gu",
        "서대문구": "Seodaemun-gu", "마포구": "Mapo-gu", "양천구": "Yangcheon-gu", "강서구": "Gangseo-gu", "구로구": "Guro-gu", "금천구": "Geumcheon-gu",
        "영등포구": "Yeongdeungpo-gu", "동작구": "Dongjak-gu", "관악구": "Gwanak-gu", "서초구": "Seocho-gu", "강남구": "Gangnam-gu", "송파구": "Songpa-gu",
        "강동구": "Gangdong-gu", "서구": "Seo-gu", "동구": "Dong-gu", "남구": "Nam-gu", "북구": "Buk-gu", "영도구": "Yeongdo-gu",
        "부산진구": "Busanjin-gu", "동래구": "Dongnae-gu", "해운대구": "Haeundae-gu", "사하구": "Saha-gu", "금정구": "Geumjeong-gu", "연제구": "Yeonje-gu",
        "수영구": "Suyeong-gu", "사상구": "Sasang-gu", "기장군": "Gijang-gun", "수성구": "Suseong-gu", "달서구": "Dalseo-gu", "달성군": "Dalseong-gun",
        "군위군": "Gunwi-gun", "미추홀구": "Michuhol-gu", "연수구": "Yeonsu-gu", "남동구": "Namdong-gu", "부평구": "Bupyeong-gu", "계양구": "Gyeyang-gu",
        "제물포구": "Jemulpo-gu", "영종구": "Yeongjong-gu", "검단구": "Geomdan-gu", "서해구": "Seohae-gu", "강화군": "Ganghwa-gun", "옹진군": "Ongjin-gun",
        "광산구": "Gwangsan-gu", "유성구": "Yuseong-gu", "대덕구": "Daedeok-gu", "울주군": "Ulju-gun", "세종시": "Sejong-si", "세종특별자치시": "Sejong-si",
        "수원시": "Suwon-si", "성남시": "Seongnam-si", "의정부시": "Uijeongbu-si", "안양시": "Anyang-si", "부천시": "Bucheon-si", "광명시": "Gwangmyeong-si",
        "평택시": "Pyeongtaek-si", "동두천시": "Dongducheon-si", "안산시": "Ansan-si", "고양시": "Goyang-si", "과천시": "Gwacheon-si", "구리시": "Guri-si",
        "남양주시": "Namyangju-si", "오산시": "Osan-si", "시흥시": "Siheung-si", "군포시": "Gunpo-si", "의왕시": "Uiwang-si", "하남시": "Hanam-si",
        "용인시": "Yongin-si", "파주시": "Paju-si", "이천시": "Icheon-si", "안성시": "Anseong-si", "김포시": "Gimpo-si", "화성시": "Hwaseong-si",
        "광주시": "Gwangju-si", "양주시": "Yangju-si", "포천시": "Pocheon-si", "여주시": "Yeoju-si", "연천군": "Yeoncheon-gun", "가평군": "Gapyeong-gun",
        "양평군": "Yangpyeong-gun", "장안구": "Jangan-gu", "권선구": "Gwonseon-gu", "팔달구": "Paldal-gu", "영통구": "Yeongtong-gu", "수정구": "Sujeong-gu",
        "중원구": "Jungwon-gu", "분당구": "Bundang-gu", "만안구": "Manan-gu", "동안구": "Dongan-gu", "원미구": "Wonmi-gu", "소사구": "Sosa-gu",
        "오정구": "Ojeong-gu", "상록구": "Sangnok-gu", "단원구": "Danwon-gu", "덕양구": "Deogyang-gu", "일산동구": "Ilsandong-gu", "일산서구": "Ilsanseo-gu",
        "처인구": "Cheoin-gu", "기흥구": "Giheung-gu", "수지구": "Suji-gu", "만세구": "Manse-gu", "효행구": "Hyohaeng-gu", "병점구": "Byeongjeom-gu",
        "동탄구": "Dongtan-gu", "춘천시": "Chuncheon-si", "원주시": "Wonju-si", "강릉시": "Gangneung-si", "동해시": "Donghae-si", "태백시": "Taebaek-si",
        "속초시": "Sokcho-si", "삼척시": "Samcheok-si", "홍천군": "Hongcheon-gun", "횡성군": "Hoengseong-gun", "영월군": "Yeongwol-gun", "평창군": "Pyeongchang-gun",
        "정선군": "Jeongseon-gun", "철원군": "Cheorwon-gun", "화천군": "Hwacheon-gun", "양구군": "Yanggu-gun", "인제군": "Inje-gun", "고성군": "Goseong-gun",
        "양양군": "Yangyang-gun", "청주시": "Cheongju-si", "충주시": "Chungju-si", "제천시": "Jecheon-si", "보은군": "Boeun-gun", "옥천군": "Okcheon-gun",
        "영동군": "Yeongdong-gun", "증평군": "Jeungpyeong-gun", "진천군": "Jincheon-gun", "괴산군": "Goesan-gun", "음성군": "Eumseong-gun", "단양군": "Danyang-gun",
        "상당구": "Sangdang-gu", "서원구": "Seowon-gu", "흥덕구": "Heungdeok-gu", "청원구": "Cheongwon-gu", "천안시": "Cheonan-si", "공주시": "Gongju-si",
        "보령시": "Boryeong-si", "아산시": "Asan-si", "서산시": "Seosan-si", "논산시": "Nonsan-si", "계룡시": "Gyeryong-si", "당진시": "Dangjin-si",
        "금산군": "Geumsan-gun", "부여군": "Buyeo-gun", "서천군": "Seocheon-gun", "청양군": "Cheongyang-gun", "홍성군": "Hongseong-gun", "예산군": "Yesan-gun",
        "태안군": "Taean-gun", "동남구": "Dongnam-gu", "서북구": "Seobuk-gu", "전주시": "Jeonju-si", "군산시": "Gunsan-si", "익산시": "Iksan-si",
        "정읍시": "Jeongeup-si", "남원시": "Namwon-si", "김제시": "Gimje-si", "완주군": "Wanju-gun", "진안군": "Jinan-gun", "무주군": "Muju-gun",
        "장수군": "Jangsu-gun", "임실군": "Imsil-gun", "순창군": "Sunchang-gun", "고창군": "Gochang-gun", "부안군": "Buan-gun", "완산구": "Wansan-gu",
        "덕진구": "Deokjin-gu", "목포시": "Mokpo-si", "여수시": "Yeosu-si", "순천시": "Suncheon-si", "나주시": "Naju-si", "광양시": "Gwangyang-si",
        "담양군": "Damyang-gun", "곡성군": "Gokseong-gun", "구례군": "Gurye-gun", "고흥군": "Goheung-gun", "보성군": "Boseong-gun", "화순군": "Hwasun-gun",
        "장흥군": "Jangheung-gun", "강진군": "Gangjin-gun", "해남군": "Haenam-gun", "영암군": "Yeongam-gun", "무안군": "Muan-gun", "함평군": "Hampyeong-gun",
        "영광군": "Yeonggwang-gun", "장성군": "Jangseong-gun", "완도군": "Wando-gun", "진도군": "Jindo-gun", "신안군": "Sinan-gun", "포항시": "Pohang-si",
        "경주시": "Gyeongju-si", "김천시": "Gimcheon-si", "안동시": "Andong-si", "구미시": "Gumi-si", "영주시": "Yeongju-si", "영천시": "Yeongcheon-si",
        "상주시": "Sangju-si", "문경시": "Mungyeong-si", "경산시": "Gyeongsan-si", "의성군": "Uiseong-gun", "청송군": "Cheongsong-gun", "영양군": "Yeongyang-gun",
        "영덕군": "Yeongdeok-gun", "청도군": "Cheongdo-gun", "고령군": "Goryeong-gun", "성주군": "Seongju-gun", "칠곡군": "Chilgok-gun", "예천군": "Yecheon-gun",
        "봉화군": "Bonghwa-gun", "울진군": "Uljin-gun", "울릉군": "Ulleung-gun", "창원시": "Changwon-si", "진주시": "Jinju-si", "통영시": "Tongyeong-si",
        "사천시": "Sacheon-si", "김해시": "Gimhae-si", "밀양시": "Miryang-si", "거제시": "Geoje-si", "양산시": "Yangsan-si", "의령군": "Uiryeong-gun",
        "함안군": "Haman-gun", "창녕군": "Changnyeong-gun", "남해군": "Namhae-gun", "하동군": "Hadong-gun", "산청군": "Sancheong-gun", "함양군": "Hamyang-gun",
        "거창군": "Geochang-gun", "합천군": "Hapcheon-gun", "의창구": "Uichang-gu", "성산구": "Seongsan-gu", "마산합포구": "Masanhappo-gu", "마산회원구": "Masanhoewon-gu",
        "진해구": "Jinhae-gu", "제주시": "Jeju-si", "서귀포시": "Seogwipo-si"
    ]
}

// MARK: - 서울의 구가 있는 자리

/// 지도에 묻지 않고도 바로 보여 줄 수 있게, 구의 한가운데쯤 되는 자리를 적어 둔다. 지도에 이름을 적고 보여 주는 데만 쓴다.
extension Districts {
    static let seoulCenter = CLLocationCoordinate2D(latitude: 37.5535, longitude: 126.9810)

    static func spot(_ name: String) -> CLLocationCoordinate2D? {
        spots[name].map { CLLocationCoordinate2D(latitude: $0.0, longitude: $0.1) }
    }

    private static let spots: [String: (Double, Double)] = [
        "종로구": (37.5950, 126.9770), "중구": (37.5600, 126.9960), "용산구": (37.5310, 126.9800), "성동구": (37.5510, 127.0410),
        "광진구": (37.5460, 127.0860), "동대문구": (37.5820, 127.0550), "중랑구": (37.5980, 127.0930), "성북구": (37.6060, 127.0180),
        "강북구": (37.6440, 127.0110), "도봉구": (37.6690, 127.0320), "노원구": (37.6520, 127.0750), "은평구": (37.6190, 126.9270),
        "서대문구": (37.5780, 126.9390), "마포구": (37.5600, 126.9080), "양천구": (37.5250, 126.8550), "강서구": (37.5610, 126.8230),
        "구로구": (37.4940, 126.8560), "금천구": (37.4600, 126.9010), "영등포구": (37.5220, 126.9100), "동작구": (37.4990, 126.9510),
        "관악구": (37.4670, 126.9450), "서초구": (37.4730, 127.0310), "강남구": (37.4970, 127.0630), "송파구": (37.5050, 127.1150),
        "강동구": (37.5500, 127.1470)
    ]
}
