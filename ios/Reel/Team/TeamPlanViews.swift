import CoreLocation
import MapKit
import SwiftUI

// 팀 프로필과 약속을 적는 화면들: 팀 이름, 되는 날, 하고 싶은 것, 대략적인 장소.

// MARK: - 팀 이름

/// 팀 이름을 짓고, 원하면 팀 사진도 넣는다(2026-12-22 사용자: "팀 생성과정에서 프로필 추가할 수 있게"). 둘 다 나중에 TeamEditSheet에서 고친다.
struct TeamNameView: View {
    @Binding var team: TeamProfile
    let me: User
    let mate: User?
    let warning: String?
    let isBusy: Bool
    let onNext: () -> Void
    @FocusState private var isFocused: Bool
    @State private var hint: String?
    /// 작은 화면(iPhone SE)에 자판이 올라온 높이. 사진을 줄이고, 안내 글이 나올 때는 이름 예시를 치워서 안내 글이 단추 뒤로 가지 않게 한다.
    @State private var isCompact = false

    private var isReady: Bool { !team.name.trimmingCharacters(in: .whitespaces).isEmpty }

    /// 두 사람 이름으로 만든 예시. 누르면 그대로 들어간다. "와/과"는 이름의 받침에 따라 달라져서 쓰지 않는다.
    private var ideas: [String] {
        guard let mate, !me.name.isEmpty, !mate.name.isEmpty else { return [] }
        return [me.name + mate.name, tr("\(me.name) & \(mate.name)"), mate.name + me.name]
            .map { String($0.prefix(TeamProfile.nameLimit)) }
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    }

    var body: some View {
        TeamPage(title: tr("팀 이름을 지어 주세요"), subtitle: hint ?? tr("상대 팀에게 보여요. 나중에도 바꿀 수 있어요."), warning: warning) {
            // 자판이 올라와도 안내 글까지 보이도록 사이를 좁게 둔다.
            VStack(spacing: 16) {
                TeamPhotoField(photo: $team.photo, faces: [me.photo, mate?.photo], size: isCompact ? 56 : 92)
                OnboardingInput(placeholder: tr("팀 이름"), text: $team.name, isFocused: $isFocused)
                    .limitsTeamName($team.name)
                    .onChange(of: team.name) { hint = nil }
                    .submitLabel(.done)
                if !ideas.isEmpty, team.name.isEmpty, !isCompact || hint == nil {
                    ChipFlowLayout(spacing: 8) {
                        ForEach(ideas, id: \.self) { idea in
                            Button {
                                Haptic.select()
                                team.name = idea
                            } label: {
                                Text(idea).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                    .padding(.horizontal, 16)
                                    .frame(minHeight: 44)
                                    .contentShape(Capsule())
                                    .onboardingGlass(in: Capsule())
                            }
                            .buttonStyle(TapStyle())
                        }
                    }
                    .transition(.opacity)
                }
            }
            .animation(.rState, value: team.name.isEmpty)
            .animation(.rState, value: hint)
            .disabled(isBusy)
        } footer: {
            OnboardingPrimaryButton(title: tr("다음"), isBusy: isBusy, isReady: isReady, onNotReady: { hint = tr("팀 이름을 적어 주세요.") }, action: onNext)
        }
        .onboardingFocus($isFocused)
        .onGeometryChange(for: Bool.self) { $0.size.height < 420 } action: { isCompact = $0 }
    }
}

// MARK: - 되는 날

/// 오늘부터 2주 가운데 되는 날을 모두 고른다. 친구가 고른 날에는 점이 찍혀 있어서 둘 다 되는 날이 바로 보인다.
struct TeamDaysView: View {
    @Binding var days: Set<Date>
    let mateDays: Set<Date>
    /// 팀원이 고른 날을 서버에서 받아 왔는지. 받아 왔는데 비어 있으면 아직 고르지 않은 것이다.
    var mateDaysKnown = false
    let mateName: String
    let onNext: () -> Void
    @State private var hint: String?

