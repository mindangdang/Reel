import SwiftUI

// 가입 뒤의 본체 (2026-12-20, 2026-12-22 밤에 다시 짬).
// 홈 화면을 따로 두지 않는다. 지금 팀의 진행 화면(TeamFlowView)이 곧 메인이다
// (2026-12-22 사용자: "사실 탐색중이면 계속 탐색중 화면 지금 있는거 떠야하고 거기서 플러스 버튼 누르면 이제 또 팀 만드는 그 화면 재활용 되는거고.
//  그렇게 팀이 두개가 되면 거기서부터 이제 내 프로필 저거 누르면 그 두개 팀 나와서 보이는거고").
//   둘러보기(ExploreView)는 공개한 약속 화면의 "맞는 팀 둘러보기"로 들어간다. 아래 탭은 2026-12-31에 없앴다(사용자: "저 아래 탐색 탭이 왜 있는지 모르겠음").
//   왼쪽 위 내 얼굴(FaceButton): 내 정보. 팀이 둘 이상이면 그 자리에서 팀들이 나와 골라 옮긴다.
//   오른쪽 위(MainActions): 알림함(NoticesView)과 새 팀 만들기(친구 고르기).
//   만나기로 한 팀이 있으면 앱을 켤 때 그 채팅방부터 연다(AppStore.openFirstTeam).
// 그 전의 홈(작은 줄 목록, 사진을 반으로 자른 포스터)과, 내 팀들을 큰 카드로 펼치던 화면("이 화면 자체는 딱히 필요가 없을 거 같은데")은
// 사용자가 거절했다. 되돌리지 말 것.
// 한 사람은 팀을 네 개까지 가질 수 있다(민준님 명세 D-03).

/// 메인과 팀 화면이 함께 아는 것. 시작 로고와 위쪽 단추는 팀이 바뀌어도 그대로 있어야 해서 메인이 그리고, 언제 보일지는 팀 화면이 정한다.
@MainActor
@Observable
final class MainScene {
    /// 시작 로고 장면이 화면을 덮고 있다.
    var isPlaying: Bool
    /// 로고가 열리기 시작했다. 그때부터 뒤의 화면이 나타난다.
    var isRevealed: Bool
    /// 왼쪽 위 내 얼굴을 보일지
    var showsFace = false
    /// 오른쪽 위 단추(알림·새 팀)를 보일지
    var showsActions = false
    /// 지금 화면의 두 색. 새 느낌으로 바꾸지 않은 화면이면 nil이다.
    var tone: Tone?

    init(isPlaying: Bool) {
        self.isPlaying = isPlaying
        isRevealed = !isPlaying
    }
}

struct MainView: View {
    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var onboarding
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scene: MainScene
    /// 알림함에서 고른 팀. 시트가 다 내려간 뒤에 연다: 내려가는 중에 화면을 바꾸면 새 화면의 유리가 그려지지 않을 때가 있다(iOS 26.0).
    @State private var noticed: UUID?
    /// "나" 화면에서 고른 로그아웃이나 계정 삭제. 시트가 다 내려간 뒤에 한다.
    @State private var leaving: MeView.Exit?

    init(showsCurtain: Bool) { _scene = State(initialValue: MainScene(isPlaying: showsCurtain)) }

