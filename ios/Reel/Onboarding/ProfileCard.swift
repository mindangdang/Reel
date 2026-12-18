import SwiftUI
import SceneKit
import CoreMotion
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

// 완성된 프로필 카드. 두께가 있는 진짜 3D 카드다 (2026-12-18 사용자 요청).
// 손가락으로 돌리면 앞면과 뒷면을 볼 수 있고, 한 번 누르면 뒤집힌다.
//
// 2026-12-18 밤에 네 번째로 새로 만들었다 (사용자 요청: "완전 새롭게 디자인해").
// 이번 카드는 사진 한 장이 전부인 포스터다:
//   · 사진이 카드 전체를 가득 채운다. 틀도 색 덩어리도 없다. 얇고 까만 유광 카드에 사진이 인쇄돼 있다.
//   · 아래로 갈수록 사진이 서서히 흐려지고(iOS의 점진 흐림), 그 위에 이름이 아주 크게 놓인다.
//     이름 위에는 한 줄 소개, 아래에는 나이·동네와 관심사가 한 줄로 놓인다. 왼쪽 위에는 작은 Reel 로고가 있다.
//   · 사진 속 사람을 오려 낼 수 있으면 사람을 배경보다 앞에 띄우고 배경을 살짝 흐린다(인물 사진 모드처럼).
//     사람·글자는 사진 위에 층층이 떠 있어서, 카드를 돌리면 층마다 다르게 움직인다. 그 위로 유리 광택이 스친다.
// 선·띠·알약·무지개는 쓰지 않는다. 실물 카드라서 밝은 화면에서도 어두운 화면에서도 같은 모습이다.

