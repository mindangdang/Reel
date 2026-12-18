import SwiftUI
import SceneKit
import CoreMotion

// 완성된 프로필 카드. 두께가 있는 진짜 3D 카드다 (2026-12-18 사용자 요청).
// 손가락으로 돌리면 앞면(사진·이름)과 뒷면(소개·관심사)을 볼 수 있고, 한 번 누르면 뒤집힌다.
// 2026-12-18 저녁에 겉모습을 새로 만들었다 (사용자 요청: "요즘 스타일로 완전 다시"):
// 무지개 박 글자와 무지개 테두리를 걷어 내고, 사진이 주인공인 유리 카드로 바꿨다.
// 앞면은 사진이 가득 차고 아래로 갈수록 사진이 스르륵 흐려지며 그 위에 큰 이름이 얹힌다.
// 뒷면은 같은 사진을 크게 흐린 바탕 위에 흰 글자만 얹는다. 빛은 카드를 기울일 때 스치는 은은한 윤기뿐이다.
// 실물 카드라서 밝은 화면에서도 어두운 화면에서도 같은 색이다.

struct HoloCardInfo: Equatable {
    var photo: UIImage?
    var name: String
    var detail: String
    var bio: String
    /// 관심사
    var tags: [String]
    /// 키·MBTI 같은 선택 정보
    var facts: [String]
    /// 학교·하는 일·성격처럼 나를 설명하는 말
    var about: [String] = []
    /// AI로 만든 프로필 사진이면 앞면에 표시를 붙인다.
    var photoIsAI = false
    /// 나이를 본인인증으로 확인했는지. 본인이 적은 나이면 확인 표시를 붙이지 않는다.
    var isAgeVerified = true
    /// "○○ 님과 한 팀" 같은 한 줄
    var teammate: String?
    /// "Instagram @아이디" 같은 연결한 소셜 미디어
    var socials: [String] = []
}

struct HoloProfileCard: View {
    let info: HoloCardInfo
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var flips = 0

    /// 화면을 읽어 주는 기능에는 카드 앞뒤에 적힌 것을 한 번에 들려준다.
    private var spoken: String {
        var parts: [String] = [info.name, info.detail, info.bio]
        if info.photoIsAI { parts.append(tr("AI로 생성된 프로필")) }
        parts += info.tags
        parts += info.about
        parts += info.facts
        parts += info.socials
        if let teammate = info.teammate { parts.append(teammate) }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    var body: some View {
        HoloCardScene(info: info, isStill: reduceMotion, flips: flips)
            .background(alignment: .bottom) {
                // 카드 아래에 깔리는 빛 번짐
                Ellipse()
                    .fill(Color.black.opacity(0.3))
                    .frame(width: 210, height: 22)
                    .blur(radius: 18)
                    .offset(y: -24)
            }
            .accessibilityElement()
            .accessibilityLabel(spoken)
            .accessibilityAddTraits(.isImage)
            .accessibilityAction { flips += 1 }
    }
}

// MARK: - 3D 장면

private struct HoloCardScene: UIViewRepresentable {
    let info: HoloCardInfo
    let isStill: Bool
    let flips: Int

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.isPlaying = true
        view.scene = context.coordinator.makeScene()
        context.coordinator.apply(info)
        context.coordinator.start(in: view, isStill: isStill)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.apply(info)
        context.coordinator.isStill = isStill
        context.coordinator.flip(to: flips)
    }

    static func dismantleUIView(_ view: SCNView, coordinator: Coordinator) { coordinator.stop() }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isStill = false
        private var info: HoloCardInfo?
        private let card = SCNNode()
        private let front = SCNMaterial()
        private let back = SCNMaterial()
        private var link: CADisplayLink?
        private let motion = CMMotionManager()
        private var base: (roll: Double, pitch: Double)?

