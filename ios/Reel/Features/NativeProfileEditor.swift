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
    private struct ReadScope: Hashable { let person: UUID; let phase: ScenePhase }
    let person: UUID
    let backend: ReelBackend
    @State private var image: PrivateImage?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if let image { Image(decorative:image.image,scale:1).resizable().scaledToFill() }
            else { Image("DefaultProfile").resizable().scaledToFill() }
        }.frame(width:64,height:64).clipShape(Circle()).accessibilityHidden(true)
        .task(id: ReadScope(person: person, phase: scenePhase)) {
            image = nil
            if scenePhase == .active { await load() }
        }.onDisappear { image = nil }
    }

    private func load() async {
        guard let lease=backend.identity else { return }
        do {
            let resource: Media? = try await backend.rpc("profile_media",Person(person:person))
            try Task.checkCancellation()
            guard let resource else { await backend.images.invalidate(lease.account,resource:person); return }
            let path=resource.thumbnail ?? resource.original
            let key=PrivateMediaCache.Key(identity:lease,resource:resource.resourceId,revision:resource.revision,
                                            variant:resource.thumbnail == nil ? .profileOriginal : .profileThumbnail)
            let loaded=try await backend.images.image(key) {
                _ = try await backend.token(for:lease)
                return try await backend.supabase.storage.from("profile-photos").download(path:path)
            }
            try backend.verify(lease)
            guard scenePhase == .active else { return }
            image=loaded
        } catch {
            guard !Task.isCancelled else { return }
            image=nil
            await backend.images.invalidate(lease.account,resource:person)
        }
    }
}