    var body: some View {
        @Bindable var store = store
        ZStack {
            // 보고 있지 않은 팀들의 소식은 여기서 받는다.
            TeamWatchers()
            stack
            if scene.isPlaying {
                StartCurtain(onOpen: {
                    withAnimation(reduceMotion ? .easeOut(duration: 0.25) : StartCurtain.zoom) { scene.isRevealed = true }
                }, onDone: {
                    scene.isPlaying = false
                    store.didSeeCurtain = true
                })
                .zIndex(1)
            }
        }
        .background { Ground(tone: tone).ignoresSafeArea() }
        .sheet(isPresented: $store.showsNotices, onDismiss: openNoticed) {
            NoticesView { team in
                noticed = team
                store.showsNotices = false
            }
            .modifier(VibeSheet())
        }
        .sheet(isPresented: $store.showsMe, onDismiss: finishLeaving) {
            MeView { exit in
                leaving = exit
                store.showsMe = false
            }
            .modifier(VibeSheet())
        }
        .environment(\.vibe, tone)
        // 종 단추의 점이 알림함을 열지 않아도 맞도록, 메인이 뜰 때와 앱으로 돌아올 때 알림을 새로 받는다.
        // 알림이 켜져 있는지도 그때 읽는다: 꺼져 있으면 기다리는 화면들이 "알림으로 알려 드릴게요"라고 하지 않는다.
        .task { await catchUp() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await catchUp() } }
        }
    }

    /// 지금 보이는 화면의 두 색. 이 화면 위에 뜨는 창이 따라간다.
    private var tone: Tone {
        guard store.isExploring else { return scene.tone ?? .blue }
        guard store.explore.query == store.exploreQuery, let teams = store.explore.teams else { return .orange }
        return Tone.at(page: CGFloat(teams.firstIndex { $0.id == store.explore.shown } ?? 0), count: teams.count)
    }

    /// 지금 팀의 화면. 둘러보기는 옆에서 들어오고, 왼쪽 끝을 밀거나 뒤로 단추를 누르면 돌아온다.
    private var stack: some View {
        @Bindable var store = store
        return NavigationStack {
            ZStack {
                TeamFlowView(scene: scene)
                    .id(store.activeID)
                    .transition(.opacity)
                topButtons.environment(\.vibe, scene.tone)
            }
            .background { Ground(tone: scene.tone ?? .blue).ignoresSafeArea() }
            .animation(.smooth(duration: 0.3), value: store.activeID)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $store.isExploring) {
                ExploreView().toolbar(.hidden, for: .navigationBar).keepsSwipeBack()
            }
        }
        .tint(.primary)
        .preferredColorScheme(.dark)
    }

    /// 툭 생기지 않고 서서히 나타나고 사라진다 (2026-12-20 밤 사용자 지적). 팀을 바꿔도 제자리에 그대로 있다.
    private var topButtons: some View {
        HStack(spacing: 0) {
            if scene.showsFace { FaceButton().transition(.opacity) }
            Spacer(minLength: 0)
            if scene.showsActions { MainActions().transition(.opacity) }
        }
        .animation(.smooth(duration: 0.5), value: scene.showsFace)
        .animation(.smooth(duration: 0.5), value: scene.showsActions)
        // 바탕과 같은 빠르기로 물든다.
        .animation(Ground.turn, value: scene.tone)
        // 사라지는 동안에는 눌리지 않는다. 같은 자리에 나타나는 "취소"를 누르려다 내 정보가 열리지 않게 한다.
        .allowsHitTesting(scene.showsFace || scene.showsActions)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func catchUp() async {
        _ = await AlertsPermission.read()
        await store.refreshNotices()
    }

    private func openNoticed() {
        guard let team = noticed else { return }
        noticed = nil
        store.open(team: team)
    }

    /// 로그아웃과 계정 삭제는 "나" 시트가 다 내려간 뒤에 한다. 시트가 떠 있는 채로 화면이 통째로 바뀌지 않게 한다.
    private func finishLeaving() {
        guard let exit = leaving else { return }
        leaving = nil
        switch exit {
        case .signOut: onboarding.begin(with: onboarding.provider)
        case .deleteAccount: onboarding.deleteAccount()
        }
        store.signOut()
    }
}

/// 왼쪽 위 내 얼굴. 집 그림 대신 내 얼굴을 유리 테두리에 담는다 (2026-12-20 사용자 지적: 집 그림 단추가 볼품없다). 누르는 자리는 44pt다.
/// 팀이 하나면 누르는 대로 내 정보가 열린다. 둘 이상이면 이 자리에서 팀들이 나와, 화면을 옮기지 않고 골라 바꾼다.
struct FaceButton: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        let teams = store.slots.inOrder
        if teams.count > 1 {
            Menu {
                // 팀과 끝난 초대가 많으면 메뉴가 화면을 넘겨 아래 줄이 가려진다. 내 정보는 늘 보이게 맨 위에 둔다.
                Button(tr("내 정보"), systemImage: "person.crop.circle") { store.showsMe = true }
                Section {
                    ForEach(teams) { slot in
                        Toggle(isOn: Binding { slot.id == store.activeID && !store.isExploring } set: { _ in store.open(team: slot.id) }) {
                            Text(slot.title)
                            Text(slot.headline.text)
                            if let icon = TeamIcon.image(of: slot, me: store.me) { Image(uiImage: icon) }
                        }
                        .accessibilityIdentifier("foundation-home-team-row")
                    }
                }
            } label: { face }
                .accessibilityLabel(tr("팀 바꾸기와 내 정보"))
        } else {
            Button { store.showsMe = true } label: { face }
                .buttonStyle(TapStyle())
                .accessibilityLabel(tr("내 정보"))
        }
    }

    private var face: some View {
        TeamFace(photo: store.me.photo, size: 34)
            .padding(4)
            .contentShape(Circle())
            .onboardingGlass(in: Circle())
            .frame(width: 44, height: 44)
    }
}