        // 돌리기: angle은 세로축 회전(라디안), target은 놓았을 때 돌아갈 면.
        private var angle = -Double.pi * 2
        private var velocity = 0.0
        private var target = 0.0
        private var pitch = 0.0
        private var grabAngle = 0.0
        private var isDragging = false
        private var time = 0.0
        private var lean = CGSize.zero
        private var seenFlips = 0

        // 크기: 카드 너비가 1. 종횡비는 300:420.
        private static let size = CGSize(width: 1, height: 1.4)
        private static let depth: CGFloat = 0.014

        func makeScene() -> SCNScene {
            let scene = SCNScene()
            scene.lightingEnvironment.contents = HoloArt.environment
            scene.lightingEnvironment.intensity = 1.6

            let camera = SCNNode()
            camera.camera = SCNCamera()
            camera.camera?.fieldOfView = 26
            camera.position = SCNVector3(0, 0, 3.7)
            scene.rootNode.addChildNode(camera)

            let light = SCNNode()
            light.light = SCNLight()
            light.light?.type = .directional
            light.light?.intensity = 700
            light.eulerAngles = SCNVector3(-0.5, -0.45, 0)
            scene.rootNode.addChildNode(light)

            // 몸통: 연속 곡률 모서리로 뽑아낸 두께. 테두리가 홀로그램 박으로 빛난다.
            let outline = RoundedRectangle(cornerRadius: 26.0 / 300, style: .continuous)
                .path(in: CGRect(x: -Self.size.width / 2, y: -Self.size.height / 2, width: Self.size.width, height: Self.size.height))
            let bezier = UIBezierPath(cgPath: outline.cgPath)
            bezier.flatness = 0.0015
            let body = SCNShape(path: bezier, extrusionDepth: Self.depth)
            body.chamferRadius = 0.004
            let edge = SCNMaterial()
            edge.lightingModel = .physicallyBased
            // 테두리는 무지개 박이 아니라 맑은 은빛 유리. 주변 빛이 비치는 정도만 남긴다.
            edge.diffuse.contents = UIColor(white: 0.96, alpha: 1)
            edge.metalness.contents = 1.0
            edge.roughness.contents = 0.22
            body.materials = [edge]
            card.addChildNode(SCNNode(geometry: body))

            // 앞면과 뒷면: 몸통보다 조금 작게 얹어서 가장자리에 박 테두리가 남는다.
            for (material, isBack) in [(front, false), (back, true)] {
                material.lightingModel = .physicallyBased
                material.clearCoat.contents = 1.0
                material.clearCoatRoughness.contents = 0.06
                material.blendMode = .alpha
                material.shaderModifiers = [.surface: HoloArt.shader]
                let plane = SCNPlane(width: Self.size.width * 0.957, height: Self.size.height * 0.969)
                plane.materials = [material]
                let node = SCNNode(geometry: plane)
                node.position.z = Float(Self.depth / 2 + 0.0012) * (isBack ? -1 : 1)
                if isBack { node.eulerAngles.y = .pi }
                card.addChildNode(node)
            }
            scene.rootNode.addChildNode(card)
            return scene
        }

        /// 카드에 적힌 내용이 바뀌면 앞·뒷면 그림과 박 지도를 다시 굽는다.
        func apply(_ new: HoloCardInfo) {
            guard new != info else { return }
            info = new
            front.diffuse.contents = HoloArt.render(CardFront(info: new, mode: .color))
            front.metalness.contents = HoloArt.render(CardFront(info: new, mode: .foil))
            front.roughness.contents = HoloArt.render(CardFront(info: new, mode: .rough))
            back.diffuse.contents = HoloArt.render(CardBack(info: new, mode: .color))
            back.metalness.contents = HoloArt.render(CardBack(info: new, mode: .foil))
            back.roughness.contents = HoloArt.render(CardBack(info: new, mode: .rough))
        }

