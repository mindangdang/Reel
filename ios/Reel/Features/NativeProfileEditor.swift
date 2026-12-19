import SwiftUI

struct NativeProfileEditor: View {
    let service: LiveOnboardingService
    @Environment(\.dismiss) private var dismiss
    @Environment(OnboardingModel.self) private var model
    @Environment(AppStore.self) private var store
    @State private var nickname = ""
    @State private var bio = ""
    @State private var gender: Gender?
    @State private var originalGender: Gender?
    @State private var interests: Set<String> = []
    @State private var problem: String?
    @State private var busy = false

    var body: some View {
        Form {
            if let backend = service.backend {
                NavigationLink("프로필 사진 변경") {
                    NativePhotoReplacement(service: service, backend: backend)
                }
            }
            TextField("닉네임", text: $nickname)
            TextField("자기소개",text:$bio,axis:.vertical).lineLimit(3...7)
            LabeledContent("자기소개 길이",value:"\(ProfileText.normalized(bio).unicodeScalars.count)/100")
            if let originalGender { LabeledContent("성별",value:originalGender.label) }
            else {
                Picker("성별",selection:$gender) {
                    Text("선택").tag(Gender?.none)
                    ForEach(Gender.allCases) { Text($0.label).tag(Optional($0)) }
                }
            }
            Section("관심사 · 최소 세 가지") {
                ForEach(InterestCategory.all) { category in
                    DisclosureGroup(category.label) {
                        ForEach(category.items,id:\.self) { item in
                            Toggle(InterestCategory.label(for:item),isOn:Binding(get:{interests.contains(item)},set:{ select in
                                if select { interests.insert(item) } else { interests.remove(item) }
                            }))
                        }
                    }
                }
            }
            Button("변경 저장") { save() }.disabled(busy || !ProfileText.valid(nickname,range:1...24) ||
                !ProfileText.valid(bio,range:5...100) || interests.count < 3 || gender == nil)
            if let problem { Text(problem).foregroundStyle(.secondary) }
        }.navigationTitle("프로필 수정").task {
            if let existing = service.progress?.profile {
                nickname = existing.nickname
                bio = existing.bio
                originalGender = Gender(rawValue:existing.gender)
                gender = originalGender
                interests = Set(existing.interests)
            }
        }
    }

    private func save() {
        guard !busy,let gender else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let backend = try service.requiredBackend()
                let _: NativeOnboardingState = try await backend.action("native_onboarding_v1","finish",
                    NativeProfile(nickname:nickname,gender:gender.rawValue,bio:bio,interests:interests.sorted()))
                let latest = try await service.refresh()
                model.applyServerState(latest,into:store)
                dismiss()
            } catch { problem = error.localizedDescription }
        }
    }
}

struct NativeProfilePicture: View {
    private struct Person: Encodable { let person: UUID }
    private struct Media: Decodable { let resourceId: UUID; let revision: String; let original: String; let thumbnail: String? }
    private struct ReadScope: Hashable { let person: UUID; let phase: ScenePhase; let attempt: Int }
    let person: UUID
    let backend: ReelBackend
    var onAvailability: ((Bool) -> Void)? = nil
    @State private var image: PrivateImage?
    @State private var failed = false
    @State private var attempt = 0
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let required = onAvailability != nil
        VStack {
            Group {
                if let image { Image(decorative: image.image, scale: 1).resizable().scaledToFill() }
                else { Image("DefaultProfile").resizable().scaledToFill() }
            }
            .frame(width: required ? 180 : 64, height: required ? 180 : 64)
            .clipShape(Circle())
            .accessibilityHidden(true)
            if required && image == nil {
                if failed {
                    Text("프로필 사진을 불러오지 못했어요.").foregroundStyle(.secondary)
                    Button("사진 다시 불러오기") { attempt += 1 }.buttonStyle(.borderless)
                } else if scenePhase == .active {
                    ProgressView("프로필 사진을 불러오는 중이에요.")
                }
            }
        }
        .task(id: ReadScope(person: person, phase: scenePhase, attempt: attempt)) {
            clear()
            failed = false
            if scenePhase == .active { await load() }
        }
        .onDisappear { clear() }
    }

    private func clear() {
        image = nil
        onAvailability?(false)
    }

    private func load() async {
        guard let lease = backend.identity else { return }
        do {
            let resource: Media? = try await backend.rpc("profile_media", Person(person: person))
            try Task.checkCancellation()
            guard let resource else {
                failed = true
                await backend.images.invalidate(lease.account, resource: person)
                return
            }
            let path = resource.thumbnail ?? resource.original
            let key = PrivateMediaCache.Key(identity: lease, resource: resource.resourceId, revision: resource.revision,
                                            variant: resource.thumbnail == nil ? .profileOriginal : .profileThumbnail)
            let loaded = try await backend.images.image(key) {
                _ = try await backend.token(for: lease)
                return try await backend.supabase.storage.from("profile-photos").download(path: path)
            }
            try Task.checkCancellation()
            try backend.verify(lease)
            guard scenePhase == .active else { return }
            image = loaded
            onAvailability?(true)
        } catch {
            guard !Task.isCancelled else { return }
            clear()
            failed = true
            await backend.images.invalidate(lease.account, resource: person)
        }
    }
}