struct ProfileCardInfo: Equatable {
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

struct ProfileCard: View {
    let info: ProfileCardInfo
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
        ProfileCardScene(info: info, isStill: reduceMotion, flips: flips)
            .background(alignment: .bottom) {
                // 카드 아래에 깔리는 그림자
                Ellipse()
                    .fill(Color.black.opacity(0.34))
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

private struct ProfileCardScene: UIViewRepresentable {
    let info: ProfileCardInfo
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
        private var info: ProfileCardInfo?
        private let card = SCNNode()
        // 앞면의 층. 아래부터: 사진(배경) → 오려 낸 사람 → 글자가 읽히게 하는 그늘 → 글자.
        private let photo = SCNMaterial()
        private let person = SCNMaterial()
        private let shade = SCNMaterial()
        private let print = SCNMaterial()
        private let back = SCNMaterial()
        private let personNode = SCNNode()
        private let printNode = SCNNode()
        private var cutting: Task<Void, Never>?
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
        /// 확인용으로 고정한 각도
        private var held = 0.0

        func makeScene() -> SCNScene {
            let scene = SCNScene()
            scene.lightingEnvironment.contents = CardArt.environment
            scene.lightingEnvironment.intensity = 1.25

            let camera = SCNNode()
            camera.camera = SCNCamera()
            camera.camera?.fieldOfView = 26
            camera.position = SCNVector3(0, 0, 3.7)
            scene.rootNode.addChildNode(camera)

            let light = SCNNode()
            light.light = SCNLight()
            light.light?.type = .directional
            light.light?.intensity = 520
            light.eulerAngles = SCNVector3(-0.42, -0.36, 0)
            scene.rootNode.addChildNode(light)

            let size = CardLayout.size, depth = CardLayout.depth

            // 몸통: 연속 곡률 모서리의 얇고 까만 유광 판. 옆에서 보면 가장자리에 빛이 맺힌다.
            let outline = UIBezierPath(cgPath: CardLayout.outline(in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height),
                                                                 radius: CardLayout.radius / CardLayout.face.width).cgPath)
            outline.flatness = 0.0012
            let body = SCNShape(path: outline, extrusionDepth: depth)
            body.chamferRadius = CardLayout.chamfer
            body.chamferProfile = CardLayout.roundProfile
            let bodyMaterial = SCNMaterial()
            bodyMaterial.lightingModel = .physicallyBased
            bodyMaterial.diffuse.contents = UIColor(white: 0.035, alpha: 1)
            bodyMaterial.metalness.contents = 0.0
            bodyMaterial.roughness.contents = 0.2
            bodyMaterial.clearCoat.contents = 1.0
            bodyMaterial.clearCoatRoughness.contents = 0.05
            body.materials = [bodyMaterial]
            card.addChildNode(SCNNode(geometry: body))

            // 앞면의 층들. 빛에 따라 사진 색이 변하지 않게 제 색 그대로 보여 주고, 아래 층부터 차례로 그린다.
            let layers: [(SCNMaterial, SCNNode)] = [(photo, SCNNode()), (person, personNode), (shade, SCNNode()), (print, printNode)]
            for (index, layer) in layers.enumerated() {
                let (material, node) = layer
                material.lightingModel = .constant
                material.blendMode = .alpha
                material.writesToDepthBuffer = false
                material.diffuse.contents = UIColor.clear
                let plane = SCNPlane(width: size.width * CardLayout.printScale, height: size.height * CardLayout.printScale)
                plane.materials = [material]
                node.geometry = plane
                node.position.z = Float(depth / 2 + 0.0008 + Double(index) * 0.0004)
                node.renderingOrder = index + 1
                card.addChildNode(node)
            }

            // 앞면을 덮은 유리 광택. 색은 없고, 카드를 기울이면 빛이 비스듬히 스친다.
            let glass = SCNMaterial()
            glass.lightingModel = .constant
            // 색이 아니라 그림을 넣어야 셰이더가 면 위의 자리(texcoord)를 받는다. 색은 셰이더가 정한다.
            glass.diffuse.contents = CardArt.blank
            glass.blendMode = .add
            glass.writesToDepthBuffer = false
            glass.shaderModifiers = [.surface: CardArt.glassShader]
            let glassPlane = SCNPlane(width: size.width * CardLayout.printScale, height: size.height * CardLayout.printScale)
            glassPlane.materials = [glass]
            let glassNode = SCNNode(geometry: glassPlane)
            glassNode.position.z = Float(depth / 2 + 0.004)
            glassNode.renderingOrder = 9
            card.addChildNode(glassNode)

            // 뒷면
            back.lightingModel = .physicallyBased
            back.metalness.contents = 0.0
            back.roughness.contents = 0.24
            back.clearCoat.contents = 1.0
            back.clearCoatRoughness.contents = 0.06
            back.blendMode = .alpha
            let backPlane = SCNPlane(width: size.width * CardLayout.printScale, height: size.height * CardLayout.printScale)
            backPlane.materials = [back]
            let backNode = SCNNode(geometry: backPlane)
            backNode.position.z = -Float(depth / 2 + 0.0008)
            backNode.eulerAngles.y = .pi
            card.addChildNode(backNode)

            scene.rootNode.addChildNode(card)
            return scene
        }

        /// 카드에 적힌 내용이 바뀌면 면 그림을 다시 만든다.
        func apply(_ new: ProfileCardInfo) {
            guard new != info else { return }
            let isFirst = info == nil, oldPhoto = info?.photo
            info = new
            print.diffuse.contents = CardArt.render(CardPrint(info: new))
            back.diffuse.contents = CardArt.render(CardBack(info: new))
            if isFirst { shade.diffuse.contents = CardArt.render(CardShade(), scale: 2) }
            if isFirst || oldPhoto != new.photo {
                photo.diffuse.contents = CardArt.render(CardPhoto(image: new.photo), scale: 2)
                person.diffuse.contents = UIColor.clear
                // 사람을 오려 내는 데 잠깐 걸린다. 끝나면 사람을 배경보다 앞에 띄운다.
                cutting?.cancel()
                cutting = Task { [weak self] in
                    guard let original = new.photo, let layers = await CardCutout.layers(of: original), !Task.isCancelled,
                          let self, self.info?.photo == original else { return }
                    self.photo.diffuse.contents = CardArt.render(CardPhoto(image: layers.behind, isBehind: true), scale: 2)
                    self.person.diffuse.contents = CardArt.render(CardPerson(image: layers.person), scale: 2)
                }
            }
        }

        func start(in view: SCNView, isStill: Bool) {
            self.isStill = isStill
            if isStill { angle = 0 }
            #if DEBUG
            // 확인용: `-cardback YES`로 실행하면 뒷면부터 보인다. `-cardturn 0.5`면 그 각도(라디안)만큼 돌린 채로 서 있다.
            if UserDefaults.standard.bool(forKey: "cardback") { target = .pi }
            held = UserDefaults.standard.double(forKey: "cardturn")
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
            cutting?.cancel()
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
            let sway = held != 0 ? held : isStill || !settled ? 0 : sin(time * 0.9) * 0.2
            let nod = isStill || !settled ? 0 : cos(time * 0.7) * 0.06
            card.eulerAngles = SCNVector3(
                Float(pitch + nod + Double(lean.height) * 0.22),
                Float(angle + sway + Double(lean.width) * 0.3),
                0
            )
            // 카드가 돌면 위에 뜬 층일수록 도는 쪽으로 더 밀려서, 사람과 글자가 사진 위에 층층이 떠 보인다.
            let slideX = sin(Double(card.eulerAngles.y)), slideY = sin(Double(card.eulerAngles.x))
            for (node, lift) in [(personNode, CardLayout.personLift), (printNode, CardLayout.printLift)] {
                node.position.x = Float(slideX * lift)
                node.position.y = Float(-slideY * lift)
            }
            let grow = isStill ? 1 : min(1, time / 0.7)
            let scale = Float(0.55 + 0.45 * (1 - pow(1 - grow, 3)))
            card.scale = SCNVector3(scale, scale, scale)
        }
    }
}

// MARK: - 치수

/// 카드 치수. 면 그림은 300×420 좌표(왼쪽 위가 0,0)로 그리고, 3D 장면은 카드 너비를 1로 본다(가운데가 0,0, 위가 +).
private enum CardLayout {
    static let face = CGSize(width: 300, height: 420)
    static let size = CGSize(width: 1, height: 1.4)
    /// 두께. 얇지만 옆에서 보면 판이라는 게 보일 만큼은 된다.
    static let depth: CGFloat = 0.034
    /// 가장자리를 굴리는 폭
    static let chamfer: CGFloat = 0.006
    static let radius: CGFloat = 30
    /// 면 그림을 얹는 평면의 크기. 둥글린 가장자리 안쪽에 들어온다.
    static let printScale: CGFloat = 0.985
    /// 면 그림의 모서리. 평면이 몸통보다 조금 작아서, 몸통 모서리와 중심이 같도록 반지름도 그만큼 작다.
    static let printShape = RoundedRectangle(cornerRadius: 28, style: .continuous)
    /// 카드를 돌릴 때 층이 밀리는 정도(카드 너비가 1). 위에 뜬 층일수록 크다.
    static let personLift: CGFloat = 0.022
    static let printLift: CGFloat = 0.036
    /// 글자와 로고의 좌우 여백
    static let margin: CGFloat = 19