    static func choices() -> [Date] {
        let today = Calendar.current.startOfDay(for: .now)
        return (0..<TeamPlan.dayCount).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
    }

    private var subtitle: String {
        if let hint { return hint }
        let both = days.intersection(mateDays)
        if !both.isEmpty { return tr("둘 다 되는 날을 \(both.count)개 찾았어요!") }
        if !mateDays.isEmpty { return tr("되는 날을 모두 골라 주세요.\n점이 찍힌 날은 \(mateName) 님도 되는 날이에요.") }
        // 팀원이 아직 고르지 않았으면 그렇다고 알려 준다 (2026-12-19 사용자 요청).
        if mateDaysKnown, !mateName.isEmpty { return tr("되는 날을 모두 골라 주세요.\n\(mateName) 님은 아직 고르지 않았어요.") }
        return tr("되는 날을 모두 골라 주세요.")
    }

    var body: some View {
        TeamPage(title: tr("언제 만날까요?"), subtitle: subtitle) {
          VStack(spacing: 18) {
            // 오늘이 며칠인지 글로 적어 둔다 (2026-12-20 밤 사용자 요청). 달력의 첫 칸이 오늘이다.
            Text(tr("오늘은 \(Date.now.formatted(.dateTime.month().day().weekday(.wide)))"))
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 14) {
                ForEach(Self.choices(), id: \.self) { day in
                    let isOn = days.contains(day), mateCan = mateDays.contains(day)
                    Button {
                        Haptic.select()
                        hint = nil
                        if isOn { days.remove(day) } else { days.insert(day) }
                    } label: {
                        VStack(spacing: 5) {
                            Text(day.formatted(.dateTime.weekday(.narrow)))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(verbatim: "\(Calendar.current.component(.day, from: day))")
                                .font(.body.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(isOn ? Color(uiColor: .systemBackground) : .primary)
                                .frame(width: 42, height: 42)
                                .contentShape(Circle())
                                // 고른 날의 원은 무채색으로 찬다(글자색 원에 바탕색 숫자). 빨강은 아래의 점에만 쓴다
                                // (2026-12-20 사용자 결정: "점은 빨강 유지, 원은 무채색으로").
                                .onboardingGlass(in: Circle(), selected: isOn, tint: .primary)
                            // 팀원이 되는 날 표시: 아이폰 캘린더의 빨간 점처럼 (2026-12-20 사용자 요청)
                            Circle().fill(mateCan ? Color.red : .clear).frame(width: 5, height: 5)
                        }
                    }
                    .buttonStyle(TapStyle(scale: 0.9))
                    .accessibilityLabel(day.formatted(.dateTime.month().day().weekday(.wide)) + (mateCan ? ", " + tr("\(mateName) 님도 되는 날") : ""))
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .frame(maxWidth: 360)
            // 칸 크기가 정해져 있어서, 글자를 아주 크게 쓰는 설정에서는 숫자가 잘리지 않을 만큼만 커진다.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
          }
        } footer: {
            OnboardingPrimaryButton(title: tr("다음"), isReady: !days.isEmpty, onNotReady: { hint = tr("하루 이상 골라 주세요.") }, action: onNext)
        }
    }
}

// MARK: - 하고 싶은 것

/// 하고 싶은 것을 직접 적는 화면 (2026-12-19 사용자 요청: "입력하는 게 메인이어야 해").
/// 가운데 큰 입력칸에 적고 키보드의 완료(또는 "추가")를 누르면 아래에 쌓인다. 추천은 그 아래에 작게 있고 누르면 같이 쌓인다.
/// 추천 목록은 서버가 우리 팀 성향에 맞춰 골라 준다(OnboardingService.activityIdeas). 못 받으면 기본 보기가 나온다.
struct TeamActivityView: View {
    @Binding var picked: [TeamActivity]
    /// nil이면 아직 불러오는 중
    let ideas: [TeamActivity]?
    /// 참이면 서버가 우리 팀에 맞춰 골라 준 추천이다.
    let ideasAreForTeam: Bool
    let onNext: () -> Void
    @State private var draft = ""
    @State private var hint: String?
    @FocusState private var isFocused: Bool

    private var typed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isFull: Bool { picked.count >= TeamPlan.activityLimit }
    /// 아직 고르지 않은 추천
    private var remaining: [TeamActivity] { (ideas ?? []).filter { idea in !picked.contains { $0.id == idea.id || $0.title == idea.title } } }
    /// 입력칸에 흐리게 보이는 예시. 우리 팀에 맞춘 추천이 오면 그 첫 번째를 보여 준다 (2026-12-19 사용자 요청: AI가 자동으로 추천).
    private var example: String {
        if ideasAreForTeam, let first = ideas?.first { return tr("예: \(first.title)") }
        return tr("예: 성수에서 저녁")
    }

    var body: some View {
        TeamPage(title: tr("넷이서 뭐 하고 놀까요?"), subtitle: hint ?? tr("하고 싶은 걸 자유롭게 적어 주세요.\n여러 개 적어도 돼요.")) {
            VStack(spacing: 20) {
                VStack(spacing: 10) {
                    OnboardingInput(placeholder: example, text: $draft, isFocused: $isFocused)
                        .submitLabel(.done)
                        .onSubmit { add(); isFocused = true }
                        .onChange(of: draft) { _, new in
                            if new.count > TeamPlan.activityLength { draft = String(new.prefix(TeamPlan.activityLength)) }
                            hint = nil
                        }
                        .accessibilityLabel(tr("하고 싶은 것"))
                    if !typed.isEmpty {
                        Button { add() } label: {
                            Label(tr("추가"), systemImage: "plus")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 18)
                                .frame(minHeight: 44)
                                .contentShape(Capsule())
                                .onboardingGlass(in: Capsule())
                        }
                        .buttonStyle(TapStyle())
                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                    }
                }

                if !picked.isEmpty {
                    ChipFlowLayout(spacing: 8) {
                        ForEach(picked) { item in
                            Button {
                                Haptic.select()
                                hint = nil
                                withAnimation(.rState) { picked.removeAll { $0.id == item.id } }
                            } label: {
                                HStack(spacing: 7) {
                                    Text(item.title).fixedSize()
                                    Image(systemName: "xmark").font(.caption.weight(.bold)).opacity(0.8)
                                }
                                .font(.headline)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 18)
                                .frame(minHeight: 46)
                                .contentShape(Capsule())
                                .onboardingGlass(in: Capsule(), selected: true)
                            }
                            .buttonStyle(TapStyle())
                            .accessibilityLabel(item.title)
                            .accessibilityHint(tr("누르면 빠져요"))
                            .transition(.scale(scale: 0.7).combined(with: .opacity))
                        }
                    }
                }

                if !remaining.isEmpty {
                    VStack(spacing: 12) {
                        Text(ideasAreForTeam ? tr("우리 팀 추천") : tr("이런 건 어때요?"))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ChipFlowLayout(spacing: 8) {
                            ForEach(remaining) { idea in
                                Button { pick(idea) } label: {
                                    Text(idea.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .fixedSize()
                                        .padding(.horizontal, 16)
                                        .frame(minHeight: 44)
                                        .contentShape(Capsule())
                                        .onboardingGlass(in: Capsule())
                                }
                                .buttonStyle(TapStyle())
                                .transition(.opacity)
                            }
                        }
                    }
                    .padding(.top, 6)
                    .transition(.opacity)
                }
            }
            .animation(.rState, value: picked)
            .animation(.rState, value: typed.isEmpty)
        } footer: {
            OnboardingPrimaryButton(title: tr("다음"), isReady: !picked.isEmpty || !typed.isEmpty, onNotReady: { hint = tr("하나 이상 적어 주세요.") }) {
                // 적다 만 것이 있으면 넣고 넘어간다.
                if !typed.isEmpty, !add() { return }
                isFocused = false
                onNext()
            }
        }
        .onboardingFocus($isFocused)
    }

    /// 적은 것을 목록에 넣는다. 넣지 못했으면(다섯 개가 찼을 때) 거짓.
    @discardableResult
    private func add() -> Bool {
        let title = typed
        guard !title.isEmpty else { return true }
        if picked.contains(where: { $0.title == title }) { draft = ""; return true }
        guard !isFull else {
            Haptic.warning()
            hint = tr("\(TeamPlan.activityLimit)개까지 적을 수 있어요.")
            return false
        }
        Haptic.light()
        // 추천과 같은 말을 적었으면 그 추천으로 넣는다.
        let match = ideas?.first { $0.title == title }
        picked.append(match ?? TeamActivity(title: title))
        draft = ""
        return true
    }

    private func pick(_ idea: TeamActivity) {
        guard !isFull else {
            Haptic.warning()
            hint = tr("\(TeamPlan.activityLimit)개까지 적을 수 있어요.")
            return
        }
        Haptic.select()
        hint = nil
        picked.append(idea)
    }
}

// MARK: - 대략적인 장소

/// 대략 어디서 만날지 고른다 (2026-12-19 사용자 요청: "대략적인 약속 위치", "주거지 주변에서 만나기 옵션").
/// 사는 곳 근처 · 동네 정하기 · 어디든, 셋 중 하나다. 지도는 고른 곳을 대략 보여 주기만 하고 움직일 수 없다.
struct TeamPlaceView: View {
    @Binding var place: MeetingPlace
    /// 가입할 때 적은 내 동네와 그 자리. 없을 수도 있다.
    let home: String
    let homeCoordinate: CLLocationCoordinate2D?
    /// 이 약속을 올릴 때 크레딧을 맡기는지. 올린 약속을 고칠 때는 이미 맡겼으니 거짓이다.
    let deposits: Bool
    let warning: String?
    let isBusy: Bool
    let onNext: () -> Void

