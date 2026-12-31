import CoreLocation
import MapKit
import SwiftUI

// 동네를 고르는 두 화면(가입의 동네, 약속의 만날 곳)이 함께 쓰는 지도 (2026-12-31 밤 사용자: "지금 그 지도 화면이 너무 별로야").
// 베이지색 일반 지도에 앱 색의 띠를 덮은 모양은 버렸다. 지금은 길 이름이 없는 위성 사진을 바탕색 한 가지로 물들여서 지도가 곧 바탕이 되고,
// 그 위에 동네 이름을 우리가 적는다. 이름을 누르면 커지면서 가운데로 온다. 원·핀·이름표는 얹지 않는다.

/// 화면 끝까지 깔리는 지도. 손으로 밀고 벌려 볼 수 있다. 고른 자리가 `window`의 한가운데에 온다.
struct AreaMap: View {
    /// 고른 동네(한국어 이름)
    let chosen: String?
    /// 어디든 좋다고 했다. 모든 이름이 함께 켜진다.
    var isAll = false
    /// 서울의 구 말고도 적어야 하는 이름과 그 자리
    var others: [String: CLLocationCoordinate2D] = [:]
    let spot: CLLocationCoordinate2D
    /// 가로로 보이는 거리(미터)
    let meters: CLLocationDistance
    /// 글과 단추에 가리지 않는 자리(화면 전체 좌표). `AreaGap`이 알려 준다.
    let window: CGRect
    let onPick: (String) -> Void
    /// 지도의 빈 곳을 눌렀을 때도 불린다(자판을 내린다).
    let onTouch: () -> Void

