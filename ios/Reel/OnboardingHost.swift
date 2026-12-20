import SwiftUI

// 온보딩이 바깥에서 빌려 쓰는 것들. 앱 본체를 붙일 때 이 파일과 ReelApp.swift만 바꾸면 된다.

/// 온보딩이 읽고 쓰는 앱 상태. 결과는 OnboardingModel.finish(into:)에서 한 번에 들어온다.
@MainActor
@Observable
final class AppStore {
    enum Phase { case welcome, signup, main }

    var phase: Phase = .welcome
    var me = User(id: "me", name: "", age: 0, gender: .other, colorIndex: 0)
    var phone = ""
    var tagline = ""

    // MARK: 팀

    /// 내가 속한 팀들. 한 사람은 팀을 네 개까지 가질 수 있다(민준님 명세 D-03). 늘 하나 이상 있다.
    var slots: [TeamSlot] = [TeamSlot()]
    /// 지금 보고 있는 팀의 자리. 아래의 inviter·invited·team·plan·match는 모두 이 팀의 것이다.
    var active = 0
    static let teamLimit = 4

    private var index: Int { min(max(active, 0), slots.count - 1) }
    /// 지금 보고 있는 팀의 id. 팀을 바꾸면 화면을 새로 그리는 데 쓴다.
    var activeID: UUID { slots[index].id }

    /// 한 팀이 된 친구(내 팀원). 아직 팀이 아니면 nil이다.
    var inviter: User? {
        get { slots[index].inviter }
        set { slots[index].inviter = newValue }
    }
    /// 내가 이 팀의 호스트인지: 초대를 보낸 쪽이 호스트다. 초대를 받아 들어온 팀이면 거짓.
    var isHost: Bool {
        get { slots[index].isHost }
        set { slots[index].isHost = newValue }
    }
    /// 내가 초대를 보낸 친구들. 아직 아무도 수락하지 않았으면 답장을 기다리는 화면에 보인다.
    var invited: [InvitedFriend] {
        get { slots[index].invited }
        set { slots[index].invited = newValue }
    }
    /// 앱 알림으로 받은, 아직 답하지 않은 초대. 서버가 붙으면 알림을 눌렀을 때 여기에 넣는다.
    var pendingInvite: OnboardingInviter? {
        get { slots[index].pendingInvite }
        set { slots[index].pendingInvite = newValue }
    }
    /// 내가 수락한 초대. 초대한 친구가 수락한 사람 중에서 팀원을 고를 때까지 기다린다.
    var acceptedInvite: OnboardingInviter? {
        get { slots[index].acceptedInvite }
        set { slots[index].acceptedInvite = newValue }
    }
    /// 만든 팀 프로필과 올린 약속
    var team: TeamProfile? {
        get { slots[index].team }
        set { slots[index].team = newValue }
    }
    var plan: TeamPlan? {
        get { slots[index].plan }
        set { slots[index].plan = newValue }
    }
    /// 후보·투표·방의 진행 상태
    var match: MatchProgress {
        get { slots[index].match }
        set { slots[index].match = newValue }
    }

    /// 새 팀 자리를 만들고 그 팀으로 옮긴다. 이미 네 팀이면 만들지 않는다.
    @discardableResult
    func addTeam() -> Bool {
        guard slots.count < Self.teamLimit else { return false }
        slots.append(TeamSlot())
        active = slots.count - 1
        return true
    }

    /// 지금 보고 있는 팀을 지운다. 하나뿐이면 빈 자리로 되돌린다.
    func removeActiveTeam() {
        if slots.count > 1 {
            slots.remove(at: index)
            active = min(active, slots.count - 1)
        } else {
            slots = [TeamSlot()]
            active = 0
        }
    }

    // MARK: 가입 뒤 화면

    /// 참이면 홈(내 팀 목록과 내 정보), 거짓이면 지금 팀의 진행 화면을 보여 준다.
    /// 가입 직후에는 홈이 아니라 팀 흐름부터 보여 준다 (2026-12-18 사용자 결정).
    var showsHome = false
    /// 팀 화면의 시작 로고 애니메이션을 이미 봤는지. 홈에서 팀으로 들어갈 때는 다시 틀지 않는다.
    var didSeeCurtain = false
    /// 후보·방·약속을 맡는 서비스
    let meet: MeetService = MeetBuild.makeService()

