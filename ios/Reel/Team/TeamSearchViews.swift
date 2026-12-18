import SwiftUI
import UserNotifications

// 약속을 올리는 애니메이션과, 그 뒤의 "맞는 팀을 찾고 있어요" 화면 (2026-12-19 사용자 요청).

// MARK: - 약속 올리기

/// "약속 올리기"를 누르면 화면을 덮는다. 약속 내용(날짜·하고 싶은 것·장소)이 하나씩 우리 팀 속으로 빨려 들어가고,
/// 저장이 끝나면 팀이 위로 날아오른다. 그 팀이 다음 화면(찾는 중) 한가운데로 내려앉는다.
/// 진동: 내용이 들어갈 때마다 톡, 날아오를 때 성공 진동(TeamFlowView.savePlan).
struct PlanLaunchView: View {
    enum Phase { case gathering, lifting }
    /// 내용이 다 모일 때까지 걸리는 시간과 날아오르는 시간
    static let gatherTime = 1.65
    static let liftTime = 0.5

    let phase: Phase
    let items: [String]
    let me: UIImage?
    let mate: UIImage?
    @State private var isShown = false
    @State private var arrived = 0
    @State private var pop = 0
    @State private var isHolding = false

    var body: some View {
        ZStack {
            ReelBrand.background.ignoresSafeArea()
            ZStack {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    let isIn = index < arrived
                    Text(item)
                        .font(.headline)
                        .lineLimit(1)
                        .padding(.horizontal, 20)
                        .frame(minHeight: 48)
                        .onboardingGlass(in: Capsule())
                        .scaleEffect(isIn ? 0.15 : isShown ? 1 : 0.8)
                        .opacity(isIn ? 0 : isShown ? 1 : 0)
                        .offset(y: isIn ? 0 : 108 + CGFloat(index) * 60)
                }
                TeamPair(me: me, mate: mate, size: 92)
                    .keyframeAnimator(initialValue: CGFloat(1), trigger: pop) { content, scale in
                        content.scaleEffect(scale)
                    } keyframes: { _ in
                        SpringKeyframe(1.16, duration: 0.12, spring: .snappy)
                        SpringKeyframe(1, duration: 0.3, spring: .bouncy)
                    }
                    // 저장을 기다리는 동안에는 천천히 숨 쉰다.
                    .scaleEffect(isHolding && phase == .gathering ? 1.05 : 1)
                    // 날아오른다: 위아래로 길쭉해지며 화면 위로 빠져나간다.
                    .scaleEffect(x: phase == .lifting ? 0.78 : 1, y: phase == .lifting ? 1.22 : 1)
                    .offset(y: phase == .lifting ? -820 : 0)
            }
            .offset(y: -40)
        }
        .animation(.easeIn(duration: Self.liftTime), value: phase)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("약속을 올리고 있어요"))
        .accessibilityAddTraits(.isModal)
        .task {
            // 저장이 실패해 이 화면이 걷히면(작업 취소) 남은 진동을 몰아서 내지 않고 바로 멈춘다.
            withAnimation(.spring(duration: 0.4, bounce: 0.3)) { isShown = true }
            guard (try? await Task.sleep(for: .milliseconds(480))) != nil else { return }
            for index in items.indices {
                withAnimation(.easeIn(duration: 0.26)) { arrived = index + 1 }
                guard (try? await Task.sleep(for: .milliseconds(230))) != nil else { return }
                UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: min(1, 0.55 + 0.15 * CGFloat(index)))
                pop += 1
                guard (try? await Task.sleep(for: .milliseconds(120))) != nil else { return }
            }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { isHolding = true }
        }
    }
}

// MARK: - 맞는 팀을 찾는 중

