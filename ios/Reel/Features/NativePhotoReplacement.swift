import ImageIO
import PhotosUI
import SwiftUI

struct NativePhotoReplacement: View {
    private struct Review: Decodable {
        enum State: String, Decodable {
            case pending = "PENDING"
            case verified = "VERIFIED"
            case retake = "RETAKE"

            var label: String {
                switch self {
                case .pending: "운영자 확인 대기"
                case .verified: "얼굴 확인 완료"
                case .retake: "사진 재제출 필요"
                }
            }
        }

        let available: Bool
        let state: State?
        let photo: String?
    }

    let service: LiveOnboardingService
    let backend: ReelBackend
    @Environment(\.scenePhase) private var phase
    @State private var review: Review?
    @State private var picker: PhotosPickerItem?
    @State private var candidate: UIImage?
    @State private var angle = 0
    @State private var consent = false
    @State private var showingCamera = false
    @State private var issue: String?
    @State private var submitting = false
    @State private var screen = UUID()
    @State private var reviewRequest = UUID()

    var body: some View {
        Form {
            Section {
                Text("새 프로필 사진은 운영자가 얼굴을 다시 확인한 뒤 표시돼요.")
                if let state = review?.state { LabeledContent("검토 상태", value: state.label) }
                if let review, !review.available { Text("지금은 사진을 제출할 수 없어요.") }
                if review == nil && issue == nil { ProgressView() }
                if review != nil { Button("검토 상태 확인") { Task { await loadReview() } } }
            }
            if review?.available == true {
                Section {
                    PhotosPicker("앨범에서 선택", selection: $picker, matching: .images)
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button("카메라 열기") { showingCamera = true }
                    }
                    if let candidate {
                        Image(uiImage: candidate).resizable().scaledToFill()
                            .frame(width: 160, height: 160).rotationEffect(.degrees(Double(angle))).clipped()
                            .accessibilityLabel("프로필 사진 미리보기")
                        Button("사진 90도 회전") { angle = (angle + 90) % 360 }
                        Toggle("운영자 검토 및 프로필 이용에 동의", isOn: $consent)
                        Button("사진 제출") { submit(candidate) }.disabled(!consent)
                    }
                }.disabled(submitting)
            }
            if submitting { ProgressView("사진을 제출하고 있어요") }
            if let issue {
                Text(issue)
                Button("검토 상태 다시 확인") { Task { await loadReview() } }
            }
        }.disabled(submitting)
        .navigationTitle("프로필 사진 변경")
        .task(id: phase) { if phase == .active { await loadReview() } }
        .task(id: picker) { await loadPhoto() }
        .fullScreenCover(isPresented: $showingCamera) {
            FrontCamera { image in
                showingCamera = false
                if let image { select(image) }
            }
        }
        .onChange(of: phase) { _, value in if value == .background { clear() } }
        .onDisappear { if !showingCamera { clear() } }
    }

    private func loadReview() async {
        let view = screen
        let request = UUID()
        reviewRequest = request
        do {
            let state: Review = try await backend.edge("pilot-verification", action: "photo-status", EmptyBody())
            guard view == screen, request == reviewRequest, !Task.isCancelled else { return }
            review = state
            issue = nil
        } catch {
            if view == screen, request == reviewRequest, !Task.isCancelled { issue = error.localizedDescription }
        }
    }

    private func loadPhoto() async {
        guard let picker else { return }
        let view = screen
        do {
            let bytes = try await picker.loadTransferable(type: Data.self)
            guard view == screen, !Task.isCancelled else { return }
            guard let bytes, bytes.count <= 15_000_000,
                  let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1600,
                  ] as CFDictionary) else {
                issue = "15MB 이하의 사진을 다시 선택해 주세요."
                return
            }
            select(UIImage(cgImage: thumbnail))
        } catch {
            if view == screen, !Task.isCancelled { issue = "사진을 불러오지 못했어요." }
        }
    }

    private func select(_ image: UIImage) {
        candidate = image
        angle = 0
        consent = false
        issue = nil
    }

    private func submit(_ image: UIImage) {
        guard consent, !submitting, review?.available == true, let identity = backend.identity else { return }
        submitting = true
        let view = screen
        let lastPhoto = review?.photo
        let cropped = crop(image)
        Task {
            defer { submitting = false }
            do {
                try await service.submitFacePhoto(cropped)
                try backend.verify(identity)
                await backend.images.invalidate(identity.account, resource: identity.account)
                guard view == screen else { return }
                resetSelection()
                await loadReview()
            } catch {
                guard view == screen else { return }
                await loadReview()
                guard view == screen else { return }
                if let photo = review?.photo, photo != lastPhoto {
                    resetSelection()
                    await backend.images.invalidate(identity.account, resource: identity.account)
                } else {
                    issue = error.localizedDescription
                }
            }
        }
    }

    private func crop(_ image: UIImage) -> UIImage {
        let side = min(960, min(image.size.width, image.size.height) * image.scale)
        let scale = side / min(image.size.width, image.size.height)
        let width = image.size.width * scale
        let height = image.size.height * scale
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            context.cgContext.translateBy(x: side / 2, y: side / 2)
            context.cgContext.rotate(by: CGFloat(angle) * .pi / 180)
            image.draw(in: CGRect(x: -width / 2, y: -height / 2, width: width, height: height))
        }
    }

    private func clear() {
        screen = UUID()
        resetSelection()
    }

    private func resetSelection() {
        candidate = nil
        picker = nil
        consent = false
    }
}