    static func outline(in rect: CGRect, radius: CGFloat) -> Path {
        RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect)
    }

    /// 가장자리를 각지지 않고 둥글게 굴린다.
    static let roundProfile: UIBezierPath = {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: 0, y: 1))
        path.addQuadCurve(to: CGPoint(x: 1, y: 0), controlPoint: CGPoint(x: 1, y: 1))
        return path
    }()
}

// MARK: - 빛과 재료

private enum CardArt {
    /// 카드 면 그림을 굽는다. 글자는 3배로 구워서 가까이 봐도 선명하고, 사진 층은 2배면 충분해서 메모리를 아낀다.
    @MainActor
    static func render(_ view: some View, scale: CGFloat = 3) -> UIImage? {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        renderer.isOpaque = false
        return renderer.uiImage
    }

    /// 1×1 흰 그림
    static let blank: UIImage = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { context in
        UIColor.white.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    /// 앞면 유리에 스치는 빛. 평소에는 거의 보이지 않다가 카드를 기울이면 비스듬한 빛 한 줄기가 지나가고, 가장자리가 은은하게 밝아진다.
    /// 평면은 네모라서, 카드의 둥근 모서리 밖은 아예 그리지 않는다 (그리면 투명한 바탕에 까만 귀퉁이가 생긴다).
    static let glassShader = """
    #pragma transparent
    #pragma body
    float3 glassN = normalize(_surface.normal);
    float3 glassV = normalize(_surface.view);
    float3 glassR = reflect(-glassV, glassN);
    float2 glassUV = _surface.diffuseTexcoord - float2(0.5);
    float glassBand = glassR.x * 1.5 + glassUV.x * 0.9 - glassUV.y * 0.45 - 0.62;
    float glassStreak = pow(max(0.0, 1.0 - abs(glassBand) * 1.5), 3.0);
    float glassEdge = pow(1.0 - max(0.0, dot(glassN, glassV)), 3.0);
    float2 glassP = glassUV * float2(1.0, 1.4);
    float glassRadius = 0.112;
    float2 glassQ = abs(glassP) - (float2(0.5, 0.7) - float2(glassRadius));
    float glassD = length(max(glassQ, float2(0.0))) + min(max(glassQ.x, glassQ.y), 0.0) - glassRadius;
    float glassMask = 1.0 - smoothstep(-0.012, -0.004, glassD);
    if (glassMask < 0.004) { discard_fragment(); }
    float glassLight = (glassStreak * 0.11 + glassEdge * 0.32) * glassMask;
    _surface.diffuse = float4(0.0, 0.0, 0.0, 1.0);
    _surface.emission.rgb = float3(glassLight);
    """

    /// 카드에 비치는 주변 풍경. 사진 촬영장처럼 위가 밝고 길쭉한 조명 몇 개가 있다.
    /// 카드가 돌면 이 조명이 까만 가장자리와 뒷면을 훑고 지나가서 실제 광택처럼 보인다.
    static let environment: UIImage = {
        let size = CGSize(width: 1024, height: 512)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let canvas = context.cgContext
            let space = CGColorSpaceCreateDeviceRGB()
            let sky = [UIColor(white: 0.78, alpha: 1), UIColor(white: 0.34, alpha: 1), UIColor(white: 0.12, alpha: 1)]
            if let gradient = CGGradient(colorsSpace: space, colors: sky.map(\.cgColor) as CFArray, locations: [0, 0.55, 1]) {
                canvas.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            // 길쭉한 조명
            canvas.setFillColor(UIColor.white.cgColor)
            for (x, width) in [(90.0, 30.0), (300.0, 12.0), (470.0, 40.0), (640.0, 10.0), (790.0, 34.0), (960.0, 14.0)] {
                canvas.fill(CGRect(x: x, y: 50, width: width, height: 280))
            }
        }
    }()
}

// MARK: - 카드 면 그림

/// 아래로 갈수록 서서히 흐려지게 한다 (점진 흐림). 흐림 정도가 다른 그림 석 장을 아래쪽부터 차례로 겹친다.
private struct FadingBlur<Content: View>: View {
    let content: Content

