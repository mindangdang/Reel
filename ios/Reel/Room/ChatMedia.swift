import AVFoundation
import SwiftUI
import UIKit

// 대화에 보내는 사진과 음성 (2026-12-22).
// 입력창의 더하기(사진 찍기·사진 보내기)와 음성 단추가 실제로 일하게 하려고 만들었다.
// 올리는 일은 ChatOutbox(보내기함)가 MeetService.send(_:id:room:)으로 한다. 서버가 붙기 전에는 시연 서비스가 이 기기 안에서만 돌려준다.

// MARK: - 사진

/// 대화 속 사진. 아주 길거나 넓은 사진은 가운데만 보이게 자른다. 아직 불러오는 중이면 빈 칸을 보인다.
struct ChatPhoto: View {
    /// 사진은 앞뒤 말과 이어져도 늘 사방이 둥글다: 자리에서 커지는 효과(PhotoZoomSource)가 이 모양으로만 깎을 수 있어서, 불러오는 동안만 모양이 달랐다.
    static let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)

    let photo: UIImage?
    /// 방 화면의 너비. 사진은 그 60%까지, 240을 넘지 않는다.
    let areaWidth: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let width = min(areaWidth * 0.6, 240)
        let ratio = photo.map { min(max($0.size.width / max($0.size.height, 1), 0.7), 1.6) } ?? 1
        BubbleSkin.received(scheme)
            .frame(width: width, height: width / ratio)
            .overlay {
                if let photo { Image(uiImage: photo).resizable().scaledToFill() }
            }
            .clipShape(Self.shape)
            .contentShape(Self.shape)
            .contentShape(.contextMenuPreview, Self.shape)
    }
}

/// 사진을 화면 가득 본다. 두 손가락으로 벌리거나 두 번 눌러 키운다. iOS 18부터는 사진 자리에서 커지며 열리고, 아래로 끌면 닫힌다.
struct ChatPhotoViewer: View {
    let photo: UIImage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZoomingPhoto(photo: photo)
            .ignoresSafeArea()
            .background { Color.black.ignoresSafeArea() }
            .accessibilityElement()
            .accessibilityLabel(tr("사진"))
            .accessibilityAddTraits(.isImage)
            .overlay(alignment: .topLeading) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                        .onboardingGlass(in: Circle())
                }
                .buttonStyle(TapStyle())
                .accessibilityLabel(tr("닫기"))
                .padding(.leading, 16)
                .padding(.top, 4)
            }
            .environment(\.colorScheme, .dark)
            .statusBarHidden()
    }
}

private struct ZoomingPhoto: UIViewRepresentable {
    let photo: UIImage
    func makeUIView(context: Context) -> ZoomingPhotoView { ZoomingPhotoView(photo: photo) }
    func updateUIView(_ view: ZoomingPhotoView, context: Context) {}
}

private final class ZoomingPhotoView: UIScrollView, UIScrollViewDelegate {
    private let picture: UIImageView
    private var fitted = CGSize.zero

    init(photo: UIImage) {
        picture = UIImageView(image: photo)
        picture.contentMode = .scaleAspectFit
        super.init(frame: .zero)
        delegate = self
        maximumZoomScale = 4
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        addSubview(picture)
        let double = UITapGestureRecognizer(target: self, action: #selector(toggleZoom))
        double.numberOfTapsRequired = 2
        addGestureRecognizer(double)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != fitted else { return }
        fitted = bounds.size
        zoomScale = 1
        picture.frame = CGRect(origin: .zero, size: bounds.size)
        contentSize = bounds.size
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

    @objc private func toggleZoom(_ tap: UITapGestureRecognizer) {
        if zoomScale > 1 { return setZoomScale(1, animated: true) }
        let point = tap.location(in: picture)
        let size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }
}

/// 사진 자리에서 커지며 열리는 전환 (iOS 18부터). 그 전에는 아래에서 올라온다.
struct PhotoZoomSource: ViewModifier {
    let id: String
    let space: Namespace.ID

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.matchedTransitionSource(id: id, in: space) { $0.clipShape(ChatPhoto.shape) }
        } else {
            content
        }
    }
}