/// 약속을 올린 뒤의 화면. 우리 팀이 한가운데 떠 있고, 뒤에서 파란 빛이 천천히 돌며 흐른다.
/// 그 아래에서 "AI가 살펴보는 중"이라는 말이 몇 초마다 바뀌고, 글자 위로 빛이 지나간다.
/// 찾으면 알림으로 알려 주니 앱을 나가도 된다고 말하고, 알림이 꺼져 있으면 켜는 버튼을 보여 준다.
/// 팀원 얼굴을 누르면 팀원 프로필이 열리고, "수정하기"로 올린 약속을 고칠 수 있다.
/// (2026-12-19 사용자 요청: 둘레를 돌던 다른 팀 방울들은 없애고 다른 움직임으로 바꿨다.)
struct TeamSearchView: View {
    let team: TeamProfile
    /// 올린 약속을 줄인 말들 (날짜, 하고 싶은 것, 장소)
    let summary: [String]
    let me: UIImage?
    let mate: User?
    /// 상대 팀을 찾을 때까지 걸릴 것으로 보이는 시간(초). 모르면 nil이고 그 줄은 숨긴다.
    let wait: TimeInterval?
    let onEdit: () -> Void
    let onMate: () -> Void
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var hasLanded = false
    @State private var floats = false
    @State private var start = Date.now
    @State private var alerts: UNAuthorizationStatus?

    /// 작은 화면(iPhone SE 등)인지. 얼굴과 둘레를 줄여서 "수정하기"까지 한 화면에 들어오게 한다.
    @State private var isCompact = false

    /// 두 얼굴은 이 화면의 주인공이라 크게 보여 준다 (2026-12-19 사용자 요청으로 키움).
    private var faceSize: CGFloat { isCompact ? 84 : 116 }

    var body: some View {
        TeamPage(title: tr("우리 팀과 맞는 팀을\n찾고 있어요"), subtitle: tr("찾으면 알림으로 알려 드릴게요.\n앱을 나가도 괜찮아요.")) {
            VStack(spacing: isCompact ? 10 : 18) {
                ZStack {
                    SearchHalo(start: start)
                        .scaleEffect(isCompact ? 0.72 : 1)
                        .opacity(hasLanded ? 1 : 0)
                    pair
                        // 제자리에서 천천히 떠 있다.
                        .offset(y: floats ? -5 : 5)
                        // 위로 날아올랐던 팀이 조금 위에서 작고 흐릿하게 나타나 천천히 내려앉는다. 멀리서 뚝 떨어지거나 튕기지 않는다.
                        .scaleEffect(hasLanded ? 1 : 0.7)
                        .opacity(hasLanded ? 1 : 0)
                        .offset(y: hasLanded ? 0 : -96)
                }
                .frame(maxWidth: .infinity)
                .frame(height: isCompact ? 168 : 250)

                SearchNote(start: start)
                    .opacity(hasLanded ? 1 : 0)

                VStack(spacing: 10) {
                    VStack(spacing: 6) {
                        Text(team.name).font(.title3.weight(.heavy)).multilineTextAlignment(.center)
                        Text(summary.joined(separator: " · "))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    Button(action: onEdit) {
                        // 아이콘 없이 글자만 둔다 (2026-12-19 사용자 요청: 연필 아이콘 넣지 말 것).
                        Text(tr("수정하기"))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .contentShape(Capsule())
                            .onboardingGlass(in: Capsule())
                    }
                    .buttonStyle(TapStyle())
                    .accessibilityHint(tr("올린 약속을 고쳐요"))
                    // 서버가 알려 주면 보인다. 늦게 와도 다른 것들이 밀리지 않게 자리는 늘 잡아 둔다.
                    Text(waitText.map { tr("예상 대기 시간 \($0)") } ?? "\u{00A0}")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        .opacity(waitText == nil ? 0 : 1)
                        .accessibilityHidden(waitText == nil)
                }
            }
        } footer: {
            // 알림을 아직 묻지 않았거나 꺼 둔 사람에게만 보인다.
            if alerts == .notDetermined {
                OnboardingPrimaryButton(title: tr("알림 받기"), showsArrow: false) {
                    Task {
                        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                        await readAlerts()
                    }
                }
            } else if alerts == .denied {
                Button {
                    if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
                } label: { OnboardingSecondaryLabel(title: tr("설정에서 알림 켜기")) }
                    .onboardingSecondaryButton()
            }
            #if DEBUG || REEL_DEMO
            // 홈 화면이 붙기 전이라, 시연 빌드에서는 여기서 처음으로 돌아갈 수 있게 둔다.
            Button {
                store.inviter = nil
                store.invited = []
                store.acceptedInvite = nil
                store.team = nil
                store.plan = nil
                store.phase = .welcome
            } label: { OnboardingSecondaryLabel(title: tr("처음으로")) }
                .onboardingSecondaryButton()
            #endif
        }
        // 이 화면은 위쪽 막대가 없어서 화면 높이가 그대로 잡힌다(iPhone SE는 647, 그다음으로 낮은 기기는 760 이상).
        .onGeometryChange(for: Bool.self) { $0.size.height < 700 } action: { isCompact = $0 }
        .task {
            await readAlerts()
            guard !hasLanded else { return }
            if reduceMotion { hasLanded = true; return }
            // 위로 날아오른 팀이 내려앉는다. 다 내려앉을 즈음 부드럽게 한 번 울린다.
            try? await Task.sleep(for: .milliseconds(120))
            hasLanded = true
            guard (try? await Task.sleep(for: .milliseconds(620))) != nil else { return }
            UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.7)
            guard (try? await Task.sleep(for: .milliseconds(500))) != nil else { return }
            withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) { floats = true }
        }
        // 설정에서 알림을 켜고 돌아오면 버튼을 지운다.
        .onChange(of: scenePhase) { if scenePhase == .active { Task { await readAlerts() } } }
        .animation(.spring(duration: 1.0, bounce: 0.1), value: hasLanded)
        .animation(.rState, value: alerts)
        .animation(.rState, value: wait)
    }

    /// 나와 팀원. 팀원 얼굴은 눌러서 프로필을 볼 수 있다.
    private var pair: some View {
        TeamPair(me: me, mate: mate?.photo, size: faceSize)
            .overlay(alignment: .trailing) {
                if let mate {
                Button(action: onMate) {
                    Color.clear
                        .frame(width: faceSize * 1.12, height: faceSize * 1.12)
                        .contentShape(Circle())
                }
                .buttonStyle(TapStyle())
                .accessibilityLabel(tr("\(mate.name) 님 프로필 보기"))
                }
            }
    }

    private var waitText: String? {
        guard let wait, wait > 0 else { return nil }
        let hours = Int((wait / 3_600).rounded())
        if hours < 1 { return tr("1시간 이내") }
        if hours < 24 { return tr("약 \(hours)시간") }
        let days = Int((wait / 86_400).rounded())
        return tr("약 \(days)일")
    }

    private func readAlerts() async {
        alerts = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
}