    private func band(_ radius: CGFloat, from start: CGFloat, to end: CGFloat) -> some View {
        content
            .blur(radius: radius)
            .mask { LinearGradient(stops: [.init(color: .clear, location: start), .init(color: .black, location: end)], startPoint: .top, endPoint: .bottom) }
    }

    var body: some View {
        ZStack {
            content
                .mask { LinearGradient(stops: [.init(color: .black, location: 0.6), .init(color: .clear, location: 0.74)], startPoint: .top, endPoint: .bottom) }
            band(2.5, from: 0.58, to: 0.7)
            band(7, from: 0.68, to: 0.82)
            band(14, from: 0.8, to: 0.96)
        }
    }
}

/// 카드를 가득 채우는 사진. 없으면 앱 기본 프로필 그림을 쓴다.
/// isBehind: 사람을 따로 띄웠을 때의 배경. 조금 흐리게 해서 인물 사진 모드처럼 사람이 도드라지게 한다.
private struct CardPhoto: View {
    let image: UIImage?
    var isBehind = false

    var body: some View {
        ZStack {
            Color(white: 0.82)
            FadingBlur(content: picture)
        }
        .frame(width: CardLayout.face.width, height: CardLayout.face.height)
        .clipShape(CardLayout.printShape)
    }

    @ViewBuilder private var picture: some View {
        if let image {
            Image(uiImage: image).resizable().scaledToFill()
                .frame(width: CardLayout.face.width, height: CardLayout.face.height).clipped()
                .blur(radius: isBehind ? 2.2 : 0, opaque: true)
        } else {
            // 기본 그림은 밝아서 흰 글자가 묻힌다. 어둡게 눌러 준다.
            Image("DefaultProfile").resizable().scaledToFill().padding(-18)
                .frame(width: CardLayout.face.width, height: CardLayout.face.height).clipped()
                .overlay(Color.black.opacity(0.46))
        }
    }
}

/// 오려 낸 사람. 카드를 돌리면 이 층이 옆으로 밀리므로, 가장자리는 부드럽게 사라지게 해서 카드 밖으로 삐져나오지 않는다.
private struct CardPerson: View {
    let image: UIImage

