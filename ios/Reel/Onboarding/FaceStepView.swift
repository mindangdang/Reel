import PhotosUI
import SwiftUI

// A07 얼굴 인증. 고른 사진이 그대로 프로필 사진이 된다 (민준님 서버와 같은 규칙).
// 얼굴 확인은 model.service가 맡는다. 실제 서비스에서는 사진을 낸 뒤 운영자가 확인하고, 시연 서비스는 잠깐 기다린 뒤 통과시킨다.

struct FaceStepView: View {
    @Environment(OnboardingModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private enum Phase { case ready, review, checking, retake, verified }

    @State private var phase: Phase = .ready
    @State private var candidate: UIImage?
    @State private var ring: CGFloat = 0
    @State private var pickerItem: PhotosPickerItem?
    @State private var showsCamera = false
    @State private var loadFailed = false
    @State private var cameraMissing = false
    @State private var showsAI = false
    @State private var failure: OnboardingFailure?

    var body: some View {
        OnboardingPage(title: title, subtitle: subtitle, progress: OnboardingStep.face.progress) {
            viewfinder
        } footer: {
            footer
        }
        .onboardingBackHidden(phase == .checking)
        .onAppear {
            if model.isFaceVerified { candidate = model.photo; ring = 1; phase = .verified }
        }
        .task(id: pickerItem) { await loadPicked() }
        .fullScreenCover(isPresented: $showsCamera) {
            FrontCamera { image in
                showsCamera = false
                if let image { review(image) }
            }
            .ignoresSafeArea()
        }
        .alert(tr("카메라를 쓸 수 없어요"), isPresented: $cameraMissing) {
            Button(tr("확인"), role: .cancel) {}
        } message: {
            Text(tr("앨범에서 얼굴 사진을 골라 주세요."))
        }
        .alert(tr("사진을 불러오지 못했어요"), isPresented: $loadFailed) {
            Button(tr("확인"), role: .cancel) {}
        } message: {
            Text(tr("다른 사진을 골라 주세요."))
        }
    }

    // MARK: 글

    private var title: String {
        if model.live?.progress?.faceState == "PENDING" && phase != .verified { return "얼굴 사진 검토 중이에요" }
        return switch phase {
        case .ready: tr("얼굴 사진 한 장이면 돼요")
        case .review: tr("이 사진으로 할까요?")
        case .checking: tr("사진을 확인하고 있어요")
        case .retake: tr("다시 찍어 주세요")
        case .verified: tr("사진 정말 잘 나왔어요!")
        }
    }

    private var subtitle: String {
        if model.live?.progress?.faceState == "PENDING" && phase != .verified { return "승인 뒤 계속할 수 있어요. 나중에 다시 확인해 주세요." }
        return switch phase {
        case .ready: tr("본인이 맞는지 확인해요.\n이 사진이 프로필 사진이 돼요.")
        case .review: tr("얼굴 전체가 밝고\n또렷하게 보여야 해요.")
        case .checking: tr("잠깐이면 돼요.\n화면을 그대로 두세요.")
        case .retake: failure == .notConnected ? OnboardingFailure.notConnected.message : tr("얼굴이 잘 보이지 않아요.\n밝은 곳에서 정면을 봐 주세요.")
        case .verified: tr("상대 팀에게는\n동의한 뒤에만 보여요.")
        }
    }

    // MARK: 둥근 화면과 눈금 고리

    private var viewfinder: some View {
        ZStack {
            TickRing().stroke(.primary.opacity(0.18), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            TickRing(amount: ring).stroke(ReelBrand.ring, style: StrokeStyle(lineWidth: 3, lineCap: .round))

            Group {
                if let candidate {
                    Image(uiImage: candidate).resizable().scaledToFill()
                } else {
                    Color.primary.opacity(0.06).overlay(alignment: .bottom) {
                        Image(systemName: "person.fill")
                            .resizable()
                            .scaledToFit()
                            .foregroundStyle(.primary.opacity(0.16))
                            .frame(width: 178)
                            .offset(y: 14)
                    }
                }
            }
            .frame(width: 226, height: 226)
            .clipShape(Circle())
            .overlay {
                if phase == .verified { GlassCheck().offset(x: 80, y: 80) }
            }
        }
        .frame(width: 282, height: 282)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(candidate == nil ? tr("사진이 들어갈 자리") : tr("고른 사진"))
    }

    // MARK: 버튼

    @ViewBuilder private var footer: some View {
        switch phase {
        case .ready, .retake:
            if model.live?.progress?.faceState == "PENDING" {
                OnboardingPrimaryButton(title: "승인 상태 확인", isBusy: refreshing) { refreshApproval() }
            } else {
            OnboardingButtonPair {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    OnboardingSecondaryLabel(title: tr("앨범"))
                }
                .onboardingSecondaryButton()
                .accessibilityLabel(tr("앨범에서 고르기"))
                OnboardingPrimaryButton(title: phase == .ready ? tr("사진 찍기") : tr("다시 찍기"), showsArrow: false, action: takePhoto)
            }
            }
        case .review, .checking:
            OnboardingButtonPair {
                Button { reset() } label: { OnboardingSecondaryLabel(title: tr("다시 고르기")) }
                    .onboardingSecondaryButton()
                    .disabled(phase == .checking)
                OnboardingPrimaryButton(
                    title: tr("이 사진 쓰기"),
                    isBusy: phase == .checking,
                    demo: model.demoChoices([("확인 실패", .rejected)]) { submit() }
                ) { submit() }
            }
        case .verified:
            OnboardingButtonPair {
                if model.live == nil {
                    Button { showsAI = true } label: { OnboardingSecondaryLabel(title: tr("AI로 꾸미기")) }
                        .onboardingSecondaryButton()
                }
                OnboardingPrimaryButton(title: tr("계속")) { model.advance(from: .face) }
            }
            // 본인 확인을 통과한 사진으로만 만든다. 고른 결과가 프로필 사진이 되고, 원본은 확인용으로 남는다.
            .sheet(isPresented: $showsAI) {
                if let original = model.verifiedPhoto {
                    AIPhotoView(original: original) { picked in
                        model.photo = picked ?? original
                        model.photoIsAI = picked != nil
                        withAnimation(.rState) { candidate = picked ?? original }
                    }
                }
            }
        }
    }

    // MARK: 동작

    @State private var refreshing = false

    private func refreshApproval() {
        guard !refreshing, let live = model.live else { return }
        refreshing = true
        Task {
            defer { refreshing = false }
            do {
                if try await live.refresh().faceVerified {
                    model.isFaceVerified = true
                    phase = .verified
                } else { failure = .pending }
            } catch { failure = error.onboardingFailure }
        }
    }

    private func takePhoto() {
        #if targetEnvironment(simulator)
        guard model.live == nil else { failure = .notConnected; return }
        review(Self.simulatorSample)  // 시뮬레이터의 카메라는 회색 빈 화면이다.
        #else
        if UIImagePickerController.isSourceTypeAvailable(.camera) { showsCamera = true } else { cameraMissing = true }
        #endif
    }

    private func review(_ image: UIImage) {
        Haptic.medium()
        let image = Self.shrunk(image)
        withAnimation(.smooth(duration: 0.35)) {
            candidate = image
            ring = 0
            phase = .review
        }
    }

    private func reset() {
        pickerItem = nil
        withAnimation(.rState) { candidate = nil; ring = 0; phase = .ready }
    }

    /// 긴 쪽 1600픽셀로 줄인다. 원본은 너무 커서 들고 있거나 올리기에 무겁다.
    private static func shrunk(_ image: UIImage) -> UIImage {
        let longest = max(image.size.width, image.size.height) * image.scale
        guard longest > 1600 else { return image }
        let ratio = 1600 / longest
        let size = CGSize(width: image.size.width * image.scale * ratio, height: image.size.height * image.scale * ratio)
        return image.preparingThumbnail(of: size) ?? image
    }

    private func submit() {
        guard phase != .checking, let sent = candidate else { return }
        Task {
            withAnimation(.rState) { phase = .checking }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 1.8)) { ring = 0.9 }
            let passes: Bool
            do {
                try await model.service.checkFace(sent)
                passes = true
            } catch {
                passes = false
                failure = error.onboardingFailure
            }
            if passes {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { ring = 1 }
                model.photo = candidate
                model.verifiedPhoto = candidate
                model.photoIsAI = false
                model.isFaceVerified = true
                Haptic.success()
                withAnimation(.spring(duration: 0.5, bounce: 0.3)) { phase = .verified }
            } else {
                Haptic.warning()
                pickerItem = nil
                withAnimation(.rState) { candidate = nil; ring = 0; phase = .retake }
            }
        }
    }

    private func loadPicked() async {
        guard let pickerItem else { return }
        if let data = try? await pickerItem.loadTransferable(type: Data.self), let image = UIImage(data: data) {
            review(image)
        } else {
            self.pickerItem = nil
            loadFailed = true
        }
    }

    /// 시뮬레이터용 예시 그림
    private static let simulatorSample: UIImage = {
        let size = CGSize(width: 600, height: 600)
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor(red: 0.98, green: 0.78, blue: 0.36, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(red: 0.20, green: 0.31, blue: 0.96, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 90, y: 400, width: 420, height: 420))
            UIColor(red: 1, green: 0.88, blue: 0.78, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 185, y: 150, width: 230, height: 270))
            UIColor(red: 0.16, green: 0.11, blue: 0.10, alpha: 1).setFill()
            let hair = UIBezierPath(arcCenter: CGPoint(x: 300, y: 262), radius: 128, startAngle: .pi, endAngle: 0, clockwise: true)
            hair.addQuadCurve(to: CGPoint(x: 172, y: 262), controlPoint: CGPoint(x: 330, y: 190))
            hair.fill()
            context.cgContext.fillEllipse(in: CGRect(x: 242, y: 280, width: 18, height: 22))
            context.cgContext.fillEllipse(in: CGRect(x: 340, y: 280, width: 18, height: 22))
            let smile = UIBezierPath(arcCenter: CGPoint(x: 300, y: 330), radius: 36, startAngle: 0.35, endAngle: .pi - 0.35, clockwise: true)
            smile.lineWidth = 9
            smile.lineCapStyle = .round
            UIColor(red: 0.16, green: 0.11, blue: 0.10, alpha: 1).setStroke()
            smile.stroke()
        }
    }()
}