/// 우리 팀 뒤에서 흐르는 빛. 파란 계열의 빛 덩어리들이 서로 반대 방향으로 천천히 돌면서 밝아졌다 어두워진다.
/// 무언가를 계속 살펴보고 있다는 느낌을 준다. 고리나 선 없이 흐릿한 빛만 쓴다.
struct SearchHalo: View {
    let start: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private static let sky = Color(red: 0.55, green: 0.82, blue: 1)
    private static let deep = Color(red: 0.22, green: 0.38, blue: 1)

    var body: some View {
        // 앱이 앞에 있을 때만 움직인다.
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || scenePhase != .active)) { context in
            let time = reduceMotion ? 0 : context.date.timeIntervalSince(start)
            let wave = sin(time * 1.1)
            ZStack {
                Ellipse()
                    .fill(AngularGradient(colors: [ReelBrand.accent, Self.sky.opacity(0.12), Self.deep, ReelBrand.accent.opacity(0.08), Self.sky, ReelBrand.accent],
                                          center: .center, angle: .radians(time * 0.75)))
                    .frame(width: 340, height: 230)
                    .blur(radius: 46)
                    .opacity(0.46 + 0.08 * wave)
                Ellipse()
                    .fill(AngularGradient(colors: [Self.sky, ReelBrand.accent.opacity(0.08), ReelBrand.accent, Self.sky.opacity(0.08), Self.sky],
                                          center: .center, angle: .radians(1 - time * 1.2)))
                    .frame(width: 260, height: 176)
                    .blur(radius: 30)
                    .opacity(0.5 + 0.1 * wave)
            }
            .scaleEffect(1 + 0.05 * wave)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// "AI가 살펴보고 있어요"라는 말. 몇 초마다 다음 말로 바뀌고, 글자 위로 파란 빛이 왼쪽에서 오른쪽으로 지나간다.
/// (2026-12-19 사용자 요청: AI가 계속 살펴보는 중이라는 말을 여러 개 번갈아 띄운다.)
private struct SearchNote: View {
    let start: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let stay = 3.6
    private static var lines: [String] {
        [tr("AI가 두 분의 취향을 살펴보고 있어요"), tr("되는 날이 겹치는 팀을 찾고 있어요"), tr("하고 싶은 게 비슷한 팀을 고르고 있어요"),
         tr("가까운 곳의 팀부터 보고 있어요"), tr("잘 맞을 것 같은 팀을 추리고 있어요")]
    }

    var body: some View {
        // 동작 줄이기를 켠 사람에게는 빛 없이 말만 바뀐다.
        TimelineView(.animation(minimumInterval: reduceMotion ? Self.stay / 3 : 1 / 30)) { context in
            let time = max(context.date.timeIntervalSince(start), 0)
            let lines = Self.lines
            let index = Int(time / Self.stay) % lines.count
            let sweep = reduceMotion ? nil : (time / 2.2).truncatingRemainder(dividingBy: 1)
            ZStack {
                line(lines[index], sweep: sweep)
                    .id(index)
                    .transition(reduceMotion ? AnyTransition.opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 9)),
                                                                                  removal: .opacity.combined(with: .offset(y: -9))))
            }
            .animation(.smooth(duration: 0.5), value: index)
        }
        .frame(maxWidth: .infinity, minHeight: 24)
        // 화면 읽기 기능에는 바뀔 때마다 읽지 않도록 한 가지 말로 들려준다.
        .accessibilityElement()
        .accessibilityLabel(tr("AI가 잘 맞는 팀을 살펴보고 있어요"))
    }

    private func line(_ text: String, sweep: Double?) -> some View {
        let words = Text(text).font(.subheadline.weight(.semibold))
        return words
            .foregroundStyle(.secondary)
            .overlay {
                if let sweep {
                    let spot = -0.3 + 1.6 * sweep
                    words
                        .foregroundStyle(ReelBrand.accent)
                        .mask {
                            LinearGradient(stops: [
                                .init(color: .clear, location: min(max(spot - 0.28, 0), 1)),
                                .init(color: .black, location: min(max(spot, 0), 1)),
                                .init(color: .clear, location: min(max(spot + 0.28, 0), 1))
                            ], startPoint: .leading, endPoint: .trailing)
                        }
                }
            }
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.85)
    }
}