    var body: some View {
        FadingBlur(content: Image(uiImage: image).resizable().scaledToFill()
            .frame(width: CardLayout.face.width, height: CardLayout.face.height).clipped())
            .mask {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .padding(9)
                    .blur(radius: 4)
            }
    }
}

/// 글자가 읽히게 사진 위아래를 어둡게 한다. 가운데(얼굴)는 건드리지 않는다.
private struct CardShade: View {
    var body: some View {
        LinearGradient(stops: [
            .init(color: .black.opacity(0.24), location: 0),
            .init(color: .black.opacity(0), location: 0.2),
            .init(color: .black.opacity(0), location: 0.52),
            .init(color: .black.opacity(0.36), location: 0.76),
            .init(color: .black.opacity(0.62), location: 1)
        ], startPoint: .top, endPoint: .bottom)
        .frame(width: CardLayout.face.width, height: CardLayout.face.height)
        .clipShape(CardLayout.printShape)
    }
}

/// 앞면의 글자: 왼쪽 위의 작은 로고, 아래쪽의 한 줄 소개와 아주 큰 이름, 그 아래 나이·동네와 관심사.
private struct CardPrint: View {
    let info: ProfileCardInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Image("ReelLogo").renderingMode(.template).resizable().scaledToFit().frame(height: 27)
                Spacer(minLength: 8)
                if info.photoIsAI {
                    Text(tr("AI로 생성된 프로필")).font(.system(size: 10.5, weight: .semibold)).opacity(0.9)
                }
            }
            .padding(.top, 15)
            .padding(.leading, -2)
            Spacer(minLength: 0)
            if !info.bio.isEmpty {
                Text(info.bio)
                    .font(.system(size: 14, weight: .semibold))
                    .tracking(-0.2)
                    .lineLimit(2)
                    .frame(maxWidth: 220, alignment: .leading)
            }
            // 이름: 두세 글자 이름은 카드 너비를 거의 채우고, 긴 이름은 한 줄에 들어오게 줄어든다.
            Text(info.name)
                .font(.system(size: 88, weight: .black))
                .tracking(-1.5)
                .lineLimit(1)
                .minimumScaleFactor(0.25)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, -6)
                .padding(.bottom, -8)
                .padding(.leading, -3)
            HStack(spacing: 5) {
                Text(info.detail)
                    .lineLimit(1)
                    .layoutPriority(2)
                if info.isAgeVerified {
                    Image(systemName: "checkmark.seal.fill").font(.system(size: 12.5)).layoutPriority(2)
                }
                Spacer(minLength: 10)
                Text(info.tags.prefix(3).joined(separator: " · "))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .font(.system(size: 12.5, weight: .semibold))
            .opacity(0.9)
        }
        .foregroundStyle(.white)
        .compositingGroup()
        .shadow(color: .black.opacity(0.2), radius: 7, y: 1)
        .padding(.horizontal, CardLayout.margin)
        .padding(.bottom, 19)
        .frame(width: CardLayout.face.width, height: CardLayout.face.height)
    }
}

/// 뒷면: 까만 면에 흰 글자만 얹는다. 한 줄 소개가 가장 크고, 나머지는 작은 이름표와 내용이 짝을 이룬다.
private struct CardBack: View {
    let info: ProfileCardInfo

