import CoreLocation
import MapKit
import SwiftUI

// A08 활동지역. 지도가 화면을 채우고 조작 부품만 유리로 떠 있다.
// 규칙은 민준님 ActivityRegion.tsx와 같다: 구·시·군 한 단어, 위치를 거절해도 손으로 적어 저장할 수 있다.
// 값은 셋으로 나뉘어 OnboardingModel에 있다: 화면에 보이는 지역 이름(region), 그 이름을 지도에 표시할 자리(regionCoordinate),
// 실제 GPS 좌표(gpsCoordinate). 이름을 고쳐도 GPS 좌표는 지워지지 않고, 늦게 끝난 검색·위치 요청은 최신 선택을 덮지 않는다.

struct RegionStepView: View {
    @Environment(OnboardingModel.self) private var model
    @State private var camera: MapCameraPosition = .region(Self.seoul)
    @State private var locator = RegionLocator()
    @State private var isLocating = false
    @State private var notice: Notice?
    /// 위치를 찾지 못하면 매번 다시 묻는 창 (2026-12-18 밤 사용자 요청, 12-19 "위치를 찾지 못하면 계속 띄워줘").
    /// 한 번 거절한 뒤에는 iOS 권한 창이 다시 뜨지 않아서, 우리 창에서 왜 필요한지 말하고 설정으로 보내거나 다시 찾게 한다.
    /// 뜨는 때: 이 화면에 들어올 때마다(위치를 아직 못 얻었으면), 위치 버튼을 누를 때마다, 설정에 다녀왔는데도 꺼져 있을 때, 다시 찾았는데 또 못 찾았을 때.
    @State private var locationAsk: LocationAsk?
    /// 우리 창의 "설정 열기"로 설정에 다녀오는 중
    @State private var wentToSettings = false
    @FocusState private var isFocused: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    private enum Notice: Equatable { case denied, failed, unnamed, approximate, format, broad, unknown }
    private enum LocationAsk: String, Identifiable {
        /// 권한이 꺼져 있다. 설정에서만 켤 수 있다.
        case denied
        /// 권한은 있는데(또는 아직 답하지 않았는데) 위치가 오지 않았다. 다시 찾으면 iOS 권한 창이 다시 뜰 수 있다.
        case failed
        var id: String { rawValue }
    }