        func start(in view: SCNView, isStill: Bool) {
            self.isStill = isStill
            if isStill { angle = 0 }
            #if DEBUG
            // 확인용: `-cardback YES`로 실행하면 뒷면부터 보인다.
            if UserDefaults.standard.bool(forKey: "cardback") { target = .pi }
            #endif
            let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
            pan.delegate = self
            view.addGestureRecognizer(pan)
            view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
            let link = CADisplayLink(target: self, selector: #selector(step(_:)))
            link.add(to: .main, forMode: .common)
            self.link = link
            // 휴대폰을 기울이면 카드도 살짝 따라 기운다. 시뮬레이터에는 센서가 없다.
            if !isStill, motion.isDeviceMotionAvailable {
                motion.deviceMotionUpdateInterval = 1.0 / 30
                motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
                    guard let attitude = data?.attitude else { return }
                    let roll = attitude.roll, tip = attitude.pitch
                    MainActor.assumeIsolated { self?.leaned(roll: roll, pitch: tip) }
                }
            }
            turn()
        }

        private func leaned(roll: Double, pitch tip: Double) {
            let origin = base ?? (roll, tip)
            base = origin
            let x = max(-1, min(1, (roll - origin.roll) / 0.5))
            let y = max(-1, min(1, (tip - origin.pitch) / 0.5))
            lean = CGSize(width: lean.width + (x - lean.width) * 0.2, height: lean.height + (y - lean.height) * 0.2)
        }

        func stop() {
            link?.invalidate()
            link = nil
            motion.stopDeviceMotionUpdates()
        }

        func flip(to count: Int) {
            guard count != seenFlips else { return }
            seenFlips = count
            target += .pi
        }

        @objc private func tap() {
            Haptic.select()
            target += .pi
        }

        // 세로로 끄는 건 화면 스크롤에 양보한다.
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.x) > abs(speed.y)
        }

        @objc private func pan(_ recognizer: UIPanGestureRecognizer) {
            let moved = recognizer.translation(in: recognizer.view)
            switch recognizer.state {
            case .began:
                isDragging = true
                grabAngle = angle
                velocity = 0
            case .changed:
                angle = grabAngle + Double(moved.x) / 95
                pitch = max(-0.4, min(0.4, Double(moved.y) / 260))
            default:
                isDragging = false
                velocity = Double(recognizer.velocity(in: recognizer.view).x) / 95
                // 던진 세기만큼 더 돌다가 가까운 면에서 멈춘다.
                let landed = ((angle + velocity * 0.32) / .pi).rounded() * .pi
                if Int((landed / .pi).rounded()) != Int((target / .pi).rounded()) { Haptic.select() }
                target = landed
            }
        }

        @objc private func step(_ link: CADisplayLink) {
            let delta = min(max(link.targetTimestamp - link.timestamp, 0), 1.0 / 30)
            time += delta
            if !isDragging {
                // 스프링으로 목표 면에 돌아간다.
                velocity += ((target - angle) * 26 - velocity * 7) * delta
                angle += velocity * delta
                pitch += (0 - pitch) * min(1, delta * 7)
            }
            turn()
        }

        private func turn() {
            let settled = !isDragging && abs(target - angle) < 0.6
            let sway = isStill || !settled ? 0 : sin(time * 0.9) * 0.17
            let nod = isStill || !settled ? 0 : cos(time * 0.7) * 0.05
            card.eulerAngles = SCNVector3(
                Float(pitch + nod + Double(lean.height) * 0.22),
                Float(angle + sway + Double(lean.width) * 0.3),
                0
            )
            let grow = isStill ? 1 : min(1, time / 0.7)
            let scale = Float(0.55 + 0.45 * (1 - pow(1 - grow, 3)))
            card.scale = SCNVector3(scale, scale, scale)
        }
    }
}

// MARK: - 빛과 재료

private enum HoloArt {
    /// 카드 면 그림을 굽는다. 3배로 구워서 가까이 봐도 글자가 선명하다.
    @MainActor
    static func render(_ view: some View) -> UIImage? {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        renderer.isOpaque = false
        return renderer.uiImage
    }

