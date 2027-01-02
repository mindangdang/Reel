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
    /// 앞면 오른쪽 위에 작게 적는 한 줄 (예: 후보 팀 카드의 "사진은 두 팀이 서로 고르면 보여요.")
    var badge: String?
    /// 뒷면에 적을 것을 직접 정한다(이름표와 내용). 비어 있으면 관심사·나·생활·소셜을 적는다. 후보 팀 카드가 쓴다.
    var notes: [CardNote] = []
    /// 뒷면의 큰 글. 없으면 한 줄 소개(없으면 이름)를 적는다.
    var backLine: String?
    /// 참이면 밝은 종이 카드다: 글자와 로고가 검정이고, 사진을 어둡게 누르는 그늘이 없다. 후보 팀 카드가 쓴다.
    var isPaper = false
    /// 사진 위에 띄울 그림(300×420 비율, 바탕은 투명). 있으면 사람을 오려 내지 않고 이 그림을 사람 자리에 띄운다. 후보 팀 카드가 쓴다.
    var floating: UIImage?
}

/// 카드 뒷면의 한 칸: 작은 이름표와 그 내용.
struct CardNote: Equatable {
    var label: String
    var text: String
}

struct ProfileCard: View {
    let info: ProfileCardInfo
    /// 참이면 엎어 둔 채(로고만 있는 까만 뒷면)로 시작해서, `isHeld`가 풀리는 순간 한 번 돌아서며 완성된 앞면을 보여 준다.
    /// 사진과 글자가 처음부터 한 장으로 드러난다. 사진 위에 글자가 나중에 얹히는 것처럼 보이지 않는다 (2026-12-19 사용자 지적).
    var startsFaceDown = false
    /// 나타나는 움직임이 끝나 앞면으로 섰을 때 한 번 부른다.
    var onLand: (() -> Void)?
    /// 참인 동안에는 돌아서지 않고 처음 자세로 기다린다(그 자리에서 천천히 흔들리기만 한다).
    var isHeld = false
    /// 손가락으로 끌어서 돌릴 수 있는지. 옆으로 넘기는 목록 안에서는 끄고, 눌러서 뒤집기만 한다.
    var allowsTurning = true
    /// 카드를 세로축으로 더 돌려 둔 각도(라디안). 옆으로 넘기는 목록에서 가운데를 바라보게 할 때 쓴다.
    var yaw = 0.0
    /// 참이면 그리기를 멈춘다(마지막 모습 그대로 서 있다). 화면 가장자리에 걸친 카드가 쉬게 한다.
    var isPaused = false
    /// 참이면 돌면서 커지는 등장 없이 처음부터 제자리에 서 있다.
    var skipsEntrance = false
    /// 참이면 카드에 "골랐어요" 도장이 찍혀 있다(앞면은 오른쪽 위, 뒷면은 오른쪽 아래).
    var isMarked = false
    /// 카드를 꾹 눌러 끝까지 채웠을 때 부른다. 없으면 꾹 누르기를 받지 않는다.
    var onHold: (() -> Void)?
    /// 카드가 처음 그려져 보이기 시작할 때 한 번 부른다.
    var onDraw: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var flips = 0
    /// 3D 장면의 첫 장이 그려졌는지. 그리기까지 잠깐 걸려서, 그전에 그림자만 덩그러니 보이지 않게 한다.
    @State private var isDrawn = false