    private static let seoul = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 37.5535, longitude: 126.9810),
        span: MKCoordinateSpan(latitudeDelta: 0.24, longitudeDelta: 0.24)
    )
    private static let seoulDistricts = [
        "종로구", "중구", "용산구", "성동구", "광진구", "동대문구", "중랑구", "성북구", "강북구", "도봉구", "노원구", "은평구", "서대문구",
        "마포구", "양천구", "강서구", "구로구", "금천구", "영등포구", "동작구", "관악구", "서초구", "강남구", "송파구", "강동구"
    ]

    private var trimmed: String { model.region.trimmingCharacters(in: .whitespaces) }
    /// 서울시·부산광역시처럼 구까지 적어야 하는 이름. 광주시는 경기도에도 있어서 막지 않는다.
    private var isBroad: Bool { OnboardingModel.isBroadRegion(trimmed) }
    private var isValid: Bool { OnboardingModel.isValidRegion(trimmed) }
    /// 지금 보이는 이름이 내 위치에서 온 것이면 지도를 더 가까이 보여 준다.
    private var showsMe: Bool { model.regionIsFromGPS }
    private var suggestions: [String] {
        guard isFocused, !trimmed.isEmpty, !isValid else { return [] }
        return Array(Self.seoulDistricts.filter { $0.hasPrefix(trimmed) }.prefix(3))
    }

    var body: some View {
        Map(position: $camera) {
            // 내 위치 점은 그리지 않는다 (2026-12-19 사용자 요청: 실제 아이폰에서 까만 점으로 보여 어색하다). 동네 원과 이름표만 보인다.
            if let center = model.regionCoordinate, isValid {
                MapCircle(center: center, radius: 2_200)
                    .foregroundStyle(ReelBrand.accent.opacity(0.18))
                    .stroke(ReelBrand.accent.opacity(0.8), lineWidth: 1.5)
                Annotation("", coordinate: center, anchor: .center) {
                    Text(trimmed)
                        .font(.headline)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .modifier(MapLabelGlass())
                }
            }
        }
        .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControlVisibility(.hidden)
        .ignoresSafeArea()
        .overlay(alignment: .top) {
            VStack(spacing: 10) {
                OnboardingTitle(text: isValid && !isFocused ? tr("\(trimmed), 맞나요?") : tr("주로 지내는 동네를 알려 주세요"))
                OnboardingCaption(text: tr("가까운 팀부터 보여 줄게요!\n상대에게는 구 이름만 보여요."), isOnMap: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 76)
            .background(alignment: .top) {
                // 흐림과 바탕색을 함께 천천히 옅어지게 해서, 경계 없이 지도가 어두워진다(밝은 화면에서는 밝아진다).
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    ReelBrand.background.opacity(0.45)
                }
                .mask {
                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black.opacity(0.92), location: 0.35),
                                           .init(color: .black.opacity(0.62), location: 0.6), .init(color: .black.opacity(0.22), location: 0.82),
                                           .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
                }
                .ignoresSafeArea(.container, edges: .top)
                .allowsHitTesting(false)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { controls }
        .background(ReelBrand.background.ignoresSafeArea())
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)  // 더 커지면 글이 지도와 동네 이름을 덮는다
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.region) { await showTypedRegion() }
        .task {
            if let saved = model.regionCoordinate { focusMap(on: saved) }
            // 실제 위치를 아직 못 얻었으면 이 화면에 올 때마다 다시 찾는다. 화면이 다 밀려 들어온 다음에 시작한다.
            guard model.gpsCoordinate == nil else { return }
            try? await Task.sleep(for: .milliseconds(600))
            // 이 화면이 맨 앞에 있을 때만 찾는다. 뒤에 깔려 있을 때 찾으면 다른 화면 위에 위치 권한 창이 뜬다.
            guard !Task.isCancelled, model.path.last == .region else { return }
            // 이미 적은 동네가 있으면 이름과 지도는 건드리지 않고 위치만 얻는다.
            await useCurrentLocation(keepsName: !trimmed.isEmpty)
        }
        .onChange(of: scenePhase) {
            // 설정에서 위치를 켜고 돌아오면 이어서 찾는다. 켜지 않고 돌아왔으면 다시 묻는다.
            guard scenePhase == .active, model.path.last == .region, model.gpsCoordinate == nil else { return }
            if locator.isAllowed, notice == .denied || wentToSettings {
                wentToSettings = false
                locationAsk = nil
                Task { await useCurrentLocation(keepsName: !trimmed.isEmpty) }
            } else if wentToSettings {
                wentToSettings = false
                locationAsk = .denied
            }
        }
        .sheet(item: $locationAsk) { ask in
            OnboardingSheet(
                title: ask == .denied ? tr("위치를 켜 주시겠어요?") : tr("위치를 찾지 못했어요"),
                message: ask == .denied
                    ? tr("가까운 팀을 찾을 때만 써요.\n설정에서 위치를 ‘앱을 사용하는 동안’으로 바꿔 주세요.")
                    : tr("지금은 위치가 잡히지 않아요.\n다시 찾거나 동네 이름을 직접 적어 주세요.")
            ) {
                OnboardingPrimaryButton(title: ask == .denied ? tr("설정 열기") : tr("다시 찾기"), isWide: true, showsArrow: false) {
                    locationAsk = nil
                    if ask == .denied {
                        wentToSettings = true
                        if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
                    } else {
                        Task {
                            // 창이 다 내려간 뒤에 찾는다. 바로 또 실패해도 창이 다시 올라올 수 있다.
                            try? await Task.sleep(for: .milliseconds(450))
                            await useCurrentLocation(keepsName: !trimmed.isEmpty)
                        }
                    }
                }
                Button {
                    locationAsk = nil
                    isFocused = true
                } label: { OnboardingSecondaryLabel(title: tr("동네 이름을 직접 적을게요"), isWide: true) }
                    .onboardingSecondaryButton()
            }
        }
    }

    // MARK: 아래 조작 부품

    private var controls: some View {
        VStack(spacing: 12) {
            if let notice {
                Text(text(for: notice))
                    .font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .modifier(MapLabelGlass())
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            GlassGroup(spacing: 10) {
                VStack(spacing: 12) {
                    if !suggestions.isEmpty {
                        HStack(spacing: 8) {
                            ForEach(suggestions, id: \.self) { name in
                                Button { pick(name) } label: {
                                    Text(name)
                                        .font(.subheadline.weight(.semibold))
                                        .padding(.horizontal, 18)
                                        .frame(minHeight: 44)
                                        .contentShape(Capsule())
                                        .onboardingGlass(in: Capsule())
                                }
                                .buttonStyle(TapStyle())
                            }
                        }
                    }
                    HStack(spacing: 10) {
                        field
                        locationButton
                    }
                }
            }

            OnboardingPrimaryButton(title: tr("이 동네로 할게요"), isReady: isValid && !isLocating, onNotReady: { if !isLocating { notice = isBroad ? .broad : .format } }) {
                isFocused = false
                model.setRegionName(trimmed)
                model.advance(from: .region)
            }
            OnboardingProgressBar(progress: model.progress(.region))
        }
        .frame(maxWidth: 480)
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
        .animation(.rState, value: notice)
        .animation(.rState, value: suggestions)
    }

    private var field: some View {
        // 이름을 고치면 모델이 지도 자리만 비우고 실제 GPS는 그대로 둔다.
        let name = Binding(get: { model.region }, set: { model.setRegionName($0) })
        return HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(tr("동네 이름, 예: 마포구"), text: name)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($isFocused)
                .onSubmit { if !trimmed.isEmpty, !isValid { notice = isBroad ? .broad : .format } }
            if !model.region.isEmpty {
                Button(tr("지우기"), systemImage: "xmark.circle.fill") {
                    model.setRegionName("")
                }
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 4)
        .frame(minHeight: 54)
        .onboardingGlass(in: Capsule())
    }

    private var locationButton: some View {
        Button {
            // 권한이 꺼져 있으면 바로 실패해서 "위치를 켜 주시겠어요?" 창이 다시 뜬다.
            Task { await useCurrentLocation() }
        } label: {
            Group {
                if isLocating { ProgressView() } else {
                    Image(systemName: model.regionIsFromGPS ? "location.fill" : "location")
                        .font(.title3)
                        .foregroundStyle(ReelBrand.accent)
                }
            }
            .frame(width: 54, height: 54)
            .contentShape(Circle())
            .onboardingGlass(in: Circle())
        }
        .buttonStyle(TapStyle())
        .disabled(isLocating)
        .accessibilityLabel(notice == .denied ? tr("설정에서 위치 켜기") : tr("현재 위치로 찾기"))
    }

    private func text(for notice: Notice) -> String {
        switch notice {
        case .denied: tr("위치가 꺼져 있어요. 화살표를 누르면 켤 수 있고,\n동네 이름을 직접 적어도 돼요.")
        case .failed: tr("위치를 찾지 못했어요. 동네 이름을 직접 적어 주세요.")
        case .unnamed: tr("여기 동네 이름은 못 찾았어요. 직접 적어 주세요.")
        case .approximate: tr("동네가 다르면 직접 고쳐 주세요.")
        case .broad: tr("조금 넓어요! 구 이름으로 적어 주세요. 예: 마포구")
        case .unknown: tr("지도에는 없는 이름이에요. 맞는지 한번 봐 주세요.")
        case .format: tr("구·시·군까지 한 단어로 적어 주세요. 예: 마포구")
        }
    }

    // MARK: 동작

    private func pick(_ name: String) {
        Haptic.select()
        model.setRegionName(name)  // 예전 지도 자리가 비워져서 고른 동네로 지도가 옮겨 간다
        isFocused = false
    }

    private func focusMap(on coordinate: CLLocationCoordinate2D, isClose: Bool? = nil) {
        let meters: CLLocationDistance = isClose ?? showsMe ? 7_000 : 11_000
        withAnimation(.smooth(duration: 1.0)) {
            camera = .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: meters, longitudinalMeters: meters))
        }
    }

    /// keepsName이 참이면 실제 좌표만 얻고, 이미 적어 둔 동네 이름과 지도는 그대로 둔다.
    private func useCurrentLocation(keepsName: Bool = false) async {
        // 현재 화면이 아닌 곳에서는 시스템 권한 요청을 시작하지 않는다 (설정 복귀·지연된 Task 포함).
        guard !Task.isCancelled, model.path.last == .region, !isLocating else { return }
        if !keepsName { isFocused = false }
        notice = nil
        isLocating = true
        let revision = model.regionRevision
        defer { isLocating = false }
        do {
            let location = try await locator.current()
            guard !Task.isCancelled, model.path.last == .region else { return }  // 찾는 사이에 나갔다
            // 실제 좌표는 바로 남긴다. 이름을 못 찾아도, 사용자가 이름을 고쳐도 지워지지 않는다.
            model.setGPS(location.coordinate)
            guard !keepsName else { return }
            // 찾는 사이에 이름을 고르거나 적기 시작했으면 지도와 이름은 그 선택을 따른다.
            guard revision == model.regionRevision, !isFocused else { return }
            // 이름을 찾기 전에 지도부터 내 자리로 옮긴다.
            focusMap(on: location.coordinate, isClose: true)
            guard let region = try? await RegionLocator.district(at: location) else { notice = .unnamed; return }
            guard !Task.isCancelled, model.path.last == .region, !isFocused,
                  model.applyGPSRegion(region, at: location.coordinate, revision: revision) else { return }
            notice = .approximate
            Haptic.select()
        } catch RegionLocator.Failure.denied {
            guard !Task.isCancelled, model.path.last == .region else { return }
            notice = .denied
            if model.path.last == .region { locationAsk = .denied }
        } catch {
            guard !Task.isCancelled, model.path.last == .region else { return }
            notice = .failed
            if model.path.last == .region { locationAsk = .failed }
        }
    }

    /// 손으로 적은 동네를 지도에서 보여 준다. 지도에 표시할 자리일 뿐이고 실제 위치(GPS)로 쓰지 않는다.
    private func showTypedRegion() async {
        if isFocused || (isValid && (notice == .format || notice == .broad)) { notice = nil }
        // 이름이 바뀌면 모델이 지도 자리를 비운다. 자리가 이미 있으면(GPS에서 온 이름 등) 다시 찾지 않는다.
        guard isValid, model.regionCoordinate == nil else { return }
        let revision = model.regionRevision
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        let query = Self.seoulDistricts.contains(trimmed) ? "서울특별시 \(trimmed)" : trimmed
        let found: CLLocation
        do {
            guard let place = try await CLGeocoder().geocodeAddressString(query, in: nil, preferredLocale: Locale(identifier: "ko_KR")).first?.location else { return }
            found = place
        } catch {
            // 연결이 끊긴 것과 없는 이름을 가린다. 없는 이름이어도 막지는 않는다.
            if !Task.isCancelled, (error as? CLError)?.code == .geocodeFoundNoResult { notice = .unknown }
            return
        }
        // 찾는 사이에 이름이 또 바뀌었으면 늦게 온 결과는 버린다.
        guard !Task.isCancelled, model.applySearch(found.coordinate, revision: revision) else { return }
        focusMap(on: found.coordinate)
    }

    private struct MapLabelGlass: ViewModifier {
        func body(content: Content) -> some View {
            if #available(iOS 26.0, *) {
                content.glassEffect(.regular, in: .capsule)
            } else {
                content.background(.regularMaterial, in: Capsule())
            }
        }
    }
}