    /// 홀로그램 빛 계산 (SceneKit 표면 셰이더).
    /// 무지개 줄이나 번쩍이는 빛줄기가 아니라, 하늘색·분홍·보라·연노랑·민트가 물처럼 섞인 색 얼룩이다.
    /// 얼룩의 자리는 면이 바라보는 방향에 따라 정해져서 카드를 돌리면 색이 천천히 흘러간다.
    /// 박 지도(metalness)가 밝은 곳은 이 색으로 덮이고, 사진과 잉크 글자는 제 색 그대로 남는다.
    static let shader = """
    #pragma body
    float2 holoUV = _surface.diffuseTexcoord;
    float3 holoN = normalize(_surface.normal);
    float3 holoV = normalize(_surface.view);
    float holoFoil = _surface.metalness;
    float holoAlpha = _surface.diffuse.a;
    float holoGlossy = 1.0 - smoothstep(0.5, 0.9, _surface.roughness);
    float3 holoR = reflect(-holoV, holoN);
    float holoT = holoR.x * 2.2 + holoR.y * 1.5;

    float2 holoP = holoUV * float2(2.0, 2.8);
    float2 holoQ = holoP + 0.45 * float2(sin(holoP.y * 1.9 + holoT * 1.4), cos(holoP.x * 1.6 - holoT * 1.1));
    holoQ += 0.3 * float2(sin(holoQ.y * 2.7 - holoT * 0.9 + 1.7), cos(holoQ.x * 2.3 + holoT * 1.2 + 0.6));
    float holoA = 0.5 + 0.5 * sin(holoQ.x * 1.7 + holoQ.y * 1.1 + holoT * 1.8);
    float holoB = 0.5 + 0.5 * sin(holoQ.y * 2.1 - holoQ.x * 0.9 - holoT * 1.3 + 2.1);
    float3 holoColor = mix(float3(0.60, 0.84, 1.0), float3(1.0, 0.70, 0.90), smoothstep(0.15, 0.85, holoA));
    holoColor = mix(holoColor, float3(0.76, 0.68, 1.0), smoothstep(0.3, 0.9, holoB) * 0.75);
    holoColor = mix(holoColor, float3(1.0, 0.96, 0.76), smoothstep(0.62, 1.0, holoA * holoB + 0.3) * 0.8);
    holoColor = mix(holoColor, float3(0.66, 1.0, 0.92), smoothstep(0.55, 1.0, (1.0 - holoA) * holoB + 0.22) * 0.7);

    // 넓고 부드러운 윤기 (줄 모양 반사광은 쓰지 않는다)
    float holoSheen = pow(max(0.0, 1.0 - abs(holoR.x + holoR.y * 0.3 - 0.12) * 1.4), 3.0);
    // 인쇄물 같은 고운 입자
    float holoGrain = fract(sin(dot(floor(holoUV * float2(900.0, 1260.0)), float2(12.9898, 78.233))) * 43758.5453) - 0.5;

    // 진한 박(0.9 이상): 은박 위로 무지개가 흐르는 홀로그램. 글자와 로고에만 쓴다 (2026-12-18 레퍼런스: 검은 카드 위 홀로그램 숫자, 홀로그램 스티커).
    float holoPrism = smoothstep(0.86, 0.96, holoFoil);
    // 진짜 홀로그램 박처럼: 아주 가는 무지개 결(회절 줄무늬)이 비스듬히 깔리고, 카드를 기울이면 결을 따라 색이 미끄러진다.
    float holoGrating = (holoUV.x * 0.55 + holoUV.y) * 46.0 + holoT * 3.2;
    float holoBands = 0.5 + 0.5 * sin(holoGrating);
    float holoHue = holoT * 0.5 + holoUV.y * 0.9 + holoUV.x * 0.5 + holoBands * 0.16 + 0.1 * sin(holoQ.x * 2.2 + holoQ.y);
    float3 holoSpectrum = 0.5 + 0.5 * cos(6.28318 * (holoHue + float3(0.0, 0.33, 0.67)));
    // 탁한 색을 빼고 맑은 파스텔로: 은빛을 바탕에 깔고 무지개를 얹는다
    float3 holoPrismColor = mix(float3(0.9, 0.91, 0.96), holoSpectrum, 0.7);
    holoPrismColor = mix(holoPrismColor, float3(1.0), smoothstep(0.82, 1.0, holoBands) * 0.18);
    // 빛이 정면으로 닿는 순간만 하얗게 번쩍인다
    holoPrismColor += float3(holoSheen) * 0.6;
    // 반짝이 가루: 아주 작은 점들이 각도에 따라 하나씩 켜졌다 꺼진다
    float2 holoCell = floor(holoUV * float2(240.0, 336.0));
    float holoSeed = fract(sin(dot(holoCell, float2(41.3, 289.1))) * 15731.7);
    float holoGlint = step(0.975, holoSeed) * pow(max(0.0, sin(holoT * 7.0 + holoSeed * 80.0)), 12.0);
    holoPrismColor += float3(holoGlint) * 1.1;
    holoColor = mix(holoColor, holoPrismColor, holoPrism);
    holoFoil = mix(holoFoil, 1.0, holoPrism);

    float3 holoBase = mix(_surface.diffuse.rgb, holoColor, holoFoil);
    holoBase += (holoColor - float3(0.8)) * 0.06 * (1.0 - holoFoil) * holoGlossy;
    holoBase += float3(holoSheen) * (0.06 + holoFoil * 0.16) * holoGlossy;
    holoBase += float3(holoGrain) * 0.05 * holoFoil;
    // 펄 바탕(뒷면)에도 반짝이 가루를 옅게
    holoBase += float3(holoGlint) * 0.4 * holoFoil * (1.0 - holoPrism);
    _surface.emission.rgb += holoBase * holoAlpha;
    _surface.diffuse.rgb = float3(0.0);
    """

