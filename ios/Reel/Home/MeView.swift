import SwiftUI
import UserNotifications

// "나" 탭 (2026-12-20): 내 프로필, 크레딧, 알림, 차단한 사람, 약관, 로그아웃, 계정 삭제.
// 앱 안에서 계정을 지울 수 있어야 하고(앱 심사 기준), 신고·차단한 결과를 스스로 관리할 수 있어야 한다.

struct MeView: View {
    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var onboarding
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var showsCard = false
    @State private var reading: LegalDocument?
    @State private var asksSignOut = false
    @State private var alerts: UNAuthorizationStatus?

    /// 가입할 때 적은 내용이 이 기기에 남아 있으면 그것으로, 아니면 앱이 아는 값으로 카드를 만든다.
    private var card: ProfileCardInfo {
        if !onboarding.nickname.trimmingCharacters(in: .whitespaces).isEmpty { return onboarding.cardInfo() }
        return ProfileCardInfo(photo: store.me.photo, name: store.me.name, detail: tr("만 \(store.me.age)세"), bio: store.me.bio,
                               tags: store.me.interests, facts: [], photoIsAI: store.me.photoIsAI)
    }

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            List {
                Section {
                    Button { showsCard = true } label: {
                        HStack(spacing: 14) {
                            TeamFace(photo: store.me.photo, size: 60)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(store.me.name.isEmpty ? tr("나") : store.me.name).font(.title3.weight(.bold)).foregroundStyle(.primary)
                                Text(tr("내 프로필 카드 보기")).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section {
                    NavigationLink {
                        CreditsView()
                    } label: {
                        LabeledContent(tr("크레딧")) { Text(verbatim: "\(store.credits)").monospacedDigit() }
                    }
                }

                Section {
                    Button(action: openAlerts) {
                        LabeledContent {
                            Text(alerts == .authorized || alerts == .provisional || alerts == .ephemeral ? tr("켜짐") : tr("꺼짐"))
                        } label: {
                            Text(tr("알림")).foregroundStyle(.primary)
                        }
                    }
                    Toggle(tr("근처 친구 알림"), isOn: $store.nearbyAlerts).tint(ReelBrand.accent)
                } header: {
                    Text(tr("알림"))
                } footer: {
                    Text(tr("근처 친구 알림을 켜면, 함께 팀을 한 친구가 가까이 있을 때 알려 드려요. 정확한 위치는 서로에게 보이지 않아요."))
                }

                Section(tr("안전")) {
                    NavigationLink {
                        BlockedView()
                    } label: {
                        LabeledContent(tr("차단한 사람")) { Text(verbatim: "\(store.blocked.count)").monospacedDigit() }
                    }
                }

                Section(tr("약관")) {
                    ForEach([LegalDocument.terms, .privacy, .location]) { document in
                        Button { reading = document } label: { Text(document.title).foregroundStyle(.primary) }
                    }
                }

                Section {
                    Button(tr("로그아웃")) { asksSignOut = true }.foregroundStyle(.primary)
                    NavigationLink(tr("계정 삭제")) { DeleteAccountView() }
                }
            }
            .navigationTitle(tr("나"))
            .scrollContentBackground(.hidden)
            .background(ReelBrand.background.ignoresSafeArea())
            .sheet(isPresented: $showsCard) { MyCardSheet(info: card) }
            .sheet(item: $reading) { LegalSheet(document: $0) }
            .confirmationDialog(tr("로그아웃할까요?"), isPresented: $asksSignOut, titleVisibility: .visible) {
                Button(tr("로그아웃"), role: .destructive) {
                    onboarding.begin(with: onboarding.provider)
                    store.signOut()
                }
                Button(tr("취소"), role: .cancel) {}
            } message: {
                Text(tr("다시 로그인하면 팀과 대화를 그대로 볼 수 있어요."))
            }
            .task { await readAlerts() }
            .onChange(of: scenePhase) { if scenePhase == .active { Task { await readAlerts() } } }
        }
    }

    /// 아직 묻지 않았으면 묻고, 이미 답했으면 바꿀 수 있는 설정 화면을 연다.
    private func openAlerts() {
        if alerts == .notDetermined {
            Task {
                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                await readAlerts()
            }
        } else if let settings = URL(string: UIApplication.openSettingsURLString) {
            openURL(settings)
        }
    }

    private func readAlerts() async {
        alerts = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
}

// MARK: - 크레딧

/// 크레딧 잔액과 오간 기록. 크레딧은 약속을 지키게 하는 장치이고 실제 돈으로 사지 않는다.
private struct CreditsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        List {
            Section {
                VStack(spacing: 6) {
                    Text(verbatim: "\(store.credits)")
                        .font(.system(size: 52, weight: .heavy, design: .rounded))  // 둥근 글꼴 허용: 큰 숫자 제목
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(tr("크레딧")).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .accessibilityElement(children: .combine)
            } footer: {
                Text(tr("약속을 올릴 때 \(MeetPlan.deposit)을 맡기고, 만나서 체크인하면 돌려받아요. 참석하면 \(MeetPlan.reward)을 더 받아요. 실제 돈으로 사지 않아요.")
                     + "\n" + tr("만나기 48시간 전까지 취소하면 모두, 24시간 전까지는 절반을 돌려받아요."))
            }
            Section(tr("기록")) {
                ForEach(store.creditLog) { entry in
                    LabeledContent {
                        Text(verbatim: (entry.amount > 0 ? "+" : "") + "\(entry.amount)")
                            .monospacedDigit()
                            .foregroundStyle(entry.amount > 0 ? AnyShapeStyle(ReelBrand.accent) : AnyShapeStyle(.secondary))
                    } label: {
                        Text(entry.title)
                        Text(entry.date.formatted(.dateTime.month().day().hour().minute()))
                    }
                }
            }
        }
        .navigationTitle(tr("크레딧"))
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .background(ReelBrand.background.ignoresSafeArea())
    }
}

// MARK: - 차단한 사람

private struct BlockedView: View {
    @Environment(AppStore.self) private var store
    @State private var busy: String?
    @State private var warning: String?

