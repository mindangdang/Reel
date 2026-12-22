import SwiftUI
import UserNotifications

// 약속을 올리는 애니메이션과, 그 뒤의 "맞는 팀을 찾고 있어요" 화면 (2026-12-19 사용자 요청).

// MARK: - 약속 올리기

/// "약속 올리기"를 누르면 화면을 덮는다. 약속 내용(날짜·하고 싶은 것·장소)이 하나씩 우리 팀 속으로 빨려 들어가고,
/// 저장이 끝나면 팀이 다음 화면(찾는 중)에서 놓일 자리로 그대로 옮겨 가며 커진다. 그동안 이 화면의 바탕이 걷혀 다음 화면이 드러난다.
/// 화면 밖으로 날아갔다가 다시 내려오지 않는다: 같은 팀이 끊기지 않고 한 번에 제자리를 찾는다 (2026-12-20 사용자 지적: 내려오는 게 부자연스럽다).
/// 진동: 내용이 들어갈 때마다 톡, 옮겨 갈 때 성공 진동(TeamFlowView.savePlan).
struct PlanLaunchView: View {
    enum Phase { case gathering, lifting }
    /// 내용이 다 모일 때까지 걸리는 시간과 제자리로 옮겨 가는 시간
    static let gatherTime = 1.65
    static let liftTime = 0.85
    private static let pairSize: CGFloat = 92

    let phase: Phase
    let items: [String]
    let me: UIImage?
    let mate: UIImage?
    /// 찾는 화면에서 우리 팀이 놓일 자리(화면 전체 좌표). 아직 모르면 그 자리에서 사라진다.
    var spot: CGRect?
    /// 이 화면에서 팀이 서 있는 자리의 한가운데(화면 전체 좌표)
    @State private var home: CGPoint?
    @State private var isShown = false
    @State private var arrived = 0
    @State private var pop = 0
    @State private var isHolding = false

    /// 옮겨 갈 때의 크기와 거리. 두 얼굴 묶음의 너비는 얼굴 크기의 2.26배다(TeamPair).
    private var move: (scale: CGFloat, offset: CGSize) {
        guard phase == .lifting, let spot, let home, spot.width > 0 else { return (1, .zero) }
        return (spot.width / (Self.pairSize * 2.26), CGSize(width: spot.midX - home.x, height: spot.midY - home.y))
    }

