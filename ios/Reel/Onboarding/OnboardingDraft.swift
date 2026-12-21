import SwiftUI

// 가입 도중 앱을 껐다 켜도 이어서 할 수 있게, 적던 내용을 이 기기에만 남긴다 (2026-12-20).
// 한 단계 넘어갈 때마다 저장하고, 가입을 마치거나 처음부터 다시 시작하거나 계정을 지우면 지운다. 일주일이 지난 것은 버린다.
// 서버가 붙으면 본인인증·얼굴 확인 결과는 서버가 기억하는 값이 정본이다. 여기 남긴 값은 화면을 이어 주는 데만 쓴다.

struct OnboardingDraft: Codable {
    var savedAt = Date.now
    var provider: String
    var path: [Int]
    var countryID: String
    var phone: String
    var verifiedAge: Int?
    var birthDate: Date?
    var ageIsSelfReported: Bool
    var isFaceVerified: Bool
    var hasPhoto: Bool
    var photoIsAI: Bool
    var region: String
    var nickname: String
    var gender: String?
    var bio: String
    var interests: [String]
    var acceptsMarketing: Bool
    var height: Int?
    var mbti: [String]
    /// drinking·smoking·exercise·pets·texting·weekend → Habit의 rawValue
    var habits: [String: String]
    var school: String
    var major: String
    var job: String
    var traits: [String]
    var friendsSay: String
    var socials: [String: String]
    var isRegistered: Bool
    /// 초대 링크로 들어온 사람이면 초대한 친구(사진은 남기지 않는다)
    var inviterToken: String?
    var inviterName: String?
}

extension OnboardingModel {
    static let draftKey = "reel.onboarding.draft"
    /// 남겨 둔 내용을 쓸 수 있는 기간
    static let draftLife: TimeInterval = 7 * 86_400

    /// 확인용 실행 인자(`-onboarding`, `-step` 등)로 켰을 때는 저장도 복원도 하지 않는다. 화면 시험이 서로 영향을 주지 않게 한다.
    static let draftIsOff: Bool = {
        let testing: Set<String> = ["-onboarding", "-step", "-teamstage", "-home", "-fast", "-invite"]
        return ProcessInfo.processInfo.arguments.contains { testing.contains($0) }
    }()