    private enum Mode { case nearHome, area, anywhere }
    @State private var areaName = ""
    @State private var areaCoordinate: CLLocationCoordinate2D?
    /// 내 동네의 자리. 가입할 때 지도에서 찾아 둔 것이 없으면 이 화면에서 이름으로 찾는다.
    @State private var homeSpot: CLLocationCoordinate2D?
    @State private var camera: MapCameraPosition = .region(TeamPlaceView.seoul)
    @State private var hint: String?
    /// 적는 글자로 동네 이름을 미리 찾아 준다. "양재"만 적어도 "양재동"이 뜬다.
    @State private var finder: AreaFinder?
    @FocusState private var isFocused: Bool

    private static let seoul = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 37.5535, longitude: 126.9810),
        span: MKCoordinateSpan(latitudeDelta: 0.3, longitudeDelta: 0.3)
    )
    static let areaLength = 20

    private var mode: Mode {
        switch place {
        case .nearHome: .nearHome
        case .area: .area
        case .anywhere: .anywhere
        }
    }
    private var typed: String { areaName.trimmingCharacters(in: .whitespaces) }
    private var isReady: Bool { mode != .area || !typed.isEmpty }
    /// 지도에 동그라미로 표시할 자리
    private var spot: CLLocationCoordinate2D? {
        switch mode {
        case .nearHome: homeSpot
        case .area: areaCoordinate
        case .anywhere: nil
        }
    }

    var body: some View {
        TeamPage(title: tr("어디서 만날까요?"), subtitle: hint ?? (deposits ? tr("대략적인 위치만 정해요.\n약속을 올릴 때 크레딧 \(MeetPlan.deposit)을 맡기고, 만나면 돌려받아요.")
                                                                           : tr("대략적인 위치만 정해요.\n정확한 장소는 상대 팀과 같이 골라요.")), warning: warning) {
            VStack(spacing: 14) {
                map
                GlassGroup(spacing: 10) {
                    VStack(spacing: 10) {
                        row(.nearHome, icon: "house.fill", title: tr("사는 곳 근처에서"),
                            detail: home.isEmpty ? tr("두 사람 동네 근처로 잡아요.") : tr("\(home) 근처로 잡아요."))
                        row(.area, icon: "mappin.and.ellipse", title: tr("동네 정하기"), detail: tr("만나고 싶은 동네를 적어요."))
                        if mode == .area {
                            field.transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .top)))
                            if !shownGuesses.isEmpty { guesses.transition(.opacity) }
                        }
                        row(.anywhere, icon: "globe.asia.australia.fill", title: tr("어디든 좋아요"), detail: tr("상대 팀과 가까운 곳으로 잡아요."))
                    }
                }
            }
            .frame(maxWidth: 400)
            .animation(.rState, value: mode)
        } footer: {
            OnboardingPrimaryButton(title: tr("약속 올리기"), showsArrow: false, isBusy: isBusy, isReady: isReady,
                                    onNotReady: { hint = tr("동네 이름을 적어 주세요."); isFocused = true }) {
                isFocused = false
                onNext()
            }
        }
        .onboardingFocus($isFocused)
        .task {
            // 돌아왔을 때 적어 둔 동네를 다시 보여 준다.
            if case .area(let name, let latitude, let longitude) = place {
                areaName = name
                if let latitude, let longitude { areaCoordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
            }
            homeSpot = homeCoordinate
            moveMap(animated: false)
            if homeSpot == nil, !home.isEmpty, let found = await Self.locate(home, near: nil) {
                homeSpot = found
                if mode != .area { moveMap() }
            }
        }
        // 다른 보기를 골랐다가 돌아와도 다시 찾도록, 적은 이름과 고른 보기를 함께 본다.
        .task(id: "\(mode)|\(typed)") { await findArea() }
    }

    private var map: some View {
        Map(position: $camera, interactionModes: []) {
            if let spot {
                MapCircle(center: spot, radius: 2_600)
                    .foregroundStyle(ReelBrand.accent.opacity(0.2))
                    .stroke(ReelBrand.accent.opacity(0.8), lineWidth: 1.5)
            }
        }
        .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControlVisibility(.hidden)
        .frame(height: 168)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func row(_ target: Mode, icon: String, title: String, detail: String) -> some View {
        let isOn = mode == target
        return Button {
            Haptic.select()
            hint = nil
            select(target)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.title3.weight(.semibold))
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).font(.footnote).opacity(isOn ? 0.85 : 0.6).fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if isOn { Image(systemName: "checkmark").font(.headline).transition(.scale.combined(with: .opacity)) }
            }
            .foregroundStyle(isOn ? .white : .primary)
            .padding(.horizontal, 18)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .onboardingGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous), selected: isOn)
        }
        .buttonStyle(TapStyle(scale: 0.97))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var field: some View {
        TextField(tr("동네 이름, 예: 성수동"), text: $areaName)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .focused($isFocused)
            .font(.headline)
            .padding(.horizontal, 20)
            .frame(minHeight: 52)
            .onboardingGlass(in: Capsule())
            .onChange(of: areaName) { _, new in
                if new.count > Self.areaLength { areaName = String(new.prefix(Self.areaLength)) }
                hint = nil
                if finder == nil { finder = AreaFinder() }
                finder?.look(for: new.trimmingCharacters(in: .whitespaces), near: homeSpot ?? Self.seoul.center)
                // 이름이 바뀌면 예전 자리는 버린다. 새 자리는 findArea가 찾는다. (돌아와서 적어 둔 이름을 되살릴 때는 그대로 둔다.)
                let name = String(new.prefix(Self.areaLength)).trimmingCharacters(in: .whitespaces)
                if case .area(let saved, _, _) = place, saved == name { return }
                areaCoordinate = nil
                if mode == .area { place = .area(name: name, latitude: nil, longitude: nil) }
            }
    }

    /// 지금 보여 줄 추천. 이미 그 이름을 적었으면 보여 주지 않는다.
    private var shownGuesses: [AreaFinder.Guess] {
        guard isFocused, !typed.isEmpty else { return [] }
        return (finder?.guesses ?? []).filter { $0.name != typed }
    }

    /// 적는 동안 뜨는 동네 추천. 누르면 그 이름이 들어가고 지도가 그곳으로 간다.
    private var guesses: some View {
        ChipFlowLayout(spacing: 8) {
            ForEach(shownGuesses) { guess in
                Button { pick(guess) } label: {
                    VStack(spacing: 1) {
                        Text(guess.name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                        if !guess.detail.isEmpty {
                            Text(guess.detail).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .fixedSize()
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .contentShape(Capsule())
                    .onboardingGlass(in: Capsule())
                }
                .buttonStyle(TapStyle(hasHaptic: false))
                .accessibilityLabel(guess.detail.isEmpty ? guess.name : guess.name + ", " + guess.detail)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.rState, value: shownGuesses)
    }

    private func pick(_ guess: AreaFinder.Guess) {
        Haptic.select()
        let name = String(guess.name.prefix(Self.areaLength))
        areaCoordinate = nil
        place = .area(name: name, latitude: nil, longitude: nil)
        areaName = name
        isFocused = false
        // 고른 추천의 자리를 바로 찾는다. 못 찾으면 findArea가 이름으로 다시 찾는다.
        Task {
            guard let found = await finder?.locate(guess), typed == name, mode == .area else { return }
            areaCoordinate = found
            place = .area(name: name, latitude: found.latitude, longitude: found.longitude)
            moveMap()
        }
    }

    private func select(_ target: Mode) {
        switch target {
        case .nearHome:
            isFocused = false
            place = .nearHome
        case .area:
            place = .area(name: typed, latitude: areaCoordinate?.latitude, longitude: areaCoordinate?.longitude)
            if typed.isEmpty { isFocused = true }
        case .anywhere:
            isFocused = false
            place = .anywhere
        }
        moveMap()
    }

    private func moveMap(animated: Bool = true) {
        let region: MKCoordinateRegion
        if let spot {
            region = MKCoordinateRegion(center: spot, latitudinalMeters: 11_000, longitudinalMeters: 11_000)
        } else if mode == .anywhere, let homeSpot {
            region = MKCoordinateRegion(center: homeSpot, latitudinalMeters: 42_000, longitudinalMeters: 42_000)
        } else {
            region = homeSpot.map { MKCoordinateRegion(center: $0, latitudinalMeters: 30_000, longitudinalMeters: 30_000) } ?? Self.seoul
        }
        if animated {
            withAnimation(.smooth(duration: 0.9)) { camera = .region(region) }
        } else {
            camera = .region(region)
        }
    }

    /// 적은 동네를 지도에서 찾는다. 못 찾아도 이름만으로 올릴 수 있다.
    private func findArea() async {
        let name = typed
        guard mode == .area, !name.isEmpty, areaCoordinate == nil else { return }
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled else { return }
        guard let found = await Self.locate(name, near: homeSpot) else { return }
        // 찾는 사이에 이름이 바뀌었거나 다른 보기를 골랐으면 늦게 온 결과는 버린다.
        // 추천을 눌러 이미 자리를 찾았을 때도 버린다(이름만 같은 다른 동네로 바뀌지 않게).
        guard !Task.isCancelled, typed == name, mode == .area, areaCoordinate == nil else { return }
        areaCoordinate = found
        place = .area(name: name, latitude: found.latitude, longitude: found.longitude)
        moveMap()
    }

    /// 동네 이름으로 지도에서 자리를 찾는다. "성수동", "홍대"처럼 주소가 아닌 이름도 찾도록 지도 검색을 쓴다. 가까운 곳부터 찾는다.
    private static func locate(_ name: String, near: CLLocationCoordinate2D?) async -> CLLocationCoordinate2D? {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = name
        request.region = MKCoordinateRegion(center: near ?? seoul.center, latitudinalMeters: 80_000, longitudinalMeters: 80_000)
        request.resultTypes = [.address, .pointOfInterest]
        guard let item = try? await MKLocalSearch(request: request).start().mapItems.first else { return nil }
        if #available(iOS 26.0, *) { return item.location.coordinate }
        return item.placemark.coordinate
    }
}

// MARK: - 동네 이름 추천

/// 적는 글자로 동네 이름을 미리 찾아 준다 (2026-12-19 사용자 요청: "양재"라고만 적어도 "양재동"이 뜨게).
/// 애플 지도의 주소 자동 완성을 쓰고, 가게나 건물이 아닌 동네(주소)만 받는다.
@MainActor
@Observable
final class AreaFinder: NSObject, MKLocalSearchCompleterDelegate {
    struct Guess: Identifiable, Equatable {
        let id: String
        /// 동네 이름 (예: 양재동)
        let name: String
        /// 어느 시·구인지 (예: 서울특별시 서초구)
        let detail: String
        /// 지도가 준 원래 결과. 고르면 이것으로 자리를 찾는다.
        let completion: MKLocalSearchCompletion
    }

    private(set) var guesses: [Guess] = []
    @ObservationIgnored private let completer = MKLocalSearchCompleter()
    /// 지금 찾고 있는 글자. 비어 있으면 늦게 온 결과는 버린다.
    @ObservationIgnored private var query = ""
    static let limit = 4

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = .address
    }

    func look(for text: String, near center: CLLocationCoordinate2D) {
        query = text
        guard !text.isEmpty else {
            completer.cancel()
            guesses = []
            return
        }
        completer.region = MKCoordinateRegion(center: center, latitudinalMeters: 120_000, longitudinalMeters: 120_000)
        completer.queryFragment = text
    }

    /// 고른 추천의 자리
    func locate(_ guess: Guess) async -> CLLocationCoordinate2D? {
        guard let item = try? await MKLocalSearch(request: MKLocalSearch.Request(completion: guess.completion)).start().mapItems.first else { return nil }
        if #available(iOS 26.0, *) { return item.location.coordinate }
        return item.placemark.coordinate
    }

    // 지도는 결과를 메인 스레드에서 알려 준다.
    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        MainActor.assumeIsolated {
            guard !query.isEmpty else { return }
            var seen: Set<String> = []
            guesses = completer.results.compactMap { result in
                let guess = Self.guess(result)
                // 찻길 이름(양재대로, ○○길)은 동네가 아니라서 뺀다.
                if guess.name.hasSuffix("로") || guess.name.hasSuffix("길") { return nil }
                return seen.insert(guess.id).inserted ? guess : nil
            }
            .prefix(Self.limit).map { $0 }
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        MainActor.assumeIsolated { guesses = [] }
    }

    /// 지도가 "대한민국 서울특별시 서초구 양재동"처럼 긴 주소를 한 줄로 주면, 마지막 마디를 이름으로 쓰고 앞부분은 설명으로 돌린다.
    private static func guess(_ result: MKLocalSearchCompletion) -> Guess {
        // 나라 이름은 빼고 시·구만 보여 준다.
        func parts(_ text: String) -> [String] {
            text.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init).filter { $0 != "대한민국" && $0 != "South" && $0 != "Korea" }
        }
        let words = parts(result.title)
        var name = result.title
        var detail = parts(result.subtitle).joined(separator: " ")
        if words.count > 1, result.subtitle.isEmpty, let last = words.last {
            name = last
            detail = words.dropLast().joined(separator: " ")
        }
        return Guess(id: name + "|" + detail, name: name, detail: detail, completion: result)
    }
}