    var body: some View {
        ZStack {
            ReelBrand.background.ignoresSafeArea()
                // 팀이 옮겨 가는 동안 바탕이 걷힌다. 앞 화면이 사라질 틈을 조금 준 뒤에 걷기 시작한다.
                .opacity(phase == .lifting ? 0 : 1)
                .animation(.easeInOut(duration: 0.42).delay(0.26), value: phase)
            ZStack {
                // 팀이 서 있는 자리를 재는 표시
                Color.clear.frame(width: 1, height: 1)
                    .onGeometryChange(for: CGPoint.self) { proxy in
                        let frame = proxy.frame(in: .global)
                        return CGPoint(x: frame.midX, y: frame.midY)
                    } action: { home = $0 }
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
                TeamPair(me: me, mate: mate, size: Self.pairSize)
                    .keyframeAnimator(initialValue: CGFloat(1), trigger: pop) { content, scale in
                        content.scaleEffect(scale)
                    } keyframes: { _ in
                        SpringKeyframe(1.16, duration: 0.12, spring: .snappy)
                        SpringKeyframe(1, duration: 0.3, spring: .bouncy)
                    }
                    // 저장을 기다리는 동안에는 천천히 숨 쉰다.
                    .scaleEffect(isHolding && phase == .gathering ? 1.05 : 1)
                    // 찾는 화면의 제자리로 옮겨 가며 그 크기가 된다.
                    .scaleEffect(move.scale)
                    .offset(move.offset)
            }
            .offset(y: -40)
        }
        .animation(.spring(duration: Self.liftTime, bounce: 0.1), value: phase)
        .animation(.spring(duration: 0.4, bounce: 0), value: spot)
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

/// 약속을 올린 뒤의 화면. 우리 팀이 한가운데 떠 있고, 뒤에서 색 없는 빛이 천천히 돌며 흐른다.
/// 그 아래에서 "AI가 살펴보는 중"이라는 말이 몇 초마다 바뀌고, 글자 위로 빛이 지나간다.
/// 찾으면 알림으로 알려 주니 앱을 나가도 된다고 말하고, 알림이 꺼져 있으면 켜는 버튼을 보여 준다.
/// 팀원 얼굴을 누르면 팀원 프로필이 열리고, "수정하기"로 올린 약속을 고칠 수 있다.
/// (2026-12-19 사용자 요청: 둘레를 돌던 다른 팀 방울들은 없애고 다른 움직임으로 바꿨다.)
struct TeamSearchView: View {
    /// 찾는 중에 알릴 일. 막다른 화면을 따로 두지 않고, 이 화면에 머문 채 말과 할 수 있는 일만 바뀐다
    /// (2026-12-20 사용자 지적: 아이콘 하나만 있는 "찾지 못했어요" 화면은 별로다). 그동안에도 계속 찾는다.
    enum Pause {
        /// 지난 후보와 이어지지 않았다.
        case missed
        /// 이번에는 맞는 팀이 없었다.
        case empty
    }

    let team: TeamProfile
    var pause: Pause?
    /// 장소부터 고치러 간다. 없으면 그 줄을 보이지 않는다.
    var onEditPlace: (() -> Void)?
    /// 올린 약속을 줄인 말들 (날짜, 하고 싶은 것, 장소)
    let summary: [String]
    let me: UIImage?
    let mate: User?
    /// 상대 팀을 찾을 때까지 걸릴 것으로 보이는 시간(초). 모르면 nil이고 그 줄은 숨긴다.
    let wait: TimeInterval?
    let onEdit: () -> Void
    let onMate: () -> Void
    /// 약속 올리는 화면의 팀이 이 화면의 제자리로 옮겨 오는 중. 그동안 이 화면의 팀은 감춰 두고, 다 오면 그 자리에서 바로 이어받는다.
    var isArriving = false
    /// 우리 팀이 놓인 자리(화면 전체 좌표)를 알려 준다. 옮겨 오는 팀이 이 자리를 향한다.
    var onPairFrame: ((CGRect) -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    /// 팀이 자리를 잡았다. 그 뒤에 빛이 번지고 팀이 천천히 떠 있기 시작한다.
    @State private var isSettled = false
    @State private var wasArriving = false
    @State private var floats = false
    @State private var start = Date.now
    @State private var alerts: UNAuthorizationStatus?

    /// 작은 화면(iPhone SE 등)인지. 얼굴과 둘레를 줄여서 "수정하기"까지 한 화면에 들어오게 한다.
    @State private var isCompact = false

    /// 두 얼굴은 이 화면의 주인공이라 크게 보여 준다 (2026-12-19 사용자 요청으로 키움).
    private var faceSize: CGFloat { isCompact ? 84 : 116 }

    var body: some View {
        TeamPage(title: title, subtitle: subtitle) {
            VStack(spacing: isCompact ? 10 : 18) {
                ZStack {
                    // 팀이 자리를 잡으면 그 뒤에서 빛이 천천히 번져 나온다.
                    SearchHalo(start: start)
                        .scaleEffect((isCompact ? 0.72 : 1) * (isSettled ? 1 : 0.8))
                        .opacity(isSettled ? 1 : 0)
                    pair
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { if isArriving { onPairFrame?($0) } }
                        // 제자리에서 천천히 떠 있다.
                        .offset(y: floats ? -5 : 5)
                        // 옮겨 오는 팀이 다 올 때까지는 감춰 두었다가, 온 순간 그대로 이어받는다(움직임 없이 바로).
                        .opacity(isArriving ? 0 : 1)
                        .animation(nil, value: isArriving)
                }
                .frame(maxWidth: .infinity)
                .frame(height: isCompact ? 168 : 250)

                SearchNote(start: start)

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
                    if pause == .empty {
                        // 맞는 팀이 없었을 때는 더 빨리 만나는 길 두 가지를 바로 누를 수 있게 둔다.
                        ChipFlowLayout(spacing: 6) {
                            WaitAction(symbol: "calendar.badge.plus", title: tr("되는 날 더 고르기"), action: onEdit)
                            if let onEditPlace { WaitAction(symbol: "map", title: tr("만날 곳 넓히기"), action: onEditPlace) }
                        }
                        .frame(maxWidth: 330)
                        .padding(.top, 8)
                    } else {
                    // 글자형 버튼 (2026-12-20 밤 사용자 지적: 알약 버튼 말고 가볍게 텍스트형으로).
                    WaitAction(symbol: "", title: tr("수정하기"), action: onEdit)
                        .accessibilityHint(tr("올린 약속을 고쳐요"))
                    // 서버가 알려 주면 보인다. 늦게 와도 다른 것들이 밀리지 않게 자리는 늘 잡아 둔다.
                    Text(waitText.map { tr("예상 대기 시간 \($0)") } ?? "\u{00A0}")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        .opacity(waitText == nil ? 0 : 1)
                        .accessibilityHidden(waitText == nil)
                    }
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
        }
        // 이 화면은 위쪽 막대가 없어서 화면 높이가 그대로 잡힌다(iPhone SE는 647, 그다음으로 낮은 기기는 760 이상).
        .onGeometryChange(for: Bool.self) { $0.size.height < 700 } action: { isCompact = $0 }
        .task { await readAlerts() }
        .task(id: isArriving) {
            if isArriving { wasArriving = true; return }
            guard !isSettled else { return }
            // 같은 자리에서 말만 바뀐 것이면(이어지지 않았을 때 등) 빛이 다시 번지지 않는다.
            if reduceMotion || pause != nil { isSettled = true; return }
            // 옮겨 온 팀이 자리를 잡는 순간 부드럽게 한 번 울린다.
            if wasArriving { UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.7) }
            withAnimation(.easeOut(duration: 1.4)) { isSettled = true }
            guard (try? await Task.sleep(for: .milliseconds(450))) != nil else { return }
            withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) { floats = true }
        }
        // 설정에서 알림을 켜고 돌아오면 버튼을 지운다.
        .onChange(of: scenePhase) { if scenePhase == .active { Task { await readAlerts() } } }
        .animation(.rState, value: alerts)
        .animation(.rState, value: wait)
    }

    private var title: String {
        switch pause {
        case .missed: tr("이번엔 이어지지 않았어요\n다음 팀을 찾고 있어요")
        case .empty: tr("아직 딱 맞는 팀이 없어요\n계속 찾고 있어요")
        case nil: tr("우리 팀과 맞는 팀을\n찾고 있어요")
        }
    }

    private var subtitle: String {
        switch pause {
        case .missed: tr("맡긴 크레딧은 그대로 있어요.\n찾으면 알림으로 알려 드릴게요.")
        case .empty: tr("되는 날이나 만날 곳을 넓히면\n더 빨리 만날 수 있어요.")
        case nil: tr("찾으면 알림으로 알려 드릴게요.\n앱을 나가도 괜찮아요.")
        }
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

/// 우리 팀 뒤에서 흐르는 빛. 색 없는 빛 덩어리들이 서로 반대 방향으로 천천히 돌면서 밝아졌다 어두워진다
/// (2026-12-20 사용자 요청: 파란 불빛을 무채색으로). 무언가를 계속 살펴보고 있다는 느낌을 준다. 고리나 선 없이 흐릿한 빛만 쓴다.
struct SearchHalo: View {
    let start: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private static func light(_ amount: Double) -> Color { ReelBrand.glow.opacity(amount) }

    var body: some View {
        // 앱이 앞에 있을 때만 움직인다.
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || scenePhase != .active)) { context in
            let time = reduceMotion ? 0 : context.date.timeIntervalSince(start)
            let wave = sin(time * 1.1)
            ZStack {
                Ellipse()
                    .fill(AngularGradient(colors: [Self.light(1), Self.light(0.1), Self.light(0.62), Self.light(0.06), Self.light(0.85), Self.light(1)],
                                          center: .center, angle: .radians(time * 0.75)))
                    .frame(width: 340, height: 230)
                    .blur(radius: 46)
                    .opacity(0.17 + 0.03 * wave)
                Ellipse()
                    .fill(AngularGradient(colors: [Self.light(0.9), Self.light(0.06), Self.light(1), Self.light(0.06), Self.light(0.9)],
                                          center: .center, angle: .radians(1 - time * 1.2)))
                    .frame(width: 260, height: 176)
                    .blur(radius: 30)
                    .opacity(0.16 + 0.04 * wave)
            }
            .scaleEffect(1 + 0.05 * wave)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// "AI가 살펴보고 있어요"라는 말. 몇 초마다 다음 말로 바뀌고, 글자 위로 색 없는 밝은 빛이 왼쪽에서 오른쪽으로 지나간다.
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
                        .foregroundStyle(.primary)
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