/// 얼굴 등록 화면처럼 둥글게 늘어선 눈금. amount만큼 위에서부터 채워진다.
private struct TickRing: Shape {
    var amount: CGFloat = 1
    var animatableData: CGFloat {
        get { amount }
        set { amount = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let count = 72
        let outer = min(rect.width, rect.height) / 2 - 2
        for index in 0..<count where CGFloat(index) < amount * CGFloat(count) {
            let angle = CGFloat(index) / CGFloat(count) * 2 * .pi - .pi / 2
            let direction = CGPoint(x: cos(angle), y: sin(angle))
            path.move(to: CGPoint(x: rect.midX + direction.x * (outer - 12), y: rect.midY + direction.y * (outer - 12)))
            path.addLine(to: CGPoint(x: rect.midX + direction.x * outer, y: rect.midY + direction.y * outer))
        }
        return path
    }
}

private struct FrontCamera: UIViewControllerRepresentable {
    let onFinish: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        if UIImagePickerController.isCameraDeviceAvailable(.front) { picker.cameraDevice = .front }
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onFinish: (UIImage?) -> Void
        init(onFinish: @escaping (UIImage?) -> Void) { self.onFinish = onFinish }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onFinish(info[.originalImage] as? UIImage)
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onFinish(nil) }
    }
}
