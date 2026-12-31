#if DEBUG || REEL_DEMO
import Foundation

/// 시연 자료의 글. 한국어 화면에서는 적은 그대로, 다른 나라 말 화면에서는 영어로 보여 준다.
/// 진짜 사람이 쓴 글이 아니라 앱이 넣어 둔 견본이라, 화면 언어와 맞지 않으면 어색하다. 출시 앱에는 들어가지 않는다.
/// 이름은 큰 글자 칸에 다 들어가게 여섯 글자를 넘기지 않는다.
func demo(_ text: String) -> String {
    Locale.current.language.languageCode?.identifier == "ko" ? text : demoEnglish[text] ?? text
}

private let demoEnglish: [String: String] = [
    // 이름
    "하늘": "Sky", "지우": "Jiwoo", "민서": "Minseo", "서연": "Sora", "도윤": "Doyun", "하준": "Hajun", "여름": "Summer", "도토리": "Acorn",
    "보리": "Bori", "하루": "Haru", "단비": "Danbi", "새벽": "Dawn", "모카": "Mocha", "우주": "Cosmo", "레몬": "Lemon", "파도": "Wave",
    "소담": "Sodam", "단풍": "Maple", "마루": "Maru", "자두": "Plum", "봄": "Bom", "구름": "Cloud", "라온": "Raon", "밤톨": "Nutty",
    "준호": "Junho", "다은": "Daeun", "유나": "Yuna", "수아": "Sua", "태오": "Theo", "동네친구": "Eunsu",
    // 팀
    "하늘지우": "Skywoo", "지우네": "Jiwoos", "성수동 단짝": "Besties", "보드게임 원정대": "Dice Crew", "주말 산책": "Slow Walk", "주말 러닝": "Run Club",
    "맛집 탐험대": "Foodies", "보드게임 모임": "Board Night", "한강 치맥단": "River Picnic", "퇴근 후 한잔": "After Work", "놀이공원 오픈런": "Coaster",
    "책갈피": "Pages", "볼링 초보단": "Gutter Ball", "필름 두 롤": "Two Rolls", "러닝 말고 치킨": "Chicken Run",
    "맛집이면 어디든 가요": "We'll go anywhere for good food", "져도 웃는 팀": "We laugh even when we lose", "천천히 걷고 오래 얘기해요": "Slow walks, long talks",
    "가볍게 마시고 일찍 헤어져요": "A light drink, home early", "문 열기 전에 줄 서 있는 팀": "In line before the gates open", "책 얘기하다 해 지는 팀": "We talk books till sunset",
    "둘 다 진짜 못 쳐요": "We're both truly terrible", "사진 찍어 주는 거 좋아해요": "We love taking photos of people", "뛰다가 결국 치킨 먹어요": "Every run ends in fried chicken",
    "맛있는 거 먹으러 가요": "Let's go eat something good", "하고 싶은 것이 비슷해요": "You want to do similar things",
    // 한 줄 소개
    "맛집 지도 채우는 게 취미예요": "Filling up my food map", "주말엔 한강에서 러닝해요": "Weekend runs by the Han River", "영화 보고 수다 떠는 걸 좋아해요": "Movies, then talking about them",
    "게임은 져도 재밌게 해요": "Losing at games is fun too", "주말엔 새로 생긴 카페를 찾아다녀요": "Weekends are for trying new cafés", "필름 카메라 들고 다녀요": "Always carrying a film camera",
    "빵집 도장 깨기 중": "Working through every bakery", "노포 찾아다니는 게 취미예요": "Hunting for old-school diners", "조용한 술집을 많이 알아요": "I know all the quiet bars",
    "무서운 건 다 타요": "I ride all the scary ones", "간식 담당이에요": "In charge of snacks", "한 달에 네 권쯤 읽어요": "About four books a month", "독립서점 도장 모으는 중": "Collecting indie bookshops",
    "점수는 두 자리가 목표예요": "Aiming for a two-digit score", "떡볶이는 매운맛만 먹어요": "Only the spicy tteokbokki", "필름 카메라 세 대 있어요": "I own three film cameras",
    "하늘 사진만 천 장": "A thousand photos of the sky", "한강에서 3km만 뛰어요": "Just 3 km by the river", "치킨은 무조건 반반": "Half and half, always",
    // 좋아하는 것과 할 것
    "맛집": "Food", "전시": "Exhibitions", "산책": "Walks", "러닝": "Running", "음악": "Music", "사진": "Photos", "커피": "Coffee", "영화": "Movies", "책": "Books",
    "게임": "Games", "디저트": "Dessert", "여행": "Travel", "성수 카페 투어": "Seongsu café tour", "한강 치맥": "Chicken & beer by the river", "보드게임 카페": "Board game café",
    "방탈출": "Escape room", "전시 보고 저녁": "Exhibition, then dinner", "카페에서 수다": "Chat at a café", "만남 참석": "Showed up", "여의나루역": "Yeouinaru Station",
    // 대화와 오늘의 일상
    "안녕하세요! 반가워요": "Hi! Nice to meet you", "안녕하세요~ 저희도 반가워요": "Hey, nice to meet you too", "벌써 기대돼요 ㅎㅎ": "Already looking forward to it", "우리 뭐 할지부터 골라 봐요!": "Let's pick what to do first!",
    "안녕하세요! 매칭돼서 반가워요": "Hi! So glad we matched", "저희 둘 다 성수 자주 가요": "We're both in Seongsu a lot", "안녕하세요!": "Hi!", "저희도 성수 좋아해요 ㅎㅎ": "We love Seongsu too",
    "카페 투어 어때요?": "How about a café tour?", "좋아요 좋아요": "Yes, yes", "한강 치맥도 좋은데 고민되네요": "Chicken by the river sounds good too, hmm", "저는 둘 다 골라 놓을게요!": "I'll pick both!",
    "퇴근길 노을": "Sunset on the way home", "오늘 점심은 마라탕": "Malatang for lunch", "러닝 5km 완료": "5 km done",
    // 내 정보
    "한국대학교": "Hangang University", "시각디자인": "Visual design", "디자이너": "Designer", "리액션이 큰 사람": "Has the best reactions", "잘 들어줘요": "Great listener"
]
#endif