    // MARK: 크레딧·모임·차단

    /// 크레딧. 실제 돈으로 사지 않는다(민준님 명세 D-08). 잔액과 기록은 서버가 정본이고 여기 값은 화면용이다.
    /// 가입 환영 크레딧(D-08). 서버가 붙기 전의 출시 빌드에서는 가짜 잔액을 보여 주지 않는다. 서버가 붙으면 잔액과 기록은 서버 값을 쓴다.
    #if DEBUG || REEL_DEMO
    static let welcomeCredits = 100
    #else
    static let welcomeCredits = 0
    #endif
    private static var welcomeLog: [CreditEntry] { welcomeCredits > 0 ? [CreditEntry(title: tr("가입 환영"), amount: welcomeCredits)] : [] }
    var credits = AppStore.welcomeCredits
    var creditLog: [CreditEntry] = AppStore.welcomeLog
    /// 다녀온 모임
    var archive: [MeetRecord] = []
    /// 차단한 사람
    var blocked: [MatchPerson] = []
    /// 함께 팀을 한 친구가 근처에 있을 때 알림을 받을지 (민준님 저장소 이슈 33, 화면 시안)
    var nearbyAlerts = false

    func addCredits(_ amount: Int, title: String) {
        credits += amount
        creditLog.insert(CreditEntry(title: title, amount: amount), at: 0)
    }

    func createTeam(tagline: String) { self.tagline = tagline }

    #if DEBUG
    /// 확인용: 홈 화면을 여러 상태의 팀으로 채운다.
    func loadDemoTeams(count: Int) {
        guard count > 0 else { return }
        let round = DemoMeetService.sampleRound()
        func mate(_ name: String, _ color: Int) -> User { User(id: "friend", name: name, age: 24, gender: .other, colorIndex: color) }
        var made: [TeamSlot] = []
        var first = TeamSlot(inviter: mate("지우", 6), team: TeamProfile(name: "하늘지우"), plan: TeamPlan())
        first.match = MatchProgress(round: round)
        made.append(first)
        var second = TeamSlot(inviter: mate("민서", 2), team: TeamProfile(name: "주말 러닝"), plan: TeamPlan())
        var room = DemoMeetService.room(with: round.teams[1])
        room.plan = MeetPlan(day: Calendar.current.startOfDay(for: .now.addingTimeInterval(2 * 86_400)), place: "합정역", activity: "보드게임 카페",
                             proposer: "c3", agreed: Set(room.everyone), deposited: Set(room.everyone))
        second.match = MatchProgress(room: room)
        made.append(second)
        made.append(TeamSlot(invited: [InvitedFriend(id: "demo-9", name: "서연", isMember: true)]))
        made.append(TeamSlot(inviter: mate("도윤", 4), team: TeamProfile(name: "맛집 탐험대"), plan: TeamPlan()))
        slots = Array(made.prefix(min(count, Self.teamLimit)))
        active = 0
        archive = [MeetRecord(id: "old", teamName: "한강 치맥단", names: ["보리", "하루"], date: .now.addingTimeInterval(-9 * 86_400),
                              place: "여의나루역", activity: "한강 치맥", wantsAgain: true)]
        blocked = [round.teams[2].members[0]]
        creditLog.insert(CreditEntry(title: "만남 참석", amount: MeetPlan.reward), at: 0)
        credits += MeetPlan.reward
    }
    #endif

    /// 로그아웃하거나 계정을 지운 뒤: 이 기기에 남은 내 정보를 비우고 시작 화면으로 간다.
    func signOut() {
        me = User(id: "me", name: "", age: 0, gender: .other, colorIndex: 0)
        phone = ""
        tagline = ""
        slots = [TeamSlot()]
        active = 0
        showsHome = false
        didSeeCurtain = false
        credits = Self.welcomeCredits
        creditLog = Self.welcomeLog
        archive = []
        blocked = []
        nearbyAlerts = false
        phase = .welcome
    }