    /// (이름표, 내용)
    private var notes: [(String, String)] {
        var list: [(String, String)] = []
        if !info.tags.isEmpty { list.append((tr("관심사"), info.tags.prefix(6).joined(separator: " · "))) }
        if !info.about.isEmpty { list.append((tr("나"), info.about.joined(separator: " · "))) }
        if !info.facts.isEmpty { list.append((tr("생활"), info.facts.joined(separator: " · "))) }
        if !info.socials.isEmpty { list.append((tr("소셜"), info.socials.joined(separator: " · "))) }
        return list
    }

    var body: some View {
        ZStack {
            Color(white: 0.045)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center) {
                    Image("ReelLogo").renderingMode(.template).resizable().scaledToFit().frame(height: 17)
                    Spacer(minLength: 8)
                    Text(info.teammate ?? info.detail)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .opacity(0.6)
                }

                Text(info.bio.isEmpty ? info.name : info.bio)
                    .font(.system(size: 28, weight: .heavy))
                    .tracking(-0.7)
                    .lineSpacing(1)
                    .lineLimit(4)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 28)

                Spacer(minLength: 14)

                VStack(alignment: .leading, spacing: 10) {
                    ForEach(notes, id: \.0) { note in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(note.0)
                                .font(.system(size: 10.5, weight: .semibold))
                                .opacity(0.5)
                            Text(note.1)
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                Text(info.name)
                    .font(.system(size: 15, weight: .heavy))
                    .lineLimit(1)
                    .padding(.top, 20)
            }
            .foregroundStyle(.white)
            .padding(24)
        }
        .frame(width: CardLayout.face.width, height: CardLayout.face.height)
        .clipShape(CardLayout.printShape)
    }
}

// MARK: - 사람 오려 내기

/// 사진을 사람과 배경 두 장으로 나눈다 (iOS의 사람 구분 기능).
enum CardCutout {
    struct Layers {
        /// 오려 낸 사람. 바탕이 투명하다.
        let person: UIImage
        /// 사람을 지우고 그 자리를 둘레의 색으로 메운 배경. 사람 층이 옆으로 밀려도 뒤에 같은 사람이 겹쳐 보이지 않는다.
        let behind: UIImage
    }

    /// 사람이 없거나, 사진 대부분이 사람이거나, 실패하면 nil. 그러면 카드는 사진을 한 장으로 보여 준다.
    nonisolated static func layers(of image: UIImage) async -> Layers? {
        #if DEBUG
        // 확인용: 시뮬레이터는 사람 구분 기능을 지원하지 않는다. `-cutout 사람.png -cutoutbg 배경.png`로 미리 나눠 둔 그림을 넣어 볼 수 있다.
        if let person = UserDefaults.standard.string(forKey: "cutout").flatMap(UIImage.init(contentsOfFile:)),
           let behind = UserDefaults.standard.string(forKey: "cutoutbg").flatMap(UIImage.init(contentsOfFile:)) {
            return Layers(person: person, behind: behind)
        }
        #endif
        return await Task.detached(priority: .userInitiated) { () -> Layers? in
            // 방향을 바로 세우고 크기를 줄인다.
            let longest = max(image.size.width, image.size.height)
            guard longest > 0 else { return nil }
            let ratio = min(1, 1080 / longest)
            let size = CGSize(width: (image.size.width * ratio).rounded(), height: (image.size.height * ratio).rounded())
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            // 넓은 색 영역(P3) 사진도 표준 범위로 맞춘다. 그러지 않으면 오려 낸 뒤 색이 살짝 달라진다.
            format.preferredRange = .standard
            let upright = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            guard let source = upright.cgImage else { return nil }
            let request = VNGeneratePersonSegmentationRequest()
            request.qualityLevel = .accurate
            request.outputPixelFormat = kCVPixelFormatType_OneComponent8
            guard (try? VNImageRequestHandler(cgImage: source).perform([request])) != nil,
                  let buffer = request.results?.first?.pixelBuffer else { return nil }
            let photo = CIImage(cgImage: source)
            let mask = CIImage(cvPixelBuffer: buffer)
            guard let made = split(photo, mask: mask, context: CIContext()) else { return nil }
            return Layers(person: UIImage(cgImage: made.person), behind: UIImage(cgImage: made.behind))
        }.value
    }