/// 메뉴에는 그림만 들어가서, 팀 동그라미(TeamAvatar)를 작은 그림으로 구워 둔다.
@MainActor
private enum TeamIcon {
    private static var made: [String: UIImage] = [:]

    static func image(of slot: TeamSlot, me: User) -> UIImage? {
        let photo = slot.shownPhoto, faces = slot.faces(me: me)
        let key = ([photo] + faces).map { $0.map { "\(ObjectIdentifier($0).hashValue)" } ?? "-" }.joined(separator: ",") + (slot.isFinished ? "끝" : "")
        if let done = made[key] { return done }
        let renderer = ImageRenderer(content: TeamAvatar(photo: photo, faces: faces, size: 32).saturation(slot.isFinished ? 0 : 1))
        renderer.scale = 3
        let image = renderer.uiImage?.withRenderingMode(.alwaysOriginal)
        made[key] = image
        return image
    }
}

extension AppStore {
    /// 온 소식이 하나도 없으면 열어도 빈 화면이라, 첫 소식이 온 뒤부터 알림 단추가 보인다.
    /// 불러오지 못했을 때도 보인다: 소식이 없는 것과 못 받은 것은 다르고, 알림함에서 다시 시도할 수 있다.
    var showsInbox: Bool { !notices.isEmpty || missedNotices }
    /// 아직 함께할 친구를 기다리는 자리에서는 그 화면의 "친구 초대하기"가 같은 일을 한다.
    var showsNewTeam: Bool { canAddTeam && !activeSlot.isBlank && ![.waiting, .asked, .pending].contains(activeSlot.stage) }
}

/// 메인 오른쪽 위의 단추들: 알림함과 새 팀 만들기. 테두리 없이 그림만 둔다 (2027-01-01 사용자: "저거 동그란 테두리 제거하고 플러스 버튼만 지금보다 조금 더 크게").
struct MainActions: View {
    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var onboarding
    @Environment(\.vibe) private var vibe

    var body: some View {
        let hasNews = store.unreadNotices > 0
        HStack(spacing: 0) {
            if store.showsInbox {
                Button { store.showsNotices = true } label: {
                    icon("bell", size: 21)
                        .overlay(alignment: .topTrailing) {
                            if hasNews {
                                Circle()
                                    .fill(vibe?.ink ?? ReelBrand.accent)
                                    .frame(width: 8, height: 8)
                                    .offset(x: -10, y: 10)
                                    .transition(.scale.combined(with: .opacity))
                            }
                        }
                        .animation(.rState, value: hasNews)
                }
                .accessibilityLabel(tr("알림"))
                .accessibilityValue(hasNews ? tr("새 알림 \(store.unreadNotices)개") : "")
                .accessibilityIdentifier("foundation-home-inbox")
                .transition(.opacity)
            }
            if store.showsNewTeam {
                Button { onboarding.startNewTeam(in: store) } label: { icon("plus", size: 27) }
                    .accessibilityLabel(tr("새 팀 만들기"))
                    .accessibilityIdentifier("foundation-home-new-team")
            }
        }
        .buttonStyle(TapStyle())
        // 그림의 끝이 아래 칸들의 오른쪽 끝과 맞게 선다.
        .padding(.trailing, store.showsNewTeam ? -9 : -11)
    }

    private func icon(_ symbol: String, size: CGFloat) -> some View {
        Image(systemName: symbol)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}