    @State private var camera: MapCameraPosition = .automatic
    /// 지도를 맞춘 자리. 자판이 올라와 `window`가 좁아진 동안에는 따라가지 않아서 지도가 들썩이지 않는다.
    @State private var held = CGRect.zero
    @State private var pulse = AreaPulse()
    /// 지도는 바탕색이 다 바뀐 다음에 서서히 떠오른다. 처음부터 덮으면 앞 화면의 색에서 이 색으로 툭 바뀐다.
    @State private var isIn = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.vibe) private var vibe

    /// 동네 하나를 골랐을 때와 서울이 다 보일 때의 거리
    static let near: CLLocationDistance = 11_000, far: CLLocationDistance = 36_000
    /// 서울의 구 이름이 모두 화면에 들어오는 가운데
    static let seoul = CLLocationCoordinate2D(latitude: 37.5650, longitude: 126.9855)

    private var tone: Tone { vibe ?? .teal.pale }
    private struct Look: Equatable { let latitude, longitude, meters: Double }
    private var look: Look { Look(latitude: spot.latitude, longitude: spot.longitude, meters: meters) }
    private var region: MapCameraPosition { .region(MKCoordinateRegion(center: spot, latitudinalMeters: meters, longitudinalMeters: meters)) }

    var body: some View {
        GeometryReader { proxy in
            let whole = proxy.frame(in: .global)
            let open = window.offsetBy(dx: -whole.minX, dy: -whole.minY)
            let names = AreaNames(chosen: chosen, isAll: isAll, others: others, open: open, origin: whole.origin, width: whole.width, grows: typeSize.isAccessibilitySize)
            MapReader { map in
                Map(position: $camera, bounds: MapCameraBounds(minimumDistance: 16_000, maximumDistance: 260_000), interactionModes: [.pan, .zoom])
                    .mapStyle(.imagery)
                    .mapControlVisibility(.hidden)
                    // 고른 자리와 지도 회사 표시가 위의 글과 아래의 칸에 가리지 않게 한다.
                    .safeAreaPadding(.top, held.isEmpty ? 0 : max(0, held.minY - whole.minY))
                    .safeAreaPadding(.bottom, held.isEmpty ? 0 : max(0, whole.maxY - held.maxY))
                    .onMapCameraChange(frequency: .continuous) { _ in pulse.beat &+= 1 }
                    .modifier(Dyed(tone: tone))
                    .accessibilityHidden(true)
                    // 이름을 정확히 누르지 않아도 가장 가까운 동네가 골라진다.
                    .simultaneousGesture(SpatialTapGesture(coordinateSpace: .global).onEnded { tap in
                        onTouch()
                        let point = CGPoint(x: tap.location.x - whole.minX, y: tap.location.y - whole.minY)
                        if let name = names.nearest(to: point, on: map) { onPick(name) }
                    })
                    .overlay { AreaLetters(names: names, map: map, pulse: pulse, tone: tone, onPick: onPick) }
            }
            // 자판이 올라오면 빈자리의 아래 끝이 화면 가운데보다 위로 간다.
            .onChange(of: window, initial: true) { _, new in if held.isEmpty || new.maxY > whole.midY { held = new } }
        }
        .background(tone.ground)
        .overlay(alignment: .top) { shade(220) }
        .overlay(alignment: .bottom) { shade(220).rotationEffect(.degrees(180)) }
        .opacity(isIn ? 1 : 0)
        .onAppear {
            camera = region
            withAnimation(.easeInOut(duration: 0.6).delay(0.3)) { isIn = true }
        }
        .onChange(of: look) { withAnimation(reducesMotion ? nil : .smooth(duration: 1.1)) { camera = region } }
        // 움직임 없이 한 번에 건너뛰면(동작 줄이기) 지도가 아직 새 자리를 모를 때 소식이 한 번만 온다. 자리를 잡을 때까지 이름을 다시 놓는다.
        .task(id: look) {
            for wait in [0.05, 0.15, 0.3, 0.6, 1.0] {
                guard (try? await Task.sleep(for: .seconds(wait))) != nil else { return }
                pulse.beat &+= 1
            }
        }
        .ignoresSafeArea()
    }

    /// 글과 단추가 놓이는 위아래는 지도가 조금 깊어진다. 지도와 같은 색이라 띠로 보이지 않는다.
    private func shade(_ height: CGFloat) -> some View {
        LinearGradient(stops: (0...12).map { i in
            let at = Double(i) / 12
            return .init(color: tone.dye.dark.opacity(0.55 * (1 - ease(at))), location: at)
        }, startPoint: .top, endPoint: .bottom)
        .frame(height: height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 지도 사진을 바탕색 한 가지로 물들인다. 가장 어두운 곳(강)과 가장 밝은 곳(건물)도 모두 같은 색상이다.
/// 땅은 가운데 밝기에 두고 흰색만 훨씬 밝게 해서, 강이 짙게 보이고 왼쪽 아래의 지도 회사 표시도 또렷하다.
private struct Dyed: ViewModifier {
    let tone: Tone
    func body(content: Content) -> some View {
        content
            .grayscale(1)
            .contrast(1.05)
            .colorMultiply(tone.dye.span)
            .overlay { tone.dye.dark.blendMode(.plusLighter).allowsHitTesting(false) }
            .compositingGroup()
    }
}

/// 지도가 움직일 때마다 뛴다. 지도는 그대로 두고 이름의 자리만 다시 잡게 한다.
@MainActor
@Observable
private final class AreaPulse { var beat = 0 }

// MARK: - 지도에 적는 이름

/// 어느 이름을 어디에 어떤 크기로 적을지 정한다.
@MainActor
private struct AreaNames {
    let chosen: String?
    let isAll: Bool
    let others: [String: CLLocationCoordinate2D]
    /// 글과 단추에 가리지 않는 자리(지도 좌표)
    let open: CGRect
    /// 지도가 화면에서 시작하는 자리와 너비
    let origin: CGPoint
    let width: CGFloat
    /// 글씨를 아주 크게 쓰는 사람에게는 지도의 이름도 키운다.
    let grows: Bool

    struct Mark: Identifiable {
        let id: String
        let title: String
        let point: CGPoint
        let size: CGFloat
        let isOn: Bool
        /// 앞서 적은 이름과 겹치면 적지 않는다. 벌려 보면 나온다.
        let isShown: Bool
        /// 위의 제목과 아래 단추 쪽으로 가면 옅어진다.
        let fade: Double
    }

    func marks(on map: MapProxy) -> [Mark] {
        // 왼쪽 아래에는 지도 회사 표시가 있어서 이름을 적지 않는다.
        var taken = open.isEmpty ? [] : [CGRect(x: 0, y: open.maxY - 32, width: 130, height: 60)]
        let seoul = RegionStepView.seoulDistricts.filter { $0 != chosen && others[$0] == nil }
        // 고른 이름, 서울 밖의 이름, 서울의 구 차례로 자리를 잡는다. 앞의 것이 먼저 적힌다.
        var all: [String] = []
        if let chosen { all.append(chosen) }
        all += others.keys.filter { $0 != chosen }.sorted()
        all += seoul
        return all.compactMap { name in
            guard let spot = others[name] ?? Districts.spot(name), let seen = map.convert(spot, to: .global) else { return nil }
            let point = CGPoint(x: seen.x - origin.x, y: seen.y - origin.y)
            let isOn = name == chosen, title = isOn ? Districts.short(name) : Districts.shown(name)
            let size: CGFloat = (isOn ? 46 : isAll ? 15 : 17) * (grows ? 1.3 : 1)
            let box = Self.box(title, size), rect = CGRect(x: point.x - box.width / 2, y: point.y - box.height / 2, width: box.width, height: box.height)
            let isShown = !taken.contains { $0.intersects(rect) }
            if isShown { taken.append(rect.insetBy(dx: -3, dy: 0)) }
            let above = Double(rect.minY - open.minY), below = Double(open.maxY - rect.maxY)
            // 화면 옆으로 나가는 이름은 잘려 보이기 전에 사라진다.
            let side = ease((Double(min(rect.minX, width - rect.maxX)) - 2) / 12)
            let fade: Double = open.isEmpty ? side : side * ease((above + 6) / 26) * ease((below + 6) / 26)
            return Mark(id: name, title: title, point: point, size: size, isOn: isOn, isShown: isShown, fade: fade)
        }
    }

    func nearest(to point: CGPoint, on map: MapProxy) -> String? {
        marks(on: map).filter { $0.isShown && $0.fade > 0.4 }
            .map { ($0.id, hypot($0.point.x - point.x, $0.point.y - point.y)) }
            .min { $0.1 < $1.1 }.flatMap { $0.1 < 64 ? $0.0 : nil }
    }

    private static var boxes: [String: CGSize] = [:]
    /// 글자가 차지하는 크기. 지도가 움직이는 동안 자꾸 재지 않게 기억해 둔다.
    private static func box(_ title: String, _ size: CGFloat) -> CGSize {
        let key = "\(title)|\(Int(size))"
        if let known = boxes[key] { return known }
        let new = (title as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: .bold)])
        boxes[key] = new
        return new
    }
}