    /// 화면을 읽어 주는 기능에는 카드 앞뒤에 적힌 것을 한 번에 들려준다.
    private var spoken: String {
        var parts: [String] = [info.name, info.detail, info.bio]
        if info.photoIsAI { parts.append(tr("AI로 생성된 프로필")) }
        parts += info.tags
        parts += info.about
        parts += info.facts
        parts += info.socials
        if let line = info.backLine { parts.append(line) }
        parts += info.notes.map { "\($0.label) \($0.text)" }
        // 팀 카드는 앞면 아랫줄과 뒷면 머리줄이 같다. 같은 말은 한 번만 들려준다.
        if let teammate = info.teammate, teammate != info.detail { parts.append(teammate) }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    var body: some View {
        ProfileCardScene(info: info, isStill: reduceMotion, startsFaceDown: startsFaceDown, isHeld: isHeld, flips: flips, onLand: onLand,
                         allowsTurning: allowsTurning, yaw: yaw, isPaused: isPaused, skipsEntrance: skipsEntrance,
                         isMarked: isMarked, onHold: onHold, onDraw: { isDrawn = true })
            // 등장 없이 서 있는 카드는 툭 튀어나오지 않고 그림자와 함께 서서히 드러난다. 아예 감추면(0) 그리기를 시작하지 않는다.
            .opacity(isDrawn || !skipsEntrance ? 1 : 0.02)
            .background(alignment: .bottom) {
                // 카드 아래에 깔리는 그림자
                Ellipse()
                    .fill(Color.black.opacity(0.34))
                    .frame(width: 210, height: 22)
                    .blur(radius: 18)
                    .offset(y: -24)
                    .opacity(isDrawn ? 1 : 0)
            }
            .animation(.easeOut(duration: 0.25), value: isDrawn)
            .onChange(of: isDrawn) { onDraw?() }
            // 그렸다는 소식을 놓쳐도 카드가 안 보인 채로 남지 않게 한다.
            .task {
                try? await Task.sleep(for: .seconds(1.5))
                isDrawn = true
            }
            .accessibilityElement()
            .accessibilityLabel(spoken)
            .accessibilityAddTraits(.isImage)
            .accessibilityAction { flips += 1 }
    }
}

// MARK: - 3D 장면

/// 3D 장면이 처음 그려진 순간을 한 번 알린다. 그리는 일은 다른 실에서 하므로 메인으로 넘겨 부른다.
private final class FirstFrame: NSObject, SCNSceneRendererDelegate {
    private let onDraw: @MainActor () -> Void
    /// 그리는 실에서만 읽고 쓴다.
    private var isDone = false

    init(_ onDraw: @escaping @MainActor () -> Void) { self.onDraw = onDraw }

    func renderer(_ renderer: any SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        guard !isDone else { return }
        isDone = true
        DispatchQueue.main.async { [onDraw] in MainActor.assumeIsolated { onDraw() } }
    }
}

private struct ProfileCardScene: UIViewRepresentable {
    let info: ProfileCardInfo
    let isStill: Bool
    let startsFaceDown: Bool
    let isHeld: Bool
    let flips: Int
    var onLand: (() -> Void)?
    var allowsTurning = true
    var yaw = 0.0
    var isPaused = false
    var skipsEntrance = false
    var isMarked = false
    var onHold: (() -> Void)?
    /// 첫 장을 그렸을 때 한 번 부른다.
    var onDraw: (@MainActor () -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.isPlaying = true
        view.scene = context.coordinator.makeScene()
        context.coordinator.apply(info)
        context.coordinator.startsFaceDown = startsFaceDown
        context.coordinator.isHeld = isHeld
        context.coordinator.onLand = onLand
        context.coordinator.allowsTurning = allowsTurning
        context.coordinator.skipsEntrance = skipsEntrance
        context.coordinator.onHold = onHold
        if let onDraw { context.coordinator.firstFrame = FirstFrame(onDraw) }
        view.delegate = context.coordinator.firstFrame
        context.coordinator.start(in: view, isStill: isStill)
        context.coordinator.pose(yaw: yaw, isPaused: isPaused, in: view)
        context.coordinator.mark(isMarked, isInstant: true)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.apply(info)
        context.coordinator.isStill = isStill
        context.coordinator.isHeld = isHeld
        context.coordinator.onLand = onLand
        context.coordinator.allowsTurning = allowsTurning
        context.coordinator.onHold = onHold
        context.coordinator.pose(yaw: yaw, isPaused: isPaused, in: view)
        context.coordinator.mark(isMarked, isInstant: false)
        context.coordinator.flip(to: flips)
    }

    static func dismantleUIView(_ view: SCNView, coordinator: Coordinator) { coordinator.stop() }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isStill = false
        var startsFaceDown = false
        var isHeld = false
        var onLand: (() -> Void)?
        var allowsTurning = true
        var skipsEntrance = false
        /// SCNView는 이것을 붙들어 두지 않으므로 여기서 들고 있는다.
        var firstFrame: FirstFrame?
        /// 밖에서 더 돌려 둔 각도. wantedYaw가 목표이고 shownYaw가 지금 보이는 값이다(부드럽게 따라간다).
        private var wantedYaw = 0.0
        private var shownYaw = 0.0
        private var isPaused = false
        /// 나타나는 움직임이 끝나 앞면으로 섰는지
        private var hasLanded = false
        /// 엎어 두었던 카드를 돌려세우기 시작했는지
        private var didRelease = false
        /// 엎어 둔 동안 뒷면에 보이는 표지(로고만). 앞면으로 선 뒤에 진짜 뒷면으로 바꾼다.
        private var showsCover = false
        private var realBack: UIImage?
        /// 제자리에서 천천히 흔들리는 정도 (0…1). 갑자기 켜지거나 꺼지지 않게 서서히 바뀐다.
        private var swayWeight = 0.0
        /// 앞면으로 서는 순간 카드에 스치는 빛 (1에서 0으로 줄어든다)
        private var glint = 0.0
        private let lamp = SCNNode()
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