struct PhotoZoomTarget: ViewModifier {
    let id: String
    let space: Namespace.ID

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) { content.navigationTransition(.zoom(sourceID: id, in: space)) } else { content }
    }
}

/// 시스템 카메라. 찍은 사진을 돌려주고, 그만두면 nil을 돌려준다.
struct ChatCamera: UIViewControllerRepresentable {
    let onFinish: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onFinish: (UIImage?) -> Void
        init(onFinish: @escaping (UIImage?) -> Void) { self.onFinish = onFinish }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onFinish(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onFinish(nil) }
    }
}

extension UIImage {
    /// 대화에 올릴 크기: 긴 쪽 1600픽셀. 원본은 너무 커서 들고 있거나 올리기에 무겁다. 스크롤이 끊기지 않게 미리 풀어 둔다.
    func fittedForChat() async -> UIImage {
        let longest = max(size.width, size.height) * scale
        guard longest > 1600 else { return await byPreparingForDisplay() ?? self }
        let ratio = 1600 / longest
        return await byPreparingThumbnail(ofSize: CGSize(width: size.width * scale * ratio, height: size.height * scale * ratio)) ?? self
    }
}

// MARK: - 음성

/// 대화 속 음성: 틀기 단추, 소리 물결, 길이. 누르면 듣고 다시 누르면 멈춘다.
/// 듣는 동안의 진행은 이 뷰만 읽는다: 방 화면이 읽으면 0.05초마다 대화 전체를 다시 그린다.
struct ChatVoice: View {
    let id: String
    let voice: RoomVoice
    let player: VoicePlayer

    var body: some View {
        let progress: Double? = player.current == id ? player.progress : nil
        HStack(spacing: 10) {
            Image(systemName: progress != nil && player.isPlaying ? "pause.fill" : "play.fill")
                .font(.body)
                .frame(width: 22, height: 22)
                .contentTransition(.symbolEffect(.replace))
            ZStack(alignment: .leading) {
                VoiceBars(levels: voice.levels).opacity(progress == nil ? 1 : 0.4)
                if let progress {
                    VoiceBars(levels: voice.levels).mask(alignment: .leading) {
                        GeometryReader { proxy in Rectangle().frame(width: proxy.size.width * progress) }
                    }
                }
            }
            .frame(width: CGFloat(voice.levels.count) * VoiceBars.pitch, height: 24)
            Text(Self.time(voice.seconds * (1 - (progress ?? 0))))
                .font(.caption.weight(.medium).monospacedDigit())
        }
        .padding(.leading, 12)
        .padding(.trailing, 14)
        .padding(.vertical, 8)
    }

    static func time(_ seconds: Double) -> String { Duration.seconds(seconds.rounded()).formatted(.time(pattern: .minuteSecond)) }
}

/// 소리의 크기를 세로 막대로 그린 물결. 자리가 모자라면 마지막 막대들만 그린다(녹음 중에는 새 소리가 오른쪽에서 들어온다).
struct VoiceBars: Shape {
    let levels: [Double]
    /// 막대 하나가 차지하는 너비(막대 2.5와 사이 2)
    static let pitch: CGFloat = 4.5

    func path(in rect: CGRect) -> Path {
        Path { path in
            let shown = levels.suffix(max(Int(rect.width / Self.pitch), 0))
            for (index, level) in shown.enumerated() {
                let height = max(3, rect.height * CGFloat(level))
                let bar = CGRect(x: rect.minX + CGFloat(index) * Self.pitch, y: rect.midY - height / 2, width: 2.5, height: height)
                path.addRoundedRect(in: bar, cornerSize: CGSize(width: 1.25, height: 1.25), style: .continuous)
            }
        }
    }
}