// MARK: - 팀원 프로필

/// 팀원의 프로필 카드를 보여 주는 창. 카드는 가입할 때 본 것과 같은 3D 카드다(눌러서 뒤집고 끌어서 돌린다).
struct TeammateProfileSheet: View {
    let mate: User?
    let service: OnboardingService
    @Environment(\.dismiss) private var dismiss
    @State private var info: ProfileCardInfo?
    @State private var warning: String?

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                if let info {
                    ProfileCard(info: info).transition(.opacity)
                } else if let warning {
                    OnboardingCaption(text: warning, isWarning: true)
                } else {
                    ProgressView().controlSize(.large)
                }
            }
            .frame(width: 320, height: 430)
            Button { dismiss() } label: { OnboardingSecondaryLabel(title: tr("닫기"), isWide: true) }
                .onboardingSecondaryButton()
        }
        .padding(.horizontal, 24)
        .padding(.top, 30)
        .padding(.bottom, 12)
        .presentationDetents([.height(570)])
        .presentationDragIndicator(.visible)
        .task {
            guard info == nil else { return }
            do {
                var card = try await service.teammateProfile()
                // 서버가 비워 준 것은 앱이 이미 아는 이름과 사진으로 채운다.
                if card.name.isEmpty { card.name = mate?.name ?? "" }
                if card.photo == nil { card.photo = mate?.photo }
                // 진동은 카드가 한 바퀴 돌아 앞면에 닿을 때 카드가 낸다.
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.3)) { info = card }
            } catch {
                guard !Task.isCancelled else { return }
                Haptic.warning()
                let failure = error.onboardingFailure
                warning = failure == .notConnected ? failure.message : tr("프로필을 불러오지 못했어요.")
            }
        }
    }
}