        // 꾹 누르기: 누르는 동안 카드가 살짝 눌려 들어가고, 끝까지 채우면 톡 튀어나오며 도장이 찍힌다.
        var onHold: (() -> Void)?
        /// 다 채우는 데 걸리는 시간(초). 손을 댄 뒤 알아채는 시간은 따로 더해진다.
        /// 테두리가 카드를 한 바퀴 도는 것이 눈에 보일 만큼 둔다.
        private static let holdTime = 0.5
        private var isPressing = false
        private var pressedFor = 0.0
        private var pressStart = CGPoint.zero
        /// 눌려 들어간 정도 (0…1)
        private var press = 0.0
        /// 채운 순간 튀어나오는 움직임(스프링)
        private var bump = 0.0
        private var bumpSpeed = 0.0
        // 도장
        private let stamps = [SCNNode(), SCNNode()]
        private var isMarked = false
        /// 도장이 찍힌 정도 (0…1)
        private var stamped = 0.0
        // 꾹 누르면 둘러지는 파란 테두리 (2026-12-20 밤 사용자: "꾹 누르면 카드 윤곽에 파란게 둘러지는 느낌")
        private let rim = SCNMaterial()
        /// 테두리가 둘러진 정도 (0…1). 위 가운데에서 시작해 시계 방향으로 돈다.
        private var rimShown = 0.0
        private var toldRim = -1.0

        private func showRim() {
            guard rimShown != toldRim else { return }
            toldRim = rimShown
            rim.setValue(NSNumber(value: Float(rimShown)), forKey: "sweep")
        }

        func makeScene() -> SCNScene {
            let scene = SCNScene()
            scene.lightingEnvironment.contents = CardArt.environment
            scene.lightingEnvironment.intensity = 1.25

            let camera = SCNNode()
            camera.camera = SCNCamera()
            camera.camera?.fieldOfView = 26
            camera.position = SCNVector3(0, 0, 3.7)
            scene.rootNode.addChildNode(camera)

            lamp.light = SCNLight()
            lamp.light?.type = .directional
            lamp.light?.intensity = 520
            lamp.eulerAngles = SCNVector3(-0.42, -0.36, 0)
            scene.rootNode.addChildNode(lamp)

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

            // "골랐어요" 도장: 앞면 오른쪽 위와 뒷면 오른쪽 아래. 찍히기 전에는 보이지 않는다.
            let seal = SCNMaterial()
            seal.lightingModel = .constant
            seal.blendMode = .alpha
            seal.writesToDepthBuffer = false
            seal.diffuse.contents = CardArt.render(CardStamp())
            for (index, node) in stamps.enumerated() {
                let plane = SCNPlane(width: CardLayout.stamp, height: CardLayout.stamp)
                plane.materials = [seal]
                node.geometry = plane
                let inset = CardLayout.stamp / 2 + 0.03
                if index == 0 {
                    node.position = SCNVector3(Float(size.width / 2 - inset), Float(size.height / 2 - inset), Float(depth / 2 + 0.006))
                } else {
                    // 뒷면은 카드가 돌아서 있으므로 좌우가 뒤바뀐다.
                    node.position = SCNVector3(-Float(size.width / 2 - inset), -Float(size.height / 2 - inset), -Float(depth / 2 + 0.006))
                    node.eulerAngles.y = .pi
                }
                node.renderingOrder = 10
                node.opacity = 0
                card.addChildNode(node)
            }

            // 꾹 누르면 둘러지는 테두리: 카드 가장자리에 딱 붙은 파란 선 (2026-12-20 밤 사용자: "카드에 딱 달라붙어 있었으면").
            // 앞면과 뒷면 바로 위에 하나씩 얹어 카드의 까만 가장자리를 덮는다. 앞에서도 뒤에서도 위 가운데에서 시계 방향으로 돈다.
            rim.lightingModel = .constant
            rim.blendMode = .alpha
            rim.writesToDepthBuffer = false
            rim.diffuse.contents = CardArt.render(CardRim(), scale: 2)
            rim.shaderModifiers = [.surface: CardArt.rimShader]
            rim.setValue(NSNumber(value: Float(0)), forKey: "sweep")
            for side in 0..<2 {
                let plane = SCNPlane(width: CardRim.plane.width / CardLayout.face.width, height: CardRim.plane.height / CardLayout.face.width)
                plane.materials = [rim]
                let node = SCNNode(geometry: plane)
                node.position.z = Float(depth / 2 + 0.0065) * (side == 0 ? 1 : -1)
                if side == 1 { node.eulerAngles.y = .pi }
                node.renderingOrder = 11
                card.addChildNode(node)
            }

            scene.rootNode.addChildNode(card)
            return scene
        }