    var body: some View {
        List {
            if store.blocked.isEmpty {
                ContentUnavailableView(tr("차단한 사람이 없어요"), systemImage: "hand.raised",
                                       description: Text(tr("방의 메뉴에서 차단하면 서로 다시 만나지 않아요.")))
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(store.blocked) { person in
                        HStack(spacing: 12) {
                            TeamFace(photo: person.photo, size: 36)
                            Text(person.name)
                            Spacer()
                            if busy == person.id { ProgressView() } else {
                                Button(tr("차단 풀기")) { unblock(person) }.buttonStyle(.borderless).tint(ReelBrand.accent).disabled(busy != nil)
                            }
                        }
                    }
                } footer: {
                    Text(warning ?? tr("차단을 풀면 다시 후보로 만날 수 있어요."))
                        .foregroundStyle(warning == nil ? Color.secondary : ReelBrand.warning)
                }
            }
        }
        .announcesWarning(warning)
        .navigationTitle(tr("차단한 사람"))
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .background(ReelBrand.background.ignoresSafeArea())
    }

    private func unblock(_ person: MatchPerson) {
        guard busy == nil else { return }
        busy = person.id
        warning = nil
        Task {
            do {
                try await store.meet.unblock(person: person.id)
                busy = nil
                withAnimation(.rState) { store.blocked.removeAll { $0.id == person.id } }
            } catch {
                busy = nil
                Haptic.warning()
                warning = error.meetMessage(tr("풀지 못했어요. 다시 눌러 주세요."))
            }
        }
    }
}

// MARK: - 계정 삭제

/// 계정을 지우는 화면. 무엇이 지워지는지 먼저 보여 주고, 확인을 켠 다음 한 번 더 묻는다.
private struct DeleteAccountView: View {
    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var onboarding
    @State private var didConfirm = false
    @State private var asks = false

    private var items: [(symbol: String, text: String)] {
        [("person.crop.rectangle", tr("프로필과 사진")), ("person.2", tr("내 팀과 보낸 초대")),
         ("bubble.left.and.bubble.right", tr("대화와 다녀온 모임")), ("circle.hexagongrid", tr("크레딧 \(store.credits)"))]
    }

    var body: some View {
        List {
            Section {
                ForEach(items, id: \.text) { item in
                    Label(item.text, systemImage: item.symbol)
                }
            } header: {
                Text(tr("이런 것들이 지워져요"))
            } footer: {
                Text(tr("지운 뒤에는 되돌릴 수 없어요. 함께하던 팀원에게는 팀이 끝났다고 알려요."))
            }
            Section {
                Toggle(tr("모두 지워지는 것을 확인했어요"), isOn: $didConfirm).tint(ReelBrand.accent)
            }
            Section {
                Button(tr("계정 삭제"), role: .destructive) { asks = true }
                    .frame(maxWidth: .infinity)
                    .disabled(!didConfirm)
            }
        }
        .navigationTitle(tr("계정 삭제"))
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .background(ReelBrand.background.ignoresSafeArea())
        .alert(tr("정말 계정을 지울까요?"), isPresented: $asks) {
            Button(tr("지우기"), role: .destructive) {
                onboarding.deleteAccount()
                store.signOut()
            }
            Button(tr("취소"), role: .cancel) {}
        } message: {
            Text(tr("되돌릴 수 없어요."))
        }
    }
}