/// 소리 자리(AVAudioSession)를 잡고 돌려주는 일. 화면이 멈칫할 만큼 걸릴 수 있어 화면 밖에서, 부른 차례대로 한다.
private enum SoundSeat {
    private static let queue = DispatchQueue(label: "app.reel.sound", qos: .userInitiated)

    static func take(_ category: AVAudioSession.Category, options: AVAudioSession.CategoryOptions = []) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    let session = AVAudioSession.sharedInstance()
                    try session.setCategory(category, mode: .default, options: options)
                    try session.setActive(true)
                    done.resume()
                } catch {
                    done.resume(throwing: error)
                }
            }
        }
    }

    /// 듣고 있던 음악이 다시 나오게 돌려준다.
    static func giveBack() {
        queue.async { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }
}

/// 음성 메시지 녹음. 한 번에 하나, 1분까지.
@MainActor
@Observable
final class VoiceRecorder {
    enum Phase { case idle, recording, stopped }
    enum Start { case started, denied, failed, cancelled }

    private(set) var phase = Phase.idle
    private(set) var seconds: Double = 0
    /// 0.1초마다 잰 소리의 크기(0…1)
    private(set) var levels: [Double] = []

    /// 가장 긴 녹음(초)
    static let limit: Double = 60
    /// 이보다 짧으면 잘못 누른 것으로 보고 보내지 않는다.
    static let shortest: Double = 1
    var isLongEnough: Bool { seconds >= Self.shortest }

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    /// 권한을 묻거나 소리 자리를 잡는 사이에 그만뒀는지 알아채려고 둔다.
    @ObservationIgnored private var attempt = 0
    /// 권한을 묻거나 소리 자리를 잡는 중. 이때 또 누른 것은 버린다: 두 번째가 잡은 자리를 첫 번째가 돌려주면서 녹음이 0초에서 끊긴다(독립 리뷰).
    @ObservationIgnored private var isPreparing = false

    func start() async -> Start {
        guard phase == .idle, !isPreparing else { return .cancelled }
        isPreparing = true
        defer { isPreparing = false }
        attempt += 1
        let mine = attempt
        #if DEBUG
        // 확인용: `-fakemic YES`로 실행하면 마이크를 켜지 않고 만든 소리를 쓴다. 시뮬레이터에서는 진짜 마이크가 맥의 마이크다.
        if Self.isFake { return begin(nil) }
        #endif
        let isAllowed = await AVAudioApplication.requestRecordPermission()
        guard mine == attempt else { return .cancelled }
        guard isAllowed else { return .denied }
        do {
            try await SoundSeat.take(.playAndRecord, options: .defaultToSpeaker)
            guard mine == attempt else {
                SoundSeat.giveBack()
                return .cancelled
            }
            let file = URL.temporaryDirectory.appending(path: "voice-\(UUID().uuidString).m4a")
            let recorder = try AVAudioRecorder(url: file, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
            ])
            recorder.isMeteringEnabled = true
            guard recorder.record(forDuration: Self.limit) else { throw OnboardingFailure.failed }
            return begin(recorder)
        } catch {
            guard mine == attempt else { return .cancelled }
            SoundSeat.giveBack()
            return .failed
        }
    }

    private func begin(_ recorder: AVAudioRecorder?) -> Start {
        self.recorder = recorder
        seconds = 0
        levels = []
        phase = .recording
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
                self?.tick()
            }
        }
        return .started
    }

    private func tick() {
        guard phase == .recording else { return }
        #if DEBUG
        if Self.isFake {
            seconds += 0.1
            levels.append(0.12 + 0.88 * abs(sin(seconds * 3.1) * sin(seconds * 1.3 + 0.6)))
            if seconds >= Self.limit { stop() }
            return
        }
        #endif
        // 1분이 다 됐거나, 전화가 오거나 앱을 나가서 시스템이 멈췄다. 녹음한 데까지는 남겨 두고 보낼지 고르게 한다.
        guard let recorder, recorder.isRecording else { return stop() }
        recorder.updateMeters()
        seconds = recorder.currentTime
        // -50dB 아래는 조용한 것으로 본다.
        levels.append(min(max((Double(recorder.averagePower(forChannel: 0)) + 50) / 50, 0), 1))
    }

    /// 녹음을 멈춘다. 녹음한 것은 보내거나 지울 때까지 남아 있다.
    func stop() {
        guard phase == .recording else { return }
        ticker?.cancel()
        ticker = nil
        phase = .stopped
        guard let recorder else { return }
        recorder.stop()
        SoundSeat.giveBack()
    }

    /// 녹음을 끝내고 보낼 음성을 돌려준다. 너무 짧으면 지우고 nil을 돌려준다.
    func take() -> RoomVoice? {
        stop()
        guard phase == .stopped, isLongEnough else {
            cancel()
            return nil
        }
        defer { reset() }
        #if DEBUG
        if Self.isFake { return DemoVoice.make(seconds: seconds) }
        #endif
        guard let file = recorder?.url else { return nil }
        return RoomVoice(file: file, seconds: seconds, levels: Self.bars(levels, seconds: seconds))
    }

    /// 녹음을 버린다. 권한을 묻는 중이었으면 허락해도 시작하지 않는다.
    func cancel() {
        attempt += 1
        stop()
        recorder?.deleteRecording()
        reset()
    }

    private func reset() {
        recorder = nil
        phase = .idle
        seconds = 0
        levels = []
    }

    /// 말풍선에 그릴 막대로 줄인다. 길수록 막대가 많다(12~30개).
    private static func bars(_ levels: [Double], seconds: Double) -> [Double] {
        let count = min(max(Int(seconds) + 11, 12), 30)
        guard !levels.isEmpty else { return Array(repeating: 0.1, count: count) }
        return (0..<count).map { index in
            let from = min(index * levels.count / count, levels.count - 1)
            let to = min(max((index + 1) * levels.count / count, from + 1), levels.count)
            return levels[from..<to].max() ?? 0
        }
    }

    #if DEBUG
    private static var isFake: Bool { UserDefaults.standard.bool(forKey: "fakemic") }
    #endif
}