private struct AreaLetters: View {
    let names: AreaNames
    let map: MapProxy
    let pulse: AreaPulse
    let tone: Tone
    let onPick: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        let _ = pulse.beat
        ZStack {
            ForEach(names.marks(on: map)) { mark in
                AreaLetter(title: mark.title, size: mark.size)
                    .foregroundStyle(tone.ink)
                    .shadow(color: tone.dye.dark.opacity(0.7), radius: 5)
                    .opacity(mark.isShown ? 1 : 0)
                    .animation(reducesMotion ? nil : .smooth(duration: 0.8), value: mark.size)
                    .animation(.smooth(duration: 0.3), value: mark.isShown)
                    .opacity(mark.fade)
                    .accessibilityElement()
                    .accessibilityLabel(mark.title)
                    .accessibilityAddTraits(mark.isOn ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { onPick(mark.id) }
                    .accessibilityHidden(!mark.isShown || mark.fade < 0.4)
                    .position(mark.point)
            }
        }
        // 이름의 자리는 늘 지도에 붙어 다닌다. 다른 것이 움직일 때 따라 미끄러지지 않는다.
        .transaction { $0.animation = nil }
        .allowsHitTesting(false)
    }
}

/// 크기가 바뀌는 동안에도 또렷한 글자
private struct AreaLetter: View, Animatable {
    let title: String
    var size: CGFloat
    var animatableData: CGFloat {
        get { size }
        set { size = newValue }
    }
    var body: some View { Text(title).font(.system(size: size, weight: .bold)).fixedSize() }
}

/// 지도가 그대로 보이는 빈자리. 그 자리를 지도에 알려 준다.
struct AreaGap: View {
    @Binding var window: CGRect
    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { window = $0 }
    }
}

// MARK: - 아래의 찾는 칸

/// 찾는 칸 위에 뜨는 칩 하나
struct AreaChip: Identifiable, Equatable {
    let id: String
    let title: String
    var detail = ""
    var isOn = false
}

/// 찾는 칸과, 적는 동안 그 위에 뜨는 추천. 지도 위에 떠 있어서 모두 유리다.
struct AreaBar<Trailing: View>: View {
    let chips: [AreaChip]
    let prompt: String
    @Binding var text: String
    @FocusState.Binding var isFocused: Bool
    let onPick: (AreaChip) -> Void
    let onSubmit: () -> Void
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(spacing: 12) {
            if !chips.isEmpty { row.transition(.opacity) }
            HStack(spacing: 8) {
                SearchPill(prompt: prompt, text: $text, isFocused: $isFocused, submit: .done, onSubmit: onSubmit)
                trailing
            }
        }
        .animation(.smooth(duration: 0.3), value: chips.isEmpty)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private var row: some View {
        ScrollView(.horizontal) {
            GlassGroup(spacing: 2) {
                HStack(spacing: 8) {
                    ForEach(chips) { chip in
                        Button { onPick(chip) } label: { label(chip) }
                            .buttonStyle(TapStyle(hasHaptic: false, bounce: 0))
                            .accessibilityLabel(chip.detail.isEmpty ? chip.title : chip.title + ", " + chip.detail)
                            .accessibilityAddTraits(chip.isOn ? .isSelected : [])
                    }
                }
            }
            .padding(.horizontal, VibePageMetrics.edge)
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .padding(.horizontal, -VibePageMetrics.edge)
        .padding(.vertical, -4)
    }

    private func label(_ chip: AreaChip) -> some View {
        VStack(spacing: 1) {
            Text(chip.title).font(.subheadline.weight(.bold))
            if !chip.detail.isEmpty { Text(chip.detail).font(.caption2.weight(.medium)).lineLimit(1).frame(maxWidth: 200) }
        }
        .fixedSize()
        .padding(.horizontal, 17)
        .frame(minHeight: 46)
        .contentShape(Capsule())
        .modifier(AreaGlass(isOn: chip.isOn))
        .animation(.smooth(duration: 0.3), value: chip.isOn)
    }
}

/// 지도 위의 유리. 고른 것은 단추처럼 밝게 찬다.
struct AreaGlass: ViewModifier {
    var isOn = false
    @Environment(\.vibe) private var vibe
    func body(content: Content) -> some View {
        let tone = vibe ?? .teal.pale, fill = isOn ? tone.ink : tone.plate.opacity(0.62)
        let content = content.foregroundStyle(isOn ? tone.deep : .white)
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.tint(fill).interactive(), in: .capsule)
        } else {
            content.background(fill, in: Capsule())
        }
    }
}
