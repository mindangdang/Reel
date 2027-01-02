import PhotosUI
import SwiftUI

// A07 얼굴 인증. 고른 사진이 그대로 프로필 사진이 된다 (민준님 서버와 같은 규칙).
// 얼굴 확인은 model.service가 맡는다. 실제 서비스에서는 사진을 낸 뒤 운영자가 확인하고, 시연 서비스는 잠깐 기다린 뒤 통과시킨다.

struct FaceStepView: View {
    @Environment(OnboardingModel.self) private var model
    @Environment(\.vibe) private var vibe
    private enum Phase { case ready, review, checking, retake, verified }

    @State private var phase: Phase = .ready
    @State private var candidate: UIImage?
    @State private var showsAlbum = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var showsCamera = false
    @State private var loadFailed = false
    @State private var cameraMissing = false
    @State private var showsAI = false
    @State private var failure: OnboardingFailure?

    var body: some View {
        VibePage(
            title: title,
            caption: subtitle,
            primary: primary,
            secondary: secondary,
            progress: model.progress(.face),
            back: VibeBack(isHidden: phase == .checking)
        ) {
            VStack(spacing: VibePageMetrics.gap) {
                viewfinder.frame(minHeight: 260, maxHeight: .infinity).rise(0.25, distance: 92)
            }
        }
        .photosPicker(isPresented: $showsAlbum, selection: $pickerItem, matching: .images)
        // 본인 확인을 통과한 사진으로만 만든다. 고른 결과가 프로필 사진이 되고, 원본은 확인용으로 남는다.
        .sheet(isPresented: $showsAI) {
            if let original = model.verifiedPhoto {
                AIPhotoView(original: original) { picked in
                    model.photo = picked ?? original
                    model.photoIsAI = picked != nil
                    withAnimation(.rState) { candidate = picked ?? original }
                }
                .modifier(VibeSheet())
            }
        }
        .onAppear {
            if model.isFaceVerified { candidate = model.photo; phase = .verified }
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
        switch phase {
        case .ready: tr("얼굴 사진 한 장이면 돼요")
        case .review: tr("이 사진으로 할까요?")
        case .checking: tr("사진을 확인하고 있어요")
        case .retake: tr("다시 찍어 주세요")
        case .verified: tr("사진 정말 잘 나왔어요!")
        }
    }

    private var subtitle: String {
        switch phase {
        case .ready: tr("본인이 맞는지 확인해요.\n이 사진이 프로필 사진이 돼요.")
        case .review: tr("얼굴 전체가 밝고\n또렷하게 보여야 해요.")
        case .checking: tr("잠깐이면 돼요.\n화면을 그대로 두세요.")
        case .retake: failure == .notConnected ? OnboardingFailure.notConnected.message : tr("얼굴이 잘 보이지 않아요.\n밝은 곳에서 정면을 봐 주세요.")
        case .verified: tr("약속을 공개하면\n다른 팀에게 보여요.")
        }
    }

    // MARK: 사진 칸

    /// 넓은 사진 칸. 사진이 없으면 큰 글자가 자리를 채운다. 누르면 단추와 같은 일을 한다.
    private var viewfinder: some View {
        ZStack {
            if let candidate {
                CheckedPhoto(image: candidate, isChecking: phase == .checking)
                    .id(ObjectIdentifier(candidate))
                    .transition(.opacity)
            } else {
                VibeTile {
                    // 사진이 들어올 자리를 큰 글자가 채우고 있다가, 사진이 오면 비켜난다.
                    BlockWord(word: phase == .retake ? poster("다시한번") : poster("얼굴사진")).padding(26)
                }
                .transition(.opacity)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: VibePageMetrics.corner, style: .continuous))
        .onTapGesture { if candidate == nil { takePhoto() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(candidate == nil ? tr("사진이 들어갈 자리") : tr("고른 사진"))
    }

    // MARK: 버튼

    private var primary: VibeButton {
        switch phase {
        case .ready, .retake: VibeButton(title: phase == .ready ? tr("사진 찍기") : tr("다시 찍기"), action: takePhoto)
        case .review, .checking: VibeButton(title: tr("이 사진 쓰기"), isBusy: phase == .checking, demo: model.demoChoices([("확인 실패", .rejected)]) { submit() }) { submit() }
        case .verified: VibeButton(title: tr("계속")) { model.advance(from: .face) }
        }
    }

    private var secondary: VibeButton {
        switch phase {
        case .ready, .retake: VibeButton(title: tr("앨범")) { showsAlbum = true }
        case .review, .checking: VibeButton(title: tr("다시 고르기"), isDisabled: phase == .checking) { reset() }
        case .verified: VibeButton(title: tr("AI로 꾸미기")) { showsAI = true }
        }
    }

    // MARK: 동작

    private func takePhoto() {
        #if targetEnvironment(simulator) && (DEBUG || REEL_DEMO)
        review(DemoFace.image(4))  // 시뮬레이터의 카메라는 회색 빈 화면이라 견본 사진을 쓴다.
        #else
        if UIImagePickerController.isSourceTypeAvailable(.camera) { showsCamera = true } else { cameraMissing = true }
        #endif
    }

    private func review(_ image: UIImage) {
        // 확인하는 동안 늦게 도착한 사진은 받지 않는다.
        guard phase != .checking else { return }
        Haptic.medium()
        let image = Self.shrunk(image)
        withAnimation(.smooth(duration: 0.35)) {
            candidate = image
            phase = .review
        }
    }

    private func reset() {
        pickerItem = nil
        withAnimation(.smooth(duration: 0.4)) { candidate = nil; phase = .ready }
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
            let began = ContinuousClock.now
            let passes: Bool
            do {
                try await model.service.checkFace(sent)
                passes = true
            } catch {
                passes = false
                failure = error.onboardingFailure
            }
            if passes {
                // 답이 금방 와도 색 칸이 사진을 한 번은 다 훑는다.
                try? await Task.sleep(until: began + .seconds(2.6), clock: .continuous)
                // 확인에 보낸 그 사진만 쓴다.
                candidate = sent
                model.photo = sent
                model.verifiedPhoto = sent
                model.photoIsAI = false
                model.isFaceVerified = true
                Haptic.success()
                withAnimation(.smooth(duration: 0.6)) { phase = .verified }
            } else {
                Haptic.warning()
                pickerItem = nil
                withAnimation(.smooth(duration: 0.5)) { candidate = nil; phase = .retake }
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
}

/// 고른 사진. 확인하는 동안 사진이 색이 다른 세 칸으로 나뉘고, 칸의 경계가 고무처럼 늘었다 줄며 위에서 아래로 훑는다.
/// 다 보면 본래 색의 사진이 위에서부터 칸들을 밀어내고 한 장으로 돌아온다. 확인 표시는 따로 얹지 않는다: 돌아온 사진이 그 표시다
/// (2027-01-01 사용자: 사진이 바탕색에 잠겼다 떠오르고 동그란 체크가 붙던 앞의 모습에 "이미지 검사하는 저 과정이 별로임 감각적이지 않아").
private struct CheckedPhoto: View {
    let image: UIImage
    let isChecking: Bool
    /// 지금까지 경계가 움직인 수. 0이면 사진 한 장이다.
    @State private var beat = 0
    @Environment(\.accessibilityReduceMotion) private var calm

    private static let tints: [Tone] = [.pink, .orange, .navy]
    /// 칸 높이의 비율. 맨 앞은 본래 색의 사진이다.
    private var weights: [CGFloat] { beat == 0 ? [1, 0, 0, 0] : [[0, 2.6, 1, 1], [0, 1, 2.6, 1], [0, 1, 1, 2.6]][(beat - 1) % 3] }

    var body: some View {
        GeometryReader { proxy in
            let gap = beat == 0 ? 0 : VibePageMetrics.gap, sum = weights.reduce(0, +)
            let heights = weights.map { (proxy.size.height + gap) * $0 / sum }
            ZStack {
                ForEach(0..<4, id: \.self) { index in
                    let height = max(0, heights[index] - gap)
                    photo(index)
                        .mask(alignment: .top) {
                            RoundedRectangle(cornerRadius: min(VibePageMetrics.corner, height / 2), style: .continuous)
                                .frame(height: height)
                                .offset(y: heights.prefix(index).reduce(0, +))
                        }
                }
            }
        }
        .task(id: isChecking) {
            while isChecking, !calm, !Task.isCancelled {
                withAnimation(Self.move) { beat += 1 }
                try? await Task.sleep(for: .seconds(0.85))
            }
            if beat > 0, !isChecking { withAnimation(Self.move) { beat = 0 } }
        }
    }

    private static let move = Animation.timingCurve(0.45, 0, 0.15, 1, duration: 0.95)

    /// 세 칸은 사진의 밝기만 남기고 한 가지 색으로 물들인다.
    @ViewBuilder private func photo(_ index: Int) -> some View {
        if index == 0 { VibePhoto(image: image) } else {
            let dye = Self.tints[index - 1].dye
            VibePhoto(image: image)
                .grayscale(1)
                .colorMultiply(dye.span)
                .overlay { dye.dark.blendMode(.plusLighter) }
                .compositingGroup()
        }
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