        /// 카드에 적힌 내용이 바뀌면 면 그림을 다시 만든다.
        func apply(_ new: ProfileCardInfo) {
            guard new != info else { return }
            let isFirst = info == nil, oldPhoto = info?.photo, oldFloating = info?.floating, oldBack = info.map { CardBack.Key(info: $0) }
            let oldPaper = info?.isPaper
            info = new
            print.diffuse.contents = CardArt.render(CardPrint(info: new))
            // 뒷면은 적힌 것이 바뀌었을 때만 다시 굽는다(앞면의 작은 글만 바뀌는 일이 잦다).
            if oldBack != CardBack.Key(info: new) {
                realBack = CardArt.render(CardBack(info: new))
                if !showsCover { back.diffuse.contents = realBack }
            }
            if isFirst || oldPaper != new.isPaper {
                shade.diffuse.contents = new.isPaper ? UIColor.clear : CardArt.render(CardShade(), scale: 2)
            }
            if isFirst || oldPhoto != new.photo || oldFloating != new.floating {
                photo.diffuse.contents = CardArt.render(CardPhoto(image: new.photo, isPlain: new.floating != nil), scale: 2)
                person.diffuse.contents = UIColor.clear
                cutting?.cancel()
                if let floating = new.floating {
                    // 띄울 그림이 따로 있으면 오려 내지 않는다.
                    person.diffuse.contents = floating
                    return
                }
                // 사람을 오려 내는 데 잠깐 걸린다. 끝나면 사람을 배경보다 앞에 띄운다.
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
            if isStill || skipsEntrance {
                angle = 0
            } else if startsFaceDown {
                // 엎어 둔 채로 시작한다. 뒷면에는 로고만 있는 표지를 보여 준다.
                angle = .pi
                target = .pi
                showsCover = true
                back.diffuse.contents = CardArt.render(CardCover())
            }
            #if DEBUG
            // 확인용: `-cardback YES`로 실행하면 뒷면부터 보인다. `-cardturn 0.5`면 그 각도(라디안)만큼 돌린 채로 서 있다.
            if UserDefaults.standard.bool(forKey: "cardback") { target = .pi }
            held = UserDefaults.standard.double(forKey: "cardturn")
            #endif
            let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
            pan.delegate = self
            view.addGestureRecognizer(pan)
            view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(hold(_:)))
            hold.minimumPressDuration = 0.14
            hold.delegate = self
            view.addGestureRecognizer(hold)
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

        /// 밖에서 정한 각도와 쉬는지를 받는다. 쉬는 동안에는 장면이 돌지 않으므로 각도를 바로 맞춰 한 번만 그린다.
        func pose(yaw: Double, isPaused: Bool, in view: SCNView) {
            wantedYaw = yaw
            if isPaused != self.isPaused {
                self.isPaused = isPaused
                link?.isPaused = isPaused
                view.isPlaying = !isPaused
            }
            if isPaused, shownYaw != yaw {
                shownYaw = yaw
                turn()
            }
        }

        func stop() {
            cutting?.cancel()
            link?.invalidate()
            link = nil
            motion.stopDeviceMotionUpdates()
        }

        /// 도장을 찍거나 지운다. 쉬는 중이거나 처음 만들 때는 움직임 없이 바로 맞춘다.
        func mark(_ isOn: Bool, isInstant: Bool) {
            guard isOn != isMarked || isInstant else { return }
            isMarked = isOn
            if isInstant || isPaused || isStill {
                stamped = isOn ? 1 : 0
                rimShown = isOn ? 1 : 0
                showRim()
                turn()
            }
        }

        @objc private func hold(_ recognizer: UILongPressGestureRecognizer) {
            let spot = recognizer.location(in: recognizer.view)
            switch recognizer.state {
            case .began:
                isPressing = true
                pressedFor = 0
                pressStart = spot
                UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.5)
            case .changed:
                // 누른 채 옆으로 끌면 고르지 않는다.
                if hypot(spot.x - pressStart.x, spot.y - pressStart.y) > 18 { isPressing = false }
            default:
                isPressing = false
            }
        }