    /// 카드에 비치는 주변 풍경. 사진 촬영장처럼 길쭉한 조명 몇 개와 색 있는 빛을 둔다.
    /// 카드가 돌면 이 조명이 표면을 훑고 지나가서 실제 광택처럼 보인다.
    static let environment: UIImage = {
        let size = CGSize(width: 1024, height: 512)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let canvas = context.cgContext
            let space = CGColorSpaceCreateDeviceRGB()
            let sky = [UIColor(red: 0.62, green: 0.66, blue: 0.85, alpha: 1), UIColor(red: 0.2, green: 0.2, blue: 0.32, alpha: 1), UIColor(red: 0.08, green: 0.08, blue: 0.14, alpha: 1)]
            if let gradient = CGGradient(colorsSpace: space, colors: sky.map(\.cgColor) as CFArray, locations: [0, 0.55, 1]) {
                canvas.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            func glow(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: UIColor) {
                guard let gradient = CGGradient(colorsSpace: space, colors: [color.cgColor, color.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1]) else { return }
                canvas.drawRadialGradient(gradient, startCenter: CGPoint(x: x, y: y), startRadius: 0, endCenter: CGPoint(x: x, y: y), endRadius: radius, options: [])
            }
            glow(180, 150, 150, UIColor(red: 1, green: 0.55, blue: 0.85, alpha: 0.41))
            glow(520, 230, 190, UIColor(red: 0.45, green: 0.75, blue: 1, alpha: 0.41))
            glow(860, 170, 150, UIColor(red: 0.55, green: 1, blue: 0.9, alpha: 0.36))
            glow(700, 330, 120, UIColor(red: 1, green: 0.85, blue: 0.55, alpha: 0.32))
            glow(330, 330, 130, UIColor(red: 0.7, green: 0.55, blue: 1, alpha: 0.36))
            // 길쭉한 조명
            canvas.setFillColor(UIColor.white.cgColor)
            for (x, width) in [(90.0, 26.0), (300.0, 12.0), (470.0, 34.0), (640.0, 10.0), (790.0, 30.0), (960.0, 14.0)] {
                canvas.fill(CGRect(x: x, y: 60, width: width, height: 300))
            }
        }
    }()
}