    /// 사람 지도(흰 곳이 사람)로 사진을 사람과 배경으로 나눈다.
    nonisolated static func split(_ photo: CIImage, mask raw: CIImage, context: CIContext) -> (person: CGImage, behind: CGImage)? {
        let box = photo.extent
        let mask = raw.transformed(by: CGAffineTransform(scaleX: box.width / raw.extent.width, y: box.height / raw.extent.height))
        func average(_ image: CIImage) -> [Double] {
            let filter = CIFilter.areaAverage()
            filter.inputImage = image
            filter.extent = box
            var pixel = [UInt8](repeating: 0, count: 4)
            if let output = filter.outputImage {
                context.render(output, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            }
            return pixel.map { Double($0) / 255 }
        }
        // 사람이 차지하는 넓이
        let share = average(mask)[0]
        guard share > 0.06, share < 0.9 else { return nil }
        let clear = CIImage(color: .clear).cropped(to: box)
        func cut(_ mask: CIImage) -> CIImage? {
            let blend = CIFilter.blendWithMask()
            blend.inputImage = photo
            blend.backgroundImage = clear
            blend.maskImage = mask
            return blend.outputImage
        }
        // 배경에서는 사람을 조금 넉넉하게 지운다. 사람 지도의 가장자리가 부드러워서, 그대로 지우면 윤곽 색이 배경에 반쯤 남아 겹쳐 보인다.
        let wide = mask.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: box.width * 0.008]).cropped(to: box)
        guard let person = cut(mask), let hole = cut(wide.applyingFilter("CIColorInvert")) else { return nil }
        // 사람이 빠진 자리를 메운다: 배경의 평균색을 깔고, 크게 흐린 배경부터 덜 흐린 배경까지 차례로 덮는다.
        let tone = average(hole)
        let alpha = max(tone[3], 0.001)
        var behind = CIImage(color: CIColor(red: tone[0] / alpha, green: tone[1] / alpha, blue: tone[2] / alpha)).cropped(to: box)
        for spread in [0.2, 0.08, 0.03] {
            behind = hole.clampedToExtent().applyingGaussianBlur(sigma: box.width * spread).cropped(to: box).composited(over: behind)
        }
        behind = hole.composited(over: behind)
        guard let personImage = context.createCGImage(person, from: box), let behindImage = context.createCGImage(behind, from: box) else { return nil }
        return (personImage, behindImage)
    }
}

// MARK: - 카드를 만드는 동안

/// 서버가 프로필을 저장하는 동안 보여 주는 카드 (2026-12-18 밤 사용자 요청).
/// 곧 나올 카드와 같은 모양에 내 사진이 아주 흐리게 들어 있고, 그 위로 빛이 한 줄기씩 지나간다. 즉석 사진이 현상되기를 기다리는 느낌이다.
struct ProfileCardPlaceholder: View {
    let photo: UIImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let sweep = reduceMotion ? 0.5 : (time / 1.5).truncatingRemainder(dividingBy: 1)
            card(sweep: sweep, breath: reduceMotion ? 0.5 : 0.5 + 0.5 * sin(time * 2.6))
                .rotation3DEffect(.degrees(reduceMotion ? 0 : sin(time * 1.3) * 13), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
        }
        .frame(width: 214, height: 300)
        .accessibilityElement()
        .accessibilityLabel(tr("프로필 카드를 만드는 중"))
    }

    private func card(sweep: Double, breath: Double) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return ZStack {
            Color(white: 0.16)
            if let photo {
                Image(uiImage: photo).resizable().scaledToFill()
                    .frame(width: 214, height: 300)
                    .blur(radius: 26, opaque: true)
                    .opacity(0.5 + 0.14 * breath)
            }
            // 비스듬한 빛 한 줄기가 왼쪽에서 오른쪽으로 지나간다.
            LinearGradient(colors: [.clear, .white.opacity(0.3), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: 110)
                .rotationEffect(.degrees(18))
                .offset(x: -230 + 460 * sweep)
                .blendMode(.plusLighter)
        }
        .frame(width: 214, height: 300)
        .clipShape(shape)
        .shadow(color: .black.opacity(0.22), radius: 18, y: 12)
    }
}