        func flip(to count: Int) {
            guard count != seenFlips else { return }
            seenFlips = count
            // 돌아서기 전에는 뒤집을 수 없다(화면 읽기 기능의 뒤집기도 손으로 누르는 것과 같다).
            guard !startsFaceDown || hasLanded || isStill else { return }
            target += .pi
        }

        @objc private func tap() {
            // 돌아서기 전에는 손으로 뒤집을 수 없다.
            guard !startsFaceDown || hasLanded || isStill else { return }
            Haptic.select()
            target += .pi
        }

        // 세로로 끄는 건 화면 스크롤에 양보한다.
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            // 돌아서기 전에는 손으로 돌릴 수 없다.
            guard !startsFaceDown || hasLanded || isStill else { return false }
            if recognizer is UILongPressGestureRecognizer { return onHold != nil }
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            guard allowsTurning else { return false }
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
            shownYaw += (wantedYaw - shownYaw) * min(1, delta * 14)
            // 꾹 누르기: 다 채우면 한 번 알리고, 눌렸던 카드가 톡 튀어나온다.
            if isPressing {
                pressedFor += delta
                if pressedFor >= Self.holdTime {
                    isPressing = false
                    bumpSpeed = 1.15
                    glint = 1
                    onHold?()
                }
            }
            // 테두리: 누르는 동안 손가락을 따라 카드 둘레를 돈다. 고른 카드는 한 바퀴 다 둘러져 있고,
            // 고른 카드를 꾹 누르면 거꾸로 풀린다(취소). 중간에 손을 떼면 빠르게 되감긴다.
            let filled = min(1, pressedFor / Self.holdTime)
            let wanted = isPressing ? (isMarked ? 1 - filled : filled) : (isMarked ? 1 : 0)
            rimShown += (wanted - rimShown) * (isPressing ? 1 : min(1, delta * (isMarked ? 14 : 18)))
            if abs(rimShown - wanted) < 0.002 { rimShown = wanted }
            showRim()
            press += ((isPressing ? 1 : 0) - press) * min(1, delta * (isPressing ? 7 : 16))
            bumpSpeed += (-bump * 210 - bumpSpeed * 17) * delta
            bump += bumpSpeed * delta
            stamped += ((isMarked ? 1 : 0) - stamped) * min(1, delta * (isMarked ? 15 : 20))
            // 엎어 둔 채 기다리는 동안에는 그 자리에서 천천히 흔들리기만 한다.
            if isHeld {
                swayWeight += ((isStill ? 0 : 0.6) - swayWeight) * min(1, delta * 3)
                turn()
                return
            }
            // 돌려세운다: 반 바퀴 돌아 앞면으로.
            if startsFaceDown, !isStill, !didRelease {
                didRelease = true
                target = angle + .pi
            }
            if !isDragging {
                // 스프링으로 목표 면에 돌아간다. 처음 돌아설 때는 조금 부드럽게(그래도 톡 하고 서게), 그 뒤 손으로 뒤집을 때는 탄탄하게.
                let isRevealing = startsFaceDown && !hasLanded
                let pull = isRevealing ? 15.0 : 26.0, drag = isRevealing ? 6.4 : 7.0
                velocity += ((target - angle) * pull - velocity * drag) * delta
                angle += velocity * delta
                pitch += (0 - pitch) * min(1, delta * 7)
            }
            let settled = !isDragging && abs(target - angle) < 0.6
            swayWeight += ((settled && !isStill ? 1 : 0) - swayWeight) * min(1, delta * (settled ? 2.5 : 8))
            // 나타나는 움직임이 끝나 앞면으로 서는 순간 톡 하고 알려 주고, 빛이 한 번 스친다.
            let arrived = startsFaceDown ? didRelease && angle >= target - 0.1 : angle >= target - 0.06
            if !hasLanded, isStill || arrived {
                hasLanded = true
                if showsCover {
                    // 앞면이 보이는 동안 뒷면을 진짜 뒷면으로 바꾼다.
                    showsCover = false
                    back.diffuse.contents = realBack
                }
                if !isStill {
                    UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.55)
                    glint = 1
                }
                onLand?()
            }
            if glint > 0 {
                glint = max(0, glint - delta / 0.9)
                // 빠르게 밝아졌다가 천천히 가라앉는다.
                lamp.light?.intensity = 520 + 1_100 * CGFloat(sin(glint * .pi) * glint)
            }
            turn()
        }

        private func turn() {
            let sway = held != 0 ? held : sin(time * 0.9) * 0.2 * swayWeight
            let nod = cos(time * 0.7) * 0.06 * swayWeight
            // 돌아서는 동안: 얼마나 돌았는지 (0…1)
            let isRevealing = startsFaceDown && !hasLanded && !isStill
            let turned = isRevealing ? min(max((angle - .pi) / .pi, 0), 1) : 1
            // 돌아서는 중간에 살짝 이쪽으로 기울어서, 납작하게 도는 것처럼 보이지 않는다.
            let tip = isRevealing ? -0.1 * sin(.pi * turned) : 0
            card.eulerAngles = SCNVector3(
                Float(pitch + nod + tip + Double(lean.height) * 0.22),
                Float(angle + sway + shownYaw + Double(lean.width) * 0.3),
                0
            )
            // 카드가 돌면 위에 뜬 층일수록 도는 쪽으로 더 밀려서, 사람과 글자가 사진 위에 층층이 떠 보인다.
            let slideX = sin(Double(card.eulerAngles.y)), slideY = sin(Double(card.eulerAngles.x))
            for (node, lift) in [(personNode, CardLayout.personLift), (printNode, CardLayout.printLift)] {
                node.position.x = Float(slideX * lift)
                node.position.y = Float(-slideY * lift)
            }
            let scale: Double
            if isStill || skipsEntrance {
                scale = 1
            } else if startsFaceDown {
                // 엎어 둔 동안은 조금 작게 있다가, 돌아서면서 이쪽으로 다가와 제 크기가 된다(중간에 살짝 더 다가왔다가 물러난다).
                let ease = turned * turned * (3 - 2 * turned)
                scale = isRevealing ? 0.9 + 0.1 * ease + 0.07 * sin(.pi * turned) : 1
            } else {
                // 작게 시작해서 제 크기로 온다.
                let grow = min(1, time / 0.7)
                scale = 0.55 + 0.45 * (1 - pow(1 - grow, 3))
            }
            let shown = scale * (1 - 0.055 * press + bump)
            card.scale = SCNVector3(Float(shown), Float(shown), Float(shown))
            // 도장은 크게 떠 있다가 내려앉으며 또렷해진다.
            let size = 1 + (1 - stamped) * 0.75
            for stamp in stamps {
                stamp.opacity = CGFloat(min(1, stamped * 2.2))
                stamp.scale = SCNVector3(Float(size), Float(size), 1)
            }
        }
    }
}