// MARK: - 카드 면 그림

/// 같은 배치를 두 번 굽는다. color는 눈에 보이는 그림, foil은 어디가 홀로그램 박인지 알려 주는 흑백 지도(흰 곳이 박).
/// rough는 표면이 얼마나 거친지(흰 곳이 무광)다. 잉크로 찍힌 글자는 무광이라 빛이 얹히지 않는다.
private enum FaceMode { case color, foil, rough }

private func shade(_ mode: FaceMode, _ color: Color, foil: Double, matte: Bool = false) -> Color {
    switch mode {
    case .color: color
    case .foil: Color(white: foil)
    case .rough: Color(white: matte ? 1 : 0.22)
    }
}

private enum CardInk {
    static let main = Color(red: 0.07, green: 0.06, blue: 0.2)
    static let silver = Color(red: 0.82, green: 0.82, blue: 0.9)
    static let pearl = Color(red: 0.84, green: 0.83, blue: 0.94)
    static let faceSize = CGSize(width: 300, height: 420)
    static let radius: CGFloat = 22
}

private extension View {
    /// 박 지도를 구울 때는 색 대신 박의 세기(0...1)를 회색으로 칠한다.
    func paint(_ color: Color, foil: Double, matte: Bool = false, in mode: FaceMode) -> some View {
        foregroundStyle(shade(mode, color, foil: foil, matte: matte))
    }
}

/// 카드 바탕에 쓰는 사진. 없으면 기본 그림을 쓴다.
private struct CardPhoto: View {
    let photo: UIImage?

    var body: some View {
        Group {
            if let photo {
                Image(uiImage: photo).resizable().scaledToFill()
            } else {
                Image("DefaultProfile").resizable().scaledToFill().padding(-24).background(Color(white: 0.8))
            }
        }
        .frame(width: CardInk.faceSize.width, height: CardInk.faceSize.height)
        .clipped()
    }
}

/// 앞면: 사진이 카드를 가득 채운다. 아래로 갈수록 사진이 흐려지고 어두워져서, 선이나 띠 없이도 글자가 또렷하다.
/// 글자는 모두 가운데에 맞춘다. 반짝이는 것은 확인 표시 하나뿐이다.
private struct CardFront: View {
    let info: HoloCardInfo
    let mode: FaceMode

    var body: some View {
        ZStack {
            if mode == .color {
                CardPhoto(photo: info.photo)
                // 아래쪽만 흐린 사진을 덧대서 자연스럽게 번지게 한다 (요즘 사진 카드의 "점점 흐려지는" 바닥)
                CardPhoto(photo: info.photo)
                    .blur(radius: 22, opaque: true)
                    .mask {
                        LinearGradient(stops: [.init(color: .clear, location: 0.46), .init(color: .black, location: 0.74)], startPoint: .top, endPoint: .bottom)
                    }
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.3), location: 0),
                        .init(color: .black.opacity(0), location: 0.2),
                        .init(color: .black.opacity(0), location: 0.48),
                        .init(color: .black.opacity(0.5), location: 0.78),
                        .init(color: .black.opacity(0.66), location: 1)
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            } else {
                shade(mode, .black, foil: 0)
            }

