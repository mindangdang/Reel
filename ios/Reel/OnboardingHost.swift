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