// MARK: - 치수

/// 카드 치수. 면 그림은 300×420 좌표(왼쪽 위가 0,0)로 그리고, 3D 장면은 카드 너비를 1로 본다(가운데가 0,0, 위가 +).
private enum CardLayout {
    static let face = CGSize(width: 300, height: 420)
    static let size = CGSize(width: 1, height: 1.4)
    /// 두께. 실제 카드처럼 얇다 (2026-12-19 사용자 요청: "두께 얇게"). 옆에서 보면 판이라는 것만 겨우 보인다.
    static let depth: CGFloat = 0.013
    /// 가장자리를 굴리는 폭. 두께의 절반보다 작아야 한다.
    static let chamfer: CGFloat = 0.004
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
    /// "골랐어요" 도장의 지름(카드 너비가 1)
    static let stamp: CGFloat = 0.15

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
    /// 테두리를 위 가운데부터 시계 방향으로 `sweep`(0…1)만큼만 보인다. 앞 끝은 살짝 부드럽게.
    static let rimShader = """
    #pragma arguments
    float sweep;
    #pragma transparent
    #pragma body
    float2 rimUV = _surface.diffuseTexcoord - float2(0.5);
    rimUV.y *= 1.385;
    float rimT = atan2(rimUV.x, -rimUV.y) / 6.2831853;
    if (rimT < 0.0) { rimT += 1.0; }
    float rimMask = sweep >= 0.999 ? 1.0 : (1.0 - smoothstep(sweep - 0.012, sweep, rimT)) * step(0.001, sweep);
    _surface.diffuse *= rimMask;
    """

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

/// 아래로 갈수록 서서히 흐려지게 한다 (점진 흐림). 또렷한 그림 위에 조금씩 더 흐린 그림을 다섯 겹, 길게 겹치며 쌓는다.
/// 겹마다 조금씩만 더 흐려지고 겹치는 구간이 길어서 경계가 보이지 않는다. 가장 흐린 곳도 모양을 알아볼 만큼만 흐리다
/// (2026-12-20 사용자 지적: 이름 자리의 흐림이 매우 어색하다. 그 전에는 석 장을 맞바꿔 가며 겹쳐서 사이로 회색 바탕이 비쳤고,
/// 아래쪽이 뭉개진 덩어리처럼 보였다).
/// isOpaque: 사진처럼 빈 곳이 없는 그림이면 참. 가장자리가 투명하게 번지지 않는다.
private struct FadingBlur<Content: View>: View {
    let content: Content
    var isOpaque = false

