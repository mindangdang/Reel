import PhotosUI
import SwiftUI

struct ServerOnboardingRoot: View {
    @State var controller: ServerOnboardingController
    #if DEBUG
    @State private var email = ""
    @State private var password = ""
    #endif
    @State private var tone = Tone.blue.pale
    @State private var age = ""
    @State private var gender: Gender?
    @State private var selection: PhotosPickerItem?
    @State private var confirmWithdrawal = false
    @State private var consentSelection: Set<String> = []
    @State private var photoError = false

    var body: some View {
        Group {
            if (controller.stage == .ready || controller.stage == .restricted)
                && controller.homeStore != nil {
                // Each Home tab owns its navigation bar and destinations.
                content
            } else {
                NavigationStack {
                    content.toolbar {
                        if controller.stage != .login && controller.stage != .loading &&
                            controller.safetyStore == nil {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("로그아웃") { clearCredentials(); controller.signOut() }
                            }
                            if canReturnToProfile && controller.stage != .withdrawal && controller.stage != .review {
                                ToolbarItem(placement: .topBarLeading) {
                                    Button("수정 취소") { controller.refresh() }
                                }
                            } else if controller.stage != .withdrawal && controller.stage != .restricted &&
                                controller.stage != .ready && controller.stage != .review {
                                ToolbarItem(placement: .topBarLeading) {
                                    Button("탈퇴 요청") { confirmWithdrawal = true }
                                        .confirmationDialog("탈퇴를 요청할까요?", isPresented: $confirmWithdrawal) {
                                            Button("재인증하기", role: .destructive) { controller.prepareWithdrawal() }
                                        }
                                }
                            }
                        }
                    }
                }
            }
        }
        .id(controller.stage)
        .disabled(controller.busy)
        .safeAreaInset(edge: .top) {
            if let message = controller.message {
                Text(message).font(.footnote).foregroundStyle(.secondary)
                    .padding(8).frame(maxWidth: .infinity).background(.thinMaterial)
                    .accessibilityIdentifier("foundation-error")
            }
        }
        .announcesWarning(controller.message)
        .overlay(alignment: .top) {
            if controller.busy { ProgressView().padding(8).allowsHitTesting(false) }
        }
        .environment(controller.form)
        .task { controller.restore() }
        .onOpenURL { controller.queueInviteToken(from: $0) }
        .onChange(of: controller.homeStore?.sessionFailure) { _, failure in
            if let failure { controller.handleHomeSessionFailure(failure) }
        }
        .onChange(of: controller.safetyStore?.sessionFailure) { _, failure in
            if let failure { controller.handleSafetySessionFailure(failure) }
        }
        .onChange(of: controller.stage) { _, stage in
            if stage == .ready { controller.processPendingHomeSessionFailure() }
            if stage != .step(.face) { selection = nil }
            if stage == .login {
                clearCredentials()
                age = ""
                gender = nil
                consentSelection = []
            }
            if stage == .consent { resetConsents() }
        }
    }

    @ViewBuilder private var content: some View {
        switch controller.stage {
        case .loading:
            OnboardingPage(title: "계정 상태를 확인하고 있어요", subtitle: "", progress: 0) {
                ReelLogoHero(showsLogo: true, logoWidth: 180, isQuiet: true)
            } footer: {
                OnboardingPrimaryButton(title: "다시 확인", isBusy: controller.busy) { controller.restore() }
                Button("로그아웃") { controller.signOut() }
            }
        case .login:
            authentication(withdrawal: false)
        case .consent:
            consents
        case .step(.region):
            region
        case .step(.nickname):
            VibeStage(id: "nickname", tone: .green) { NicknameStepView() }
        case .step(.bio):
            VibeStage(id: "bio", tone: .cocoa) { BioStepView() }
        case .step(.interests):
            VibeStage(id: "interests", tone: .orange) { InterestsStepView() }
        case .step(.face):
            photos
        case .demographics:
            demographics
        case .review:
            profileSummary(completed: false)
        case .ready:
            if let homeStore = controller.homeStore {
                ServerHomeView(store: homeStore,
                               profile: controller.intent?.profile,
                               capability: controller.intent?.capability,
                               myPhoto: controller.form.photo,
                               onEditProfile: { controller.edit(.review) },
                               onToggleDisclosure: { controller.setDisclosure($0) },
                               hasUnconfirmedDisclosure: controller.hasUnconfirmedDisclosure,
                               onConfirmDisclosure: { controller.confirmUnconfirmedDisclosure() },
                               onSignOut: { clearCredentials(); controller.signOut() },
                               onWithdraw: { controller.prepareWithdrawal() },
                               pendingInviteToken: controller.pendingInviteToken,
                               onConsumePendingInvite: { controller.consumePendingInviteToken() })
            } else {
                profileSummary(completed: true)
            }
        case .restricted:
            restricted
        case .withdrawal:
            authentication(withdrawal: true)
        default:
            ContentUnavailableView("연결되지 않은 단계", systemImage: "lock")
        }
    }

    @ViewBuilder private func authentication(withdrawal: Bool) -> some View {
        #if DEBUG
        if controller.authenticationAvailable {
            credentialsPage(withdrawal: withdrawal)
        } else {
            authenticationUnavailable
        }
        #else
        authenticationUnavailable
        #endif
    }

    private var authenticationUnavailable: some View {
        VStack(spacing: 18) {
            StartPoster(tone: $tone)
            Text("지금은 로그인과 회원가입을 이용할 수 없어요.")
                .font(.headline)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
                .accessibilityIdentifier("foundation-auth-unavailable")
        }
        .background { Ground(tone: tone).ignoresSafeArea() }
        .environment(\.vibe, tone)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }

    #if DEBUG
    private func credentialsPage(withdrawal: Bool) -> some View {
        OnboardingPage(title: withdrawal ? "탈퇴 요청을 확인해요" : "Reel 로컬 로그인",
                       subtitle: withdrawal ? "같은 합성 계정으로 새 세션을 열어야 요청할 수 있어요. 물리적 삭제는 아직 진행되지 않아요." :
                        "실제 로컬 Auth · 합성 계정 전용. Apple, Google, SMS, PASS 및 얼굴 확인은 아직 연결되지 않았어요.", progress: 0) {
            VStack(spacing: 12) {
                TextField("합성 이메일", text: $email).textInputAutocapitalization(.never)
                    .keyboardType(.emailAddress).autocorrectionDisabled().textContentType(.username)
                    .accessibilityIdentifier("foundation-email")
                SecureField("비밀번호", text: $password).textContentType(.password)
                    .accessibilityIdentifier("foundation-password")
            }
            .padding(18).onboardingGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        } footer: {
            OnboardingPrimaryButton(title: withdrawal ? "재인증하고 탈퇴 요청" : "로그인 / 가입",
                                    isBusy: controller.busy,
                                    isReady: email.lowercased().hasSuffix("@example.invalid") && !password.isEmpty) {
                let entered = password
                password = ""
                if withdrawal { controller.withdraw(email: email, password: entered) }
                else { controller.signIn(email: email, password: entered) }
            }
            if withdrawal { Button("취소") { clearCredentials(); controller.refresh() } }
        }
    }

    #endif

    private func clearCredentials() {
        #if DEBUG
        email = ""
        password = ""
        #endif
    }

    private var canReturnToProfile: Bool {
        controller.intent?.missingItems.isEmpty == true
    }
    private func resetConsents() { consentSelection = Set(controller.intent?.consents.filter(\.granted).map(\.id) ?? []) }

    private func policyTitle(_ id: String) -> String {
        switch id {
        case "terms": return "이용약관"
        case "privacy": return "개인정보 수집·이용"
        case "location": return "위치 정보 이용"
        case "disclosure": return "프로필 공개 범위"
        case "marketing": return "마케팅 알림"
        default: return id
        }
    }

    private var consents: some View {
        let policies = controller.intent?.consents ?? []
        let pending = controller.unconfirmedConsentIDs
        let ready = pending.isEmpty && !policies.isEmpty && policies.filter(\.required).allSatisfy { consentSelection.contains($0.id) }
        let localOnly = policies.contains { $0.documentRef.hasPrefix("local-only:") }
        return OnboardingPage(title: "먼저 동의를 확인해요",
                              subtitle: localOnly ? "테스트용 동의 항목이에요. 실제 약관은 아직 연결되지 않았어요." : "",
                              progress: 0.14) {
            if policies.isEmpty {
                Text("동의 항목을 불러오지 못했어요.")
                Button("다시 확인") { controller.refresh() }
            }
            VStack(spacing: 12) {
                ForEach(policies) { policy in
                    Toggle(isOn: Binding(get: { consentSelection.contains(policy.id) }, set: { enabled in
                        if enabled { consentSelection.insert(policy.id) } else { consentSelection.remove(policy.id) }
                    })) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(policyTitle(policy.id)).font(.headline)
                            Text((policy.required ? "필수" : "선택") + " · " + policy.version).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tint(ReelBrand.accent)
                    .padding(12)
                    .accessibilityIdentifier("foundation-consent-" + policy.id)
                    .disabled(pending.contains(policy.id))
                    if let url = URL(string: policy.documentRef), url.scheme == "https",
                       url.host != nil, url.user == nil, url.password == nil {
                        Link(policyTitle(policy.id) + " 전문 보기", destination: url)
                            .font(.subheadline)
                    } else if !policy.documentRef.hasPrefix("local-only:") {
                        Text("문서 전문을 열 수 없어요.").font(.footnote)
                    }
                    if pending.contains(policy.id) {
                        if let granted = controller.unconfirmedConsentValue(policy) {
                            let action = granted ? "동의" : "동의 철회"
                            Button(policyTitle(policy.id) + " " + action + " 다시 확인") {
                                controller.confirmUnconfirmedConsent(policy, granted: granted)
                            }
                            .font(.subheadline)
                        } else {
                            Text("이전 요청을 확인하지 못했어요.").font(.footnote)
                            Button("다시 확인") { controller.refresh() }
                        }
                    }
                }
            }
            .onboardingGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        } footer: {
            OnboardingPrimaryButton(title: "다음", isBusy: controller.busy, isReady: ready) { controller.saveConsents(consentSelection) }
        }
        .onAppear(perform: resetConsents)
        .onChange(of: policies) { _, _ in resetConsents() }
    }

    private var region: some View {
        OnboardingPage(title: "주로 지내는 동네를 알려 주세요", subtitle: "구·시·군 이름만 저장해요. GPS 좌표는 전송하지 않아요.", progress: controller.form.progress(.region)) {
            TextField("예: 마포구", text: Binding(get: { controller.form.region }, set: { controller.form.setRegionName($0) }))
                .multilineTextAlignment(.center).padding(18).onboardingGlass(in: Capsule())
                .accessibilityIdentifier("foundation-region")
        } footer: {
            OnboardingPrimaryButton(title: "다음", isBusy: controller.busy, isReady: OnboardingModel.isValidRegion(controller.form.region)) {
                controller.form.advance(from: .region)
            }
        }
    }

    private var photos: some View {
        #if DEBUG
        let subtitle = "프로필 사진은 얼굴 인증 사진과 별개예요. 합성 이미지만 사용해 주세요."
        #else
        let subtitle = "프로필 사진은 얼굴 인증 사진과 별개예요."
        #endif
        return OnboardingPage(title: "프로필 사진을 등록해요", subtitle: subtitle, progress: controller.form.progress(.face)) {
            OnboardingPhoto(size: 160)
            if !controller.canChangePhoto {
                Text("사진을 변경하려면 재인증이 필요해요. 지금은 사진을 변경하거나 삭제할 수 없어요.")
                    .font(.footnote)
            } else if controller.hasUnconfirmedPhoto || controller.intent?.profile.pendingPhotoId != nil {
                Text("중단된 업로드가 있어요. 다시 완료하거나 취소할 수 있어요.").font(.footnote)
                Button("업로드 다시 완료") { controller.uploadPending() }
                Button("중단된 사진 취소", role: .destructive) { controller.cancelUnconfirmedPhoto() }
            } else {
                PhotosPicker(selection: $selection, matching: .images) {
                    OnboardingSecondaryLabel(title: "사진 선택", isWide: true)
                }
                .onboardingSecondaryButton()
                .accessibilityIdentifier("foundation-photo-picker")
            }
            if controller.canChangePhoto, let id = controller.intent?.profile.photoId {
                Button("현재 사진 삭제", role: .destructive) { controller.deletePhoto(id) }
            }
            if photoError { Text("사진을 불러오지 못했어요. 다시 선택해 주세요.").font(.footnote) }
        } footer: {
            if controller.intent?.profile.photoId != nil {
                OnboardingPrimaryButton(title: "계속") { controller.refresh() }
            }
        }
        .task(id: selection) {
            guard let item = selection else { return }
            let epoch = controller.generation
            defer { if selection == item { selection = nil } }
            do {
                guard let data = try await item.loadTransferable(type: Data.self),
                      let image = UIImage(data: data) else { photoError = true; return }
                try Task.checkCancellation()
                guard controller.stage == .step(.face), controller.generation == epoch else { return }
                photoError = false
                controller.upload(image)
            } catch is CancellationError {} catch { photoError = true }
        }
        .onDisappear { selection = nil; photoError = false }
    }

    private var demographics: some View {
        let validAge = age.isEmpty || Int(age).map { (0...999).contains($0) } == true
        return OnboardingPage(title: "나이와 성별 (선택)", subtitle: "직접 입력한 정보는 본인인증을 대신할 수 없어요.", progress: 0.9) {
            VStack(spacing: 16) {
                TextField("나이", text: $age).keyboardType(.numberPad).padding(16).onboardingGlass(in: Capsule())
                Picker("성별", selection: $gender) {
                    Text("선택 안 함").tag(Gender?.none)
                    ForEach(Gender.allCases) { option in Text(option.label).tag(Optional(option)) }
                }
            }
        } footer: {
            OnboardingPrimaryButton(title: "저장", isReady: validAge && (Int(age) != nil || gender != nil)) {
                controller.save(FoundationProfilePatch(age: Int(age), gender: gender?.rawValue))
            }
            Button("건너뛰기") { controller.refresh() }
        }
        .onAppear {
            age = controller.intent?.profile.age.map(String.init) ?? ""
            gender = controller.intent?.profile.gender.flatMap(Gender.init(rawValue:))
        }
    }

    private func profileSummary(completed: Bool) -> some View {
        let profile = controller.intent?.profile
        let capability = controller.intent?.capability
        return OnboardingPage(title: completed ? "가입을 완료했어요" : "프로필을 확인해 주세요",
                              subtitle: "", progress: 1) {
            VStack(spacing: 14) {
                OnboardingPhoto(size: 116)
                Text(profile?.nickname ?? "").font(.title2.bold())
                Text(profile?.intro ?? "")
                Text(profile?.region ?? "").foregroundStyle(.secondary)
                Text((profile?.interestIds ?? []).map(InterestCategory.label(for:)).joined(separator: " · "))
                    .font(.footnote).foregroundStyle(.secondary)
                if let age = profile?.age { Text("자기신고 나이: " + String(age)) }
                if let gender = profile?.gender.flatMap(Gender.init(rawValue:)) { Text("자기신고 성별: " + gender.label) }
                if let age = profile?.verifiedAge { Text("인증된 나이: " + String(age)) }
                if let gender = profile?.verifiedGender.flatMap(Gender.init(rawValue:)) { Text("인증된 성별: " + gender.label) }
                Toggle("미팅 상대에게 프로필 사진 공개", isOn: Binding(get: { profile?.candidatePhotoDisclosure ?? false },
                                                               set: { controller.setDisclosure($0) }))
                if controller.hasUnconfirmedDisclosure {
                    Text("이전 공개 설정의 결과를 확인하지 못했어요. 먼저 확인해 주세요.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("이전 공개 설정 확인") { controller.confirmUnconfirmedDisclosure() }
                        .font(.subheadline)
                }
                Text(capability?.matchingGuidance ?? tr("매칭 자격을 확인해 주세요."))
                    .font(.footnote).accessibilityIdentifier("foundation-matching")
                if profile?.candidatePhotoDisclosure == false {
                    Text("꺼져 있으면 상대 팀 탐색과 미팅 신청을 할 수 없어요. 팀원과 초대 관계에서는 그대로 보여요.").font(.footnote)
                }
                VStack(spacing: 10) {
                    Button("닉네임 수정") { controller.edit(.step(.nickname)) }
                    Button("소개 수정") { controller.edit(.step(.bio)) }
                    Button("지역 수정") { controller.edit(.step(.region)) }
                    Button("관심사 수정") { controller.edit(.step(.interests)) }
                    Button("사진 관리") { controller.edit(.step(.face)) }
                    Button("동의 확인") { controller.edit(.consent) }
                    if !completed && capability?.passStatus == "not_started" {
                        Button("나이·성별 입력 (선택)") { controller.edit(.demographics) }
                    }
                }.font(.subheadline)
            }
            .padding(18).onboardingGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        } footer: {
            if !completed, controller.intent?.capability.registrationComplete == true {
                OnboardingPrimaryButton(title: "홈으로", isBusy: controller.busy) { controller.refresh() }
            } else if !completed {
                OnboardingPrimaryButton(title: "가입 완료", isBusy: controller.busy) { controller.complete() }
                    .accessibilityIdentifier("foundation-complete")
            } else {
                OnboardingPrimaryButton(title: "서버 상태 새로고침", isBusy: controller.busy) { controller.refresh() }
            }
            Button("탈퇴 요청", role: .destructive) { confirmWithdrawal = true }
                .confirmationDialog("탈퇴를 요청할까요?", isPresented: $confirmWithdrawal) {
                    Button("재인증하기", role: .destructive) { controller.prepareWithdrawal() }
                }
        }
    }

    @ViewBuilder private var restricted: some View {
        if let homeStore = controller.homeStore,
           homeStore.isRestrictedExisting {
            // OD-S4-06: a restricted account keeps its existing
            // appointments, inbox, finance and safety surfaces;
            // new matching formation stays unreachable.
            ServerHomeView(store: homeStore,
                           profile: nil,
                           capability: nil,
                           myPhoto: nil,
                           onEditProfile: {},
                           onToggleDisclosure: { _ in },
                           onSignOut: { clearCredentials(); controller.signOut() },
                           onWithdraw: { controller.prepareWithdrawal() },
                           safetyStore: controller.safetyStore)
        } else if let safetyStore = controller.safetyStore {
            // Q6: underage (and any restricted account without the
            // restricted-existing store) gets exactly the safety
            // surface plus logout/withdrawal.
            RestrictedSafetyView(
                store: safetyStore,
                accountState: controller.status?.accountState ?? "restricted",
                onWithdraw: { controller.prepareWithdrawal() },
                onSignOut: { clearCredentials(); controller.signOut() })
        } else {
            restrictedGuidance
        }
    }

    private var restrictedGuidance: some View {
        let requested = controller.status?.deletionRequested == true
        return OnboardingPage(title: requested ? "탈퇴 요청이 접수됐어요" : "계정 이용이 제한됐어요",
                              subtitle: requested ? "일반 서비스 이용은 중단됐어요. 물리적 삭제가 완료된 것은 아니에요." : "일반 서비스는 이용할 수 없어요. 재인증 후 탈퇴 요청은 가능해요.", progress: 0) {
            Image(systemName: "lock.shield").font(.system(size: 80)).foregroundStyle(.secondary)
            if controller.status?.accountState == "underage" { Text("미성년 상태") }
        } footer: {
            if !requested {
                OnboardingPrimaryButton(title: "탈퇴 요청", isBusy: controller.busy) { controller.prepareWithdrawal() }
                // A transient identity_context failure leaves the
                // safety surface unbound; re-reading server state is
                // the recovery path (no local state is trusted).
                Button("서버 상태 새로고침") { controller.refresh() }
            }
            Button("로그인 화면으로") { controller.signOut() }
        }
    }
}

extension IdentityCapability {
    var matchingGuidance: String {
        if matchingEligible { return tr("매칭할 수 있어요.") }
        if missingItems.contains("PASS_REQUIRED") {
            return tr("본인인증이 필요해요. 지금은 인증을 이용할 수 없어요.")
        }
        if missingItems.contains("FACE_VERIFICATION_REQUIRED") {
            return tr("얼굴 확인이 필요해요. 지금은 얼굴 확인을 이용할 수 없어요.")
        }
        if missingItems.contains("CANDIDATE_PHOTO_DISCLOSURE_REQUIRED") {
            return tr("매칭하려면 프로필 사진을 공개해 주세요.")
        }
        return tr("아직 매칭할 수 없어요.")
    }
}