    private static var photoFolder: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("OnboardingDraft", isDirectory: true)
    }

    /// 지금까지 적은 것을 남긴다. 동의하기 전이거나 아직 첫 단계에도 들어가지 않았으면 남기지 않는다.
    func saveDraft() {
        // 가입을 마친 뒤("친구 더 초대하기"로 친구 고르기에 다시 들어온 때)에는 남기지 않는다.
        guard !serverDriven, !Self.draftIsOff, hasConsented, !isRegistered, !isUnderageByPass, !path.isEmpty else { return }
        let habits: [String: Habit?] = ["drinking": drinking, "smoking": smoking, "exercise": exercise, "pets": pets, "texting": texting, "weekend": weekend]
        let draft = OnboardingDraft(
            provider: provider.rawValue, path: path.map(\.rawValue), countryID: country.id, phone: phone,
            verifiedAge: verifiedAge, birthDate: birthDate, ageIsSelfReported: ageIsSelfReported, isFaceVerified: isFaceVerified,
            hasPhoto: photo != nil, photoIsAI: photoIsAI, region: region, nickname: nickname, gender: gender?.rawValue, bio: bio,
            interests: Array(interests), acceptsMarketing: acceptsMarketing, height: height, mbti: mbti.map { $0.map(String.init) ?? "" },
            habits: habits.compactMapValues { $0?.rawValue }, school: school, major: major, job: job, traits: traits,
            friendsSay: friendsSay, socials: socials, isRegistered: isRegistered, inviterToken: inviter?.token, inviterName: inviter?.name)
        if let data = try? JSONEncoder().encode(draft) { defaults.set(data, forKey: Self.draftKey) }
        savePhotos()
    }

    /// 사진 파일을 쓰고 지우는 일은 이 줄 하나에서 차례로 한다. 지운 뒤에 늦게 끝난 저장이 사진을 되살리는 일이 없게 한다.
    private static let fileQueue = DispatchQueue(label: "reel.onboarding.draft.files", qos: .utility)

    /// 사진은 파일로 남긴다.
    private func savePhotos() {
        guard let folder = Self.photoFolder else { return }
        let items: [(String, UIImage?)] = [("photo.jpg", photo), ("verified.jpg", verifiedPhoto)]
        Self.fileQueue.async {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (name, image) in items {
                let file = folder.appendingPathComponent(name)
                if let data = image?.jpegData(compressionQuality: 0.88) {
                    try? data.write(to: file, options: [.atomic, .completeFileProtection])
                } else {
                    try? FileManager.default.removeItem(at: file)
                }
            }
        }
    }

    /// 남겨 둔 것이 있으면 되살리고 참을 돌려준다. 그러면 앱은 시작 화면 대신 하던 단계부터 보여 준다.
    func restoreDraft() -> Bool {
        guard !serverDriven, !Self.draftIsOff else { return false }
        guard !isUnderageByPass, let data = defaults.data(forKey: Self.draftKey),
              let draft = try? JSONDecoder().decode(OnboardingDraft.self, from: data) else {
            // 가입할 수 없는 사람이거나 읽을 수 없는 기록이면 남은 것을 지운다.
            if defaults.object(forKey: Self.draftKey) != nil { clearDraft() }
            return false
        }
        guard Date.now.timeIntervalSince(draft.savedAt) < Self.draftLife, !draft.path.isEmpty else {
            clearDraft()
            return false
        }
        provider = AuthProvider(rawValue: draft.provider) ?? .apple
        hasConsented = true
        country = PhoneCountry.all.first { $0.id == draft.countryID } ?? PhoneCountry.all[0]
        phone = draft.phone
        verifiedAge = draft.verifiedAge
        birthDate = draft.birthDate
        ageIsSelfReported = draft.ageIsSelfReported
        photoIsAI = draft.photoIsAI
        if let folder = Self.photoFolder, draft.hasPhoto {
            photo = UIImage(contentsOfFile: folder.appendingPathComponent("photo.jpg").path)
            verifiedPhoto = UIImage(contentsOfFile: folder.appendingPathComponent("verified.jpg").path) ?? photo
        }
        isFaceVerified = draft.isFaceVerified && photo != nil
        setRegionName(draft.region)
        nickname = draft.nickname
        gender = draft.gender.flatMap(Gender.init(rawValue:))
        bio = draft.bio
        interests = Set(draft.interests)
        acceptsMarketing = draft.acceptsMarketing
        height = draft.height
        if draft.mbti.count == 4 { mbti = draft.mbti.map(\.first) }
        drinking = draft.habits["drinking"].flatMap(Habit.init(rawValue:))
        smoking = draft.habits["smoking"].flatMap(Habit.init(rawValue:))
        exercise = draft.habits["exercise"].flatMap(Habit.init(rawValue:))
        pets = draft.habits["pets"].flatMap(Habit.init(rawValue:))
        texting = draft.habits["texting"].flatMap(Habit.init(rawValue:))
        weekend = draft.habits["weekend"].flatMap(Habit.init(rawValue:))
        school = draft.school
        major = draft.major
        job = draft.job
        traits = draft.traits
        friendsSay = draft.friendsSay
        socials = draft.socials
        isRegistered = false
        if let token = draft.inviterToken, let name = draft.inviterName, inviter == nil { inviter = OnboardingInviter(token: token, name: name) }

        // 지나온 단계를 되살린다. 그 단계에 필요한 값이 없으면(사진 파일이 사라졌을 때 등) 그 앞에서 멈춘다.
        var steps = draft.path.compactMap(OnboardingStep.init(rawValue:))
        func cut(after step: OnboardingStep, unless ok: Bool) {
            if !ok, let index = steps.firstIndex(of: step), index + 1 < steps.count { steps = Array(steps[...index]) }
        }
        cut(after: .identity, unless: verifiedAge != nil || steps.contains(.phone))
        cut(after: .face, unless: photo != nil && isFaceVerified)
        cut(after: .region, unless: !region.isEmpty)
        cut(after: .nickname, unless: !nickname.trimmingCharacters(in: .whitespaces).isEmpty)
        // 문자 인증번호 화면에서 멈췄던 사람은 번호를 다시 받도록 전화번호 화면으로 돌려보낸다.
        if steps.last == .code { steps.removeLast() }
        guard !steps.isEmpty else {
            clearDraft()
            return false
        }
        path = steps
        return true
    }

    func clearDraft() {
        defaults.removeObject(forKey: Self.draftKey)
        guard let folder = Self.photoFolder else { return }
        Self.fileQueue.async { try? FileManager.default.removeItem(at: folder) }
    }
}