    private func band(_ radius: CGFloat, from start: CGFloat, to end: CGFloat) -> some View {
        content
            .blur(radius: radius, opaque: isOpaque)
            .mask { LinearGradient(stops: [.init(color: .clear, location: start), .init(color: .black, location: end)], startPoint: .top, endPoint: .bottom) }
    }

    var body: some View {
        ZStack {
            if isOpaque {
                content
            } else {
                // 오려 낸 그림은 또렷한 윤곽이 흐린 겹 아래로 비치지 않게 아래쪽에서 걷어 낸다.
                content
                    .mask { LinearGradient(stops: [.init(color: .black, location: 0.62), .init(color: .clear, location: 0.8)], startPoint: .top, endPoint: .bottom) }
            }
            band(1.2, from: 0.5, to: 0.66)
            band(2.6, from: 0.58, to: 0.76)
            band(4.5, from: 0.66, to: 0.86)
            band(7, from: 0.75, to: 0.95)
            band(10, from: 0.84, to: 1)
        }
    }
}

/// 카드를 가득 채우는 사진. 없으면 앱 기본 프로필 그림을 쓴다.
/// isBehind: 사람을 따로 띄웠을 때의 배경. 조금 흐리게 해서 인물 사진 모드처럼 사람이 도드라지게 한다.
private struct CardPhoto: View {
    let image: UIImage?
    var isBehind = false
    /// 사진이 아니라 꾸민 그림이면 아래쪽을 흐리지 않고 그대로 깐다.
    var isPlain = false