/// 위치 권한은 동네를 고르는 화면에 왔을 때 처음 묻는다.
@MainActor
final class RegionLocator: NSObject, CLLocationManagerDelegate {
    enum Failure: Error { case denied, notFound }
    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<CLLocation, Error>?

    var isAllowed: Bool { [.authorizedAlways, .authorizedWhenInUse].contains(manager.authorizationStatus) }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    private var attempt = 0
    /// 이번 요청에서 다시 찾아 본 횟수
    private var retries = 0

    func current() async throws -> CLLocation {
        guard waiting == nil else { throw Failure.notFound }
        attempt += 1
        retries = 0
        return try await withCheckedThrowingContinuation { continuation in
            waiting = continuation
            if manager.authorizationStatus == .notDetermined {
                // 처음 들어오면 iOS의 위치 권한 창이 뜬다. 답할 때까지는 기다린다.
                manager.requestWhenInUseAuthorization()
            } else {
                proceed()
            }
        }
    }

    /// 권한은 있는데 위치가 오지 않으면(실내, 시뮬레이터에 위치가 없을 때 등) 계속 돌지 않고 직접 적게 한다.
    private func startTimeout() {
        let this = attempt
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard let self, self.attempt == this else { return }
            self.manager.stopUpdatingLocation()
            self.finish(.failure(Failure.notFound))
        }
    }

    static func district(at location: CLLocation) async throws -> String {
        // 한국 주소에서 구 이름은 iOS 26의 새 주소 기능만 준다. 옛 기능은 "서울특별시"에서 멈춘다.
        var words: [String] = []
        if #available(iOS 26.0, *), let request = MKReverseGeocodingRequest(location: location) {
            request.preferredLocale = Locale(identifier: "ko_KR")
            let item = try await request.mapItems.first
            // 도쿄의 "신주쿠구"처럼 한국 밖에도 구로 끝나는 이름이 있다.
            guard item?.addressRepresentations?.region?.identifier == "KR" else { throw Failure.notFound }
            let address = item?.address
            words = (address?.shortAddress ?? address?.fullAddress ?? "").split(separator: " ").map(String.init)
        } else {
            let place = try await CLGeocoder().reverseGeocodeLocation(location, preferredLocale: Locale(identifier: "ko_KR")).first
            guard place?.isoCountryCode == "KR" else { throw Failure.notFound }
            words = [place?.subAdministrativeArea, place?.locality].compactMap { $0 }
        }
        let isMetropolis = { (word: String) in ["특별시", "광역시", "특별자치시"].contains { word.hasSuffix($0) } }
        if words.contains("세종특별자치시") { return "세종시" }  // 세종에는 구가 없다
        // 구가 있으면 구를, 없으면 시·군을 쓴다. 특별시·광역시까지만 나오면 너무 넓어서 직접 적게 한다.
        guard let found = words.first(where: { $0.hasSuffix("구") })
            ?? words.first(where: { ($0.hasSuffix("시") && !isMetropolis($0)) || $0.hasSuffix("군") }) else { throw Failure.notFound }
        return found
    }

    private func proceed() {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            manager.requestLocation()
            startTimeout()
        case .notDetermined: break
        default: finish(.failure(Failure.denied))
        }
    }

    private func finish(_ result: Result<CLLocation, Error>) {
        waiting?.resume(with: result)
        waiting = nil
        attempt += 1  // 끝난 요청의 시간 제한은 더 이상 쓰지 않는다
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in if waiting != nil { proceed() } }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in if let last = locations.last { finish(.success(last)) } }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let code = (error as? CLError)?.code
        Task { @MainActor in
            guard waiting != nil else { return }
            // 권한이 꺼져 있다고 하면 꺼진 것으로 알린다(설정을 여는 창이 뜬다).
            if code == .denied { finish(.failure(Failure.denied)); return }
            // 잠깐 못 잡은 것이면 한 번 더 찾는다. 그래도 안 되면 시간 제한이 끝낸다.
            if code == .locationUnknown, retries < 2 {
                retries += 1
                self.manager.requestLocation()
                return
            }
            finish(.failure(Failure.notFound))
        }
    }
}