    /// 시연: 이미 가입한 사람이 로그인했을 때. 서버가 붙으면 저장된 프로필을 불러온다.
    func demoQuickStart() {
        me.name = "하늘"
        me.age = 24
        phase = .main
    }
}

/// 내가 속한 팀 하나의 상태
struct TeamSlot: Identifiable {
    let id = UUID()
    var inviter: User?
    /// 초대를 보낸 쪽이 호스트다(2026-12-20 사용자 결정). 첫 약속(팀 이름·할 것·장소)은 호스트가 정한다.
    var isHost = true
    var invited: [InvitedFriend] = []
    var pendingInvite: OnboardingInviter?
    var acceptedInvite: OnboardingInviter?
    var team: TeamProfile?
    var plan: TeamPlan?
    var match = MatchProgress()
}

/// 약속을 올린 뒤의 진행 상태: 받은 후보, 낸 투표, 열린 방
struct MatchProgress: Equatable {
    /// 받은 후보 묶음. 아직 오지 않았으면 nil이고, 왔는데 teams가 비어 있으면 이번에는 맞는 팀이 없었던 것이다.
    var round: CandidateRound?
    /// 내가 낸 투표. 아직 내지 않았으면 nil이다(아무도 고르지 않고 내면 빈 묶음).
    var myPicks: Set<String>?
    /// 팀원이 낸 투표. 아직이면 nil.
    var matePicks: Set<String>?
    /// 지난 묶음이 이어지지 않았다.
    var missed = false
    /// 열린 방
    var room: MeetRoom?
}

enum Gender: String, CaseIterable, Identifiable {
    // 서버의 성별 값(여성·남성·기타)에 맞춘 것이다.
    case male, female, other
    var id: String { rawValue }
    var label: String {
        switch self { case .male: "남성"; case .female: "여성"; case .other: "기타" }
    }
}

struct User: Identifiable, Hashable {
    let id: String
    var name: String
    var age: Int
    var gender: Gender
    var interests: [String] = []
    var bio = ""
    var colorIndex: Int
    var photo: UIImage?
    /// 선택 정보. 가입 마지막 단계에서 적거나 건너뛰고, 프로필 탭에서 채운다 (2026-12-18 사용자 요청).
    var height: Int? = nil
    var mbti: String? = nil
    /// none · sometimes · often
    var drinking: String? = nil
    var smoking: String? = nil
    var job: String = ""
    var school: String = ""
    /// 가입 마지막 단계나 프로필 탭에서 적는 나머지 선택 정보
    var major: String = ""
    /// PersonTrait의 id, 3개까지
    var traits: [String] = []
    /// none · sometimes · often
    var exercise: String? = nil
    /// 반려동물 none · sometimes(좋아함) · often(키움), 연락 none(필요할 때만) · sometimes · often, 주말 none(집) · sometimes(반반) · often(밖)
    var pets: String? = nil
    var texting: String? = nil
    var weekend: String? = nil
    /// "친구들이 말하는 나"에 적은 한 줄
    var friendsSay: String = ""
    /// 연결한 소셜 미디어. 키는 SocialKind의 rawValue, 값은 @ 없는 아이디.
    var socials: [String: String] = [:]
    /// 프로필 사진이 AI로 만든 것이면 "AI로 생성된 프로필" 표시를 붙인다.
    var photoIsAI: Bool = false
}

enum PersonPalette {
    private static let colors: [Color] = [.yellow, .orange, .red, .pink, .purple, .indigo, .blue, .green]
    static func color(at index: Int) -> Color { colors[((index % colors.count) + colors.count) % colors.count] }
}

extension Animation {
    static let rState = Animation.smooth(duration: 0.26)
}

@MainActor
enum Haptic {
    static func light() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func medium() { UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.76) }
    static func select() { UISelectionFeedbackGenerator().selectionChanged() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

/// 덜 채우고 "다음"을 눌렀을 때 버튼이 좌우로 흔들린다.
struct ProfileSetupNextButtonShakeEffect: GeometryEffect {
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 7 * sin(animatableData * .pi * 6), y: 0))
    }
}