/// 음성 메시지 듣기. 한 번에 하나만 나온다.
@MainActor
@Observable
final class VoicePlayer {
    /// 지금 트는(또는 잠깐 멈춘) 말의 id
    private(set) var current: String?
    private(set) var isPlaying = false
    private(set) var progress: Double = 0
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    /// 소리 자리를 잡는 사이에 다른 말을 눌렀는지 알아채려고 둔다.
    @ObservationIgnored private var attempt = 0

    /// 누르면 틀고, 다시 누르면 잠깐 멈춘다. 틀 수 없으면 false.
    func toggle(_ voice: RoomVoice, id: String) async -> Bool {
        if current == id, let player {
            if isPlaying {
                ticker?.cancel()
                player.pause()
                isPlaying = false
                return true
            }
            guard player.play() else {
                stop()
                return false
            }
            watch()
            return true
        }
        clear()
        attempt += 1
        let mine = attempt
        current = id
        isPlaying = true
        do {
            try await SoundSeat.take(.playback)
            guard mine == attempt else { return true }
            let player = try AVAudioPlayer(contentsOf: voice.file)
            guard player.play() else { throw OnboardingFailure.failed }
            self.player = player
        } catch {
            guard mine == attempt else { return true }
            stop()
            return false
        }
        watch()
        return true
    }

    private func watch() {
        isPlaying = true
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled else { return }
                self?.tick()
            }
        }
    }

    private func tick() {
        guard isPlaying, let player else { return }
        // 다 들었거나, 전화가 오거나 앱을 나가서 시스템이 멈췄다.
        guard player.isPlaying else { return stop() }
        progress = player.duration > 0 ? player.currentTime / player.duration : 0
    }

    func stop() {
        attempt += 1
        guard current != nil else { return }
        clear()
        SoundSeat.giveBack()
    }

    private func clear() {
        ticker?.cancel()
        ticker = nil
        player?.stop()
        player = nil
        current = nil
        isPlaying = false
        progress = 0
    }
}