    var body: some View {
        ZStack {
            Color(white: 0.82)
            if isPlain { picture } else { FadingBlur(content: picture, isOpaque: true) }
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
            .init(color: .black.opacity(0), location: 0.46),
            .init(color: .black.opacity(0.1), location: 0.58),
            .init(color: .black.opacity(0.3), location: 0.72),
            .init(color: .black.opacity(0.5), location: 0.86),
            .init(color: .black.opacity(0.66), location: 1)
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
                Image(info.isPaper ? "ReelLogoBlack" : "ReelLogoWhite").resizable().scaledToFit().frame(height: 27)
                Spacer(minLength: 8)
                if info.photoIsAI {
                    Text(tr("AI로 생성된 프로필")).font(.system(size: 10.5, weight: .semibold)).opacity(0.9)
                } else if let badge = info.badge {
                    Text(badge).font(.system(size: 10.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7).opacity(info.isPaper ? 0.5 : 0.78)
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
                // 긴 이름은 글자가 작아져 위쪽 빈 곳도 줄어든다. 그때는 소개 글과 붙지 않게 띄운다.
                .padding(.top, info.name.count > 7 ? 3 : -6)
                .padding(.bottom, -2)
                .padding(.leading, -3)
            // 이름 아래에는 한 줄만 둔다 (나이·동네). 전에는 왼쪽 구석에 나이·동네, 오른쪽 구석에 관심사를 작게 나눠 적었는데,
            // 이름에 붙어 답답하고 기계가 만든 것 같다는 지적을 받았다 (2026-12-20 밤 사용자). 관심사는 뒷면에 있다.
            if !info.detail.isEmpty {
                Text(info.detail)
                    .font(.system(size: 14, weight: .semibold))
                    .tracking(-0.2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .foregroundStyle(info.isPaper ? Color(white: 0.06) : .white)
        .compositingGroup()
        .shadow(color: .black.opacity(info.isPaper ? 0 : 0.2), radius: 7, y: 1)
        .padding(.horizontal, CardLayout.margin)
        .padding(.bottom, 22)
        .frame(width: CardLayout.face.width, height: CardLayout.face.height)
    }
}

/// "골랐어요" 도장: 강조색 원에 흰 체크.
/// 꾹 누르면 둘러지는 테두리의 그림. 카드 면(300×420)과 같은 눈금으로, 카드 가장자리 선 위에 6pt 굵기로 얹힌다
/// (안쪽 3pt는 카드의 까만 가장자리를 덮고, 바깥 3pt는 카드 밖으로 살짝 나온다). 모서리는 카드와 같은 연속 곡률이다.
private struct CardRim: View {
    /// 테두리를 담는 평면의 크기(카드 면 눈금). 카드보다 사방 6pt 크다.
    static let plane = CGSize(width: 312, height: 432)

    var body: some View {
        RoundedRectangle(cornerRadius: CardLayout.radius, style: .continuous)
            .stroke(ReelBrand.accent, lineWidth: 6)
            .frame(width: CardLayout.face.width, height: CardLayout.face.height)
            .frame(width: Self.plane.width, height: Self.plane.height)
    }
}

private struct CardStamp: View {
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 20, weight: .heavy))
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(ReelBrand.accent, in: Circle())
            .overlay { Circle().strokeBorder(.white.opacity(0.28), lineWidth: 1) }
            .padding(3)
            .environment(\.colorScheme, .dark)
    }
}

/// 뒷면: 까만 면에 흰 글자만 얹는다. 한 줄 소개가 가장 크고, 나머지는 작은 이름표와 내용이 짝을 이룬다.
private struct CardBack: View {
    let info: ProfileCardInfo

    /// 뒷면에 적히는 것만 모은 것. 이것이 같으면 뒷면을 다시 굽지 않는다.
    struct Key: Equatable {
        var name, detail, bio: String
        var tags, facts, about, socials: [String]
        var teammate, backLine: String?
        var notes: [CardNote]

        init(info: ProfileCardInfo) {
            name = info.name; detail = info.detail; bio = info.bio
            tags = info.tags; facts = info.facts; about = info.about; socials = info.socials
            teammate = info.teammate; backLine = info.backLine; notes = info.notes
        }
    }

    /// (이름표, 내용)
    private var notes: [(String, String)] {
        if !info.notes.isEmpty { return info.notes.map { ($0.label, $0.text) } }
        var list: [(String, String)] = []
        if !info.tags.isEmpty { list.append((tr("관심사"), info.tags.prefix(6).dotted())) }
        if !info.about.isEmpty { list.append((tr("나"), info.about.dotted())) }
        if !info.facts.isEmpty { list.append((tr("생활"), info.facts.dotted())) }
        if !info.socials.isEmpty { list.append((tr("소셜"), info.socials.dotted())) }
        return list
    }

    var body: some View {
        ZStack {
            Color(white: 0.045)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center) {
                    Image("ReelLogoWhite").resizable().scaledToFit().frame(height: 17)
                    Spacer(minLength: 8)
                    Text(info.teammate ?? info.detail)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .opacity(0.6)
                }

                Text(info.backLine ?? (info.bio.isEmpty ? info.name : info.bio))
                    .font(.system(size: 28, weight: .heavy))
                    .tracking(-0.7)
                    .lineSpacing(1)
                    // 칸을 직접 정한 카드(후보 팀)는 칸이 많아서 큰 글을 두 줄로 줄인다.
                    .lineLimit(info.notes.isEmpty ? 4 : 2)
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
                                .lineLimit(info.notes.isEmpty ? 3 : 2)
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

/// 엎어 둔 동안 보이는 표지. 까만 면 한가운데에 로고만 있다.
private struct CardCover: View {
    var body: some View {
        ZStack {
            Color(white: 0.045)
            Image("ReelLogoWhite").resizable().scaledToFit().frame(width: 132)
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
