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
    /// 초대한 친구. 초대를 건너뛰면 nil이다.
    var inviter: User?
    var tagline = ""
    /// 내가 초대를 보낸 친구들. 아직 아무도 수락하지 않았으면 답장을 기다리는 화면에 보인다.
    var invited: [InvitedFriend] = []
    /// 앱 알림으로 받은, 아직 답하지 않은 초대. 서버가 붙으면 알림을 눌렀을 때 여기에 넣는다.
    var pendingInvite: OnboardingInviter?
    /// 내가 수락한 초대. 초대한 친구가 수락한 사람 중에서 팀원을 고를 때까지 기다린다.
    var acceptedInvite: OnboardingInviter?
    /// 만든 팀 프로필과 올린 약속
    var team: TeamProfile?
    var plan: TeamPlan?

    func createTeam(tagline: String) { self.tagline = tagline }

    /// 시연: 이미 가입한 사람이 로그인했을 때. 서버가 붙으면 저장된 프로필을 불러온다.
    func demoQuickStart() {
        me.name = "하늘"
        me.age = 24
        phase = .main
    }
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