            VStack(spacing: 0) {
                HStack(alignment: .center) {
                    Image("ReelLogo").renderingMode(.template).resizable().scaledToFit().frame(height: 18)
                        .paint(.white, foil: 0, in: mode)
                    Spacer()
                    if info.photoIsAI {
                        Label(tr("AI로 생성된 프로필"), systemImage: "sparkles")
                            .font(.system(size: 10, weight: .semibold))
                            .paint(.white.opacity(0.9), foil: 0, in: mode)
                    }
                }
                Spacer()
                Text(info.name)
                    .font(.system(size: 46, weight: .heavy))
                    .tracking(-1.2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .paint(.white, foil: 0, in: mode)
                HStack(spacing: 5) {
                    Text(info.detail)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .paint(.white.opacity(0.86), foil: 0, in: mode)
                    if info.isAgeVerified {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .paint(.white, foil: 1, in: mode)
                    }
                }
                .padding(.top, 2)
                if !info.tags.isEmpty {
                    // 옅은 유리 알약. 진한 칩은 쓰지 않는다.
                    HStack(spacing: 6) {
                        ForEach(info.tags.prefix(3), id: \.self) { tag in
                            Text(tag)
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                                .paint(.white, foil: 0, in: mode)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(shade(mode, .white.opacity(0.18), foil: 0), in: Capsule())
                        }
                    }
                    .padding(.top, 14)
                }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 24)
        }
        .frame(width: CardInk.faceSize.width, height: CardInk.faceSize.height)
        .clipShape(RoundedRectangle(cornerRadius: CardInk.radius, style: .continuous))
    }
}

/// 뒷면: 같은 사진을 크게 흐린 바탕 위에 흰 글자만 얹는다. 선·테두리·상자는 쓰지 않는다.
/// 한 줄 소개가 가장 크고, 그 아래로 작은 이름표와 내용이 짝을 이뤄 내려간다.
private struct CardBack: View {
    let info: HoloCardInfo
    let mode: FaceMode

    /// (이름표, 내용)
    private var notes: [(String, String)] {
        var list: [(String, String)] = []
        if !info.tags.isEmpty { list.append((tr("관심사"), info.tags.joined(separator: " · "))) }
        if !info.about.isEmpty { list.append((tr("나"), info.about.joined(separator: " · "))) }
        if !info.facts.isEmpty { list.append((tr("생활"), info.facts.joined(separator: " · "))) }
        if !info.socials.isEmpty { list.append((tr("소셜"), info.socials.joined(separator: " · "))) }
        return list
    }

    var body: some View {
        ZStack {
            if mode == .color {
                CardPhoto(photo: info.photo)
                    .scaleEffect(1.25)
                    .blur(radius: 44, opaque: true)
                    .saturation(1.35)
                Color.black.opacity(0.42)
            } else {
                shade(mode, .black, foil: 0)
            }

            VStack(alignment: .leading, spacing: 0) {
                Image("ReelLogo").renderingMode(.template).resizable().scaledToFit().frame(height: 18)
                    .paint(.white, foil: 0, in: mode)

                Text(info.bio.isEmpty ? info.name : info.bio)
                    .font(.system(size: 25, weight: .heavy))
                    .tracking(-0.4)
                    .lineSpacing(2)
                    .lineLimit(4)
                    .minimumScaleFactor(0.5)
                    .paint(.white, foil: 0, in: mode)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 22)

                Spacer(minLength: 14)

                VStack(alignment: .leading, spacing: 10) {
                    ForEach(notes, id: \.0) { note in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(note.0)
                                .font(.system(size: 10.5, weight: .semibold))
                                .paint(.white.opacity(0.55), foil: 0, in: mode)
                            Text(note.1)
                                .font(.system(size: 12.5, weight: .semibold))
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                                .paint(.white.opacity(0.95), foil: 0, in: mode)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(info.name)
                        .font(.system(size: 14, weight: .heavy))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(info.teammate ?? info.detail)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .paint(.white, foil: 0, in: mode)
                .padding(.top, 18)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 24)
        }
        .frame(width: CardInk.faceSize.width, height: CardInk.faceSize.height)
        .clipShape(RoundedRectangle(cornerRadius: CardInk.radius, style: .continuous))
    }
}
