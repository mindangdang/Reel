import AVFoundation
import PhotosUI
import SwiftUI

// 팀 사진 (2026-12-22 사용자: "팀 생성과정에서 프로필 추가할 수 있게 만들고, 추후에도 추가할 수 있게 할것 그리고 팀 프로필 있으면 채팅방
// 대화하는 팀 프로필로 해두고, 만약 팀 프로필이 없다 하면 상대 두명 프로필 겹쳐서 (대각선으로) 자연스럽게 올려놔 그냥 인스타그램 처럼").
//   TeamAvatar: 팀을 나타내는 동그라미. 채팅방과 내 팀 목록이 함께 쓴다.
//   TeamPhotoField: 그 동그라미를 눌러 사진을 넣고 바꾸고 지우는 자리. 팀 이름 화면과 아래 시트가 함께 쓴다.
//   TeamPhotoFlow: 앨범이나 카메라에서 고르고 동그라미에 맞추는 창.
//   TeamEditSheet: 나중에 팀 사진과 이름을 고치는 시트. 팀 관리와 채팅방의 방 정보에서 연다.
// 저장하고 상대 팀에게 전하는 일은 서버가 맡는다(OnboardingService.saveTeam, MeetService.updateTeam, CandidateTeam.photo).

// MARK: - 팀 동그라미

/// 팀을 나타내는 동그라미. 팀 사진이 있으면 그 사진, 없으면 두 사람의 얼굴이 대각선으로 겹친다.
struct TeamAvatar: View {
    let photo: UIImage?
    /// 두 사람의 사진. 첫 사람이 왼쪽 위(뒤), 둘째 사람이 오른쪽 아래(앞)에 선다.
    let faces: [UIImage?]
    let size: CGFloat

    var body: some View {
        if photo == nil, faces.count > 1 {
            FacePair(size: size) { TeamFace(photo: faces[0], size: $0) } front: { TeamFace(photo: faces[1], size: $0) }
        } else {
            TeamFace(photo: photo ?? faces.first ?? nil, size: size)
        }
    }
}

/// 두 동그라미를 대각선으로 겹친 것. 비율은 인스타그램의 단체 대화방을 잰 값이다: 하나가 전체의 68%, 앞 동그라미 둘레의 틈이 3.5%.
/// 틈은 색으로 칠하지 않고 뒤 동그라미를 도려내서 만든다. 대화가 뒤로 지나가거나 테마가 바뀌어도 바탕이 그대로 비친다.
struct FacePair<Back: View, Front: View>: View {
    let size: CGFloat
    /// 넘겨받는 값은 동그라미 하나의 지름이다.
    @ViewBuilder let back: (CGFloat) -> Back
    @ViewBuilder let front: (CGFloat) -> Front

    var body: some View {
        let face = size * 0.68
        ZStack {
            back(face)
                .clipShape(CutCircle(step: size - face, gap: size * 0.035))
                .frame(width: size, height: size, alignment: .topLeading)
            front(face)
                .frame(width: size, height: size, alignment: .bottomTrailing)
        }
    }
}

/// 오른쪽 아래로 step만큼 옮겨 간 동그라미와 그 둘레의 틈을 도려낸 동그라미
private struct CutCircle: Shape {
    let step: CGFloat
    let gap: CGFloat

    func path(in rect: CGRect) -> Path {
        Path(ellipseIn: rect).subtracting(Path(ellipseIn: rect.offsetBy(dx: step, dy: step).insetBy(dx: -gap, dy: -gap)))
    }
}

extension TeamAvatar {
    init(_ team: CandidateTeam, size: CGFloat) {
        self.init(photo: team.photo, faces: team.members.map(\.photo), size: size)
    }
}

// MARK: - 사진 넣는 자리

/// 팀 사진을 넣는 자리: 지금 상대 팀에게 보이는 동그라미와 그 아래 글. 누르면 앨범·카메라·지우기를 고른다.
struct TeamPhotoField: View {
    @Binding var photo: UIImage?
    let faces: [UIImage?]
    var size: CGFloat = 40
    @Environment(\.vibe) private var vibe
    @Environment(\.openURL) private var openURL
    @State private var source: TeamPhotoFlow.Source?
    @State private var asksSettings = false

    var body: some View {
        Menu {
            Button(tr("앨범에서 고르기"), systemImage: "photo.on.rectangle") { source = .album }
            // 카메라가 없는 기기에서는 앨범만 보인다.
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button(tr("사진 찍기"), systemImage: "camera", action: openCamera)
            }
            if photo != nil {
                Button(tr("사진 지우기"), systemImage: "trash", role: .destructive) { withAnimation(.rState) { photo = nil } }
            }
        } label: {
            HStack(spacing: 10) {
                TeamAvatar(photo: photo, faces: faces, size: size)
                Text(photo == nil ? tr("팀 사진 추가") : tr("팀 사진 바꾸기")).font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(vibe == nil ? ReelBrand.accent : .white)
            .padding(.leading, 7)
            .padding(.trailing, 18)
            .frame(minHeight: size + 14)
            .contentShape(Capsule())
            .onboardingGlass(in: Capsule())
        }
        .fullScreenCover(item: $source) { source in
            TeamPhotoFlow(source: source) { chosen in
                withAnimation(.rState) { photo = chosen }
            }
        }
        .alert(tr("카메라를 쓸 수 없어요"), isPresented: $asksSettings) {
            Button(tr("설정 열기")) {
                if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
            }
            Button(tr("취소"), role: .cancel) {}
        } message: {
            Text(tr("설정에서 카메라를 켜면 팀 사진을 찍을 수 있어요."))
        }
    }

    private func openCamera() {
        if [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .video)) { asksSettings = true } else { source = .camera }
    }
}

// MARK: - 고르고 맞추기

/// 앨범이나 카메라에서 사진을 고르고 동그라미에 맞추는 창. 두 단계가 한 창 안에서 바뀐다:
/// 고르는 창을 닫고 맞추는 창을 새로 띄우면, 앞 창이 닫히는 사이라 뒤 창이 안 뜰 때가 있다.
struct TeamPhotoFlow: View {
    enum Source: String, Identifiable {
        case album, camera
        var id: String { rawValue }
    }

    let source: Source
    let onDone: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picked: PhotosPickerItem?
    /// 고른 사진. 있으면 맞추는 단계다.
    @State private var photo: UIImage?
    @State private var loadFailed = false
    @State private var crop = PhotoCrop.Handle()

    var body: some View {
        Group {
            if source == .camera, photo == nil {
                ChatCamera { image in
                    guard let image else { return dismiss() }
                    Task { photo = await image.fittedForChat() }
                }
                .ignoresSafeArea()
            } else {
                NavigationStack {
                    Group { if let photo { adjust(photo) } else { album } }
                        .navigationBarTitleDisplayMode(.inline)
                }
            }
        }
        .animation(.rState, value: photo == nil)
    }

    private var album: some View {
        PhotosPicker(selection: $picked, matching: .images) { EmptyView() }
            .photosPickerStyle(.inline)
            .photosPickerDisabledCapabilities(.selectionActions)
            .ignoresSafeArea(edges: .bottom)
            // 아이클라우드에 있는 사진은 내려받는 데 시간이 걸린다.
            .overlay { if picked != nil { ProgressView().controlSize(.large) } }
            .disabled(picked != nil)
            .navigationTitle(tr("사진 고르기"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("취소")) { dismiss() } }
            }
            .task(id: picked) { await load() }
            .alert(tr("사진을 불러오지 못했어요"), isPresented: $loadFailed) {
                Button(tr("확인"), role: .cancel) {}
            } message: {
                Text(tr("다른 사진을 골라 주세요."))
            }
    }

    private func adjust(_ photo: UIImage) -> some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height) - 32
            let hole = CGRect(x: (proxy.size.width - side) / 2, y: (proxy.size.height - side) / 2, width: side, height: side)
            PhotoCrop(photo: photo, side: side, handle: crop)
                .overlay {
                    // 동그라미 바깥은 어둡게 덮어서 잘려 나갈 곳을 보여 준다.
                    Path { path in
                        path.addRect(CGRect(origin: .zero, size: proxy.size))
                        path.addEllipse(in: hole)
                    }
                    .fill(.black.opacity(0.62), style: FillStyle(eoFill: true))
                    .allowsHitTesting(false)
                    // 사진이 어두우면 덮은 곳과 구별되지 않아서 테두리도 그린다.
                    Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1).frame(width: side, height: side).allowsHitTesting(false)
                }
        }
        .background(.black)
        .ignoresSafeArea()
        .overlay(alignment: .bottom) {
            Text(tr("움직이거나 확대해서 맞춰 보세요."))
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
                .allowsHitTesting(false)
        }
        .navigationTitle(tr("팀 사진"))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(source == .camera ? tr("다시 찍기") : tr("다시 고르기")) { self.photo = nil }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(tr("완료")) {
                    guard let cropped = crop.view?.cropped() else { return }
                    Haptic.light()
                    onDone(cropped)
                    dismiss()
                }
            }
        }
        .modifier(DarkBar())
        .environment(\.colorScheme, .dark)
        .transition(.opacity)
    }

    private func load() async {
        guard let picked else { return }
        let data = try? await picked.loadTransferable(type: Data.self)
        guard !Task.isCancelled else { return }
        if let image = data.flatMap(UIImage.init(data:)) {
            photo = await image.fittedForChat()
        } else {
            loadFailed = true
        }
        self.picked = nil
    }
}

/// 검은 바탕 위의 위쪽 막대. iOS 17·18은 막대의 바탕이 보일 때만 막대의 글자색을 바꿔 주므로, 바탕도 검게 칠한다.
private struct DarkBar: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.toolbarColorScheme(.dark, for: .navigationBar)
        } else {
            content.toolbarColorScheme(.dark, for: .navigationBar)
                .toolbarBackground(.black, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
        }
    }
}

/// 사진을 한 손가락으로 움직이고 두 손가락으로 키우는 자리. 화면 한가운데의 지름 side인 동그라미가 늘 사진으로 차 있다.
private struct PhotoCrop: UIViewRepresentable {
    let photo: UIImage
    let side: CGFloat
    let handle: Handle

    /// "완료"를 눌렀을 때 잘라 낸 사진을 꺼내는 손잡이
    @MainActor
    final class Handle { weak var view: PhotoCropView? }

    func makeUIView(context: Context) -> PhotoCropView {
        let view = PhotoCropView(photo: photo)
        view.isAccessibilityElement = true
        view.accessibilityLabel = tr("고른 사진")
        view.accessibilityTraits = .image
        handle.view = view
        return view
    }

    func updateUIView(_ view: PhotoCropView, context: Context) { view.side = side }
}

private final class PhotoCropView: UIScrollView, UIScrollViewDelegate {
    var side: CGFloat = 0 { didSet { if side != oldValue { setNeedsLayout() } } }
    private let photo: UIImage
    private let picture: UIImageView
    private var fitted: (CGSize, CGFloat)?

    init(photo: UIImage) {
        self.photo = photo
        picture = UIImageView(image: photo)
        super.init(frame: .zero)
        delegate = self
        maximumZoomScale = 4
        alwaysBounceVertical = true
        alwaysBounceHorizontal = true
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        addSubview(picture)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 사진의 짧은 쪽이 동그라미에 꼭 맞는 크기로, 한가운데에서 시작한다. 여백(contentInset)은 동그라미에서 화면 끝까지라서 사진이 동그라미 안쪽으로 들어오지 않는다.
    override func layoutSubviews() {
        super.layoutSubviews()
        guard side > 0, bounds.width > 0, fitted.map({ $0 != (bounds.size, side) }) ?? true else { return }
        fitted = (bounds.size, side)
        zoomScale = 1
        let scale = side / min(photo.size.width, photo.size.height)
        picture.frame = CGRect(x: 0, y: 0, width: photo.size.width * scale, height: photo.size.height * scale)
        contentSize = picture.frame.size
        let across = (bounds.width - side) / 2, down = (bounds.height - side) / 2
        contentInset = UIEdgeInsets(top: down, left: across, bottom: down, right: across)
        contentOffset = CGPoint(x: (contentSize.width - bounds.width) / 2, y: (contentSize.height - bounds.height) / 2)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

    /// 동그라미를 둘러싼 네모를 1280픽셀로 다시 그린다. 원본에 담긴 찍은 곳 같은 정보는 따라가지 않는다.
    /// 카드에서는 이 사진 한 장이 화면을 가득 채우니, 작은 동그라미에 맞춘 크기로는 흐리게 보인다.
    func cropped() -> UIImage {
        let pixels: CGFloat = 1280
        // 두 손가락으로 오므리는 중에는 사진이 동그라미보다 작을 수 있다.
        if zoomScale < 1 { setZoomScale(1, animated: false) }
        let zoom = pixels / side
        // 튕기는 중에 눌러도 사진 바깥이 들어가지 않게 자리를 사진 안으로 맞춘다.
        let x = min(max(contentOffset.x + contentInset.left, 0), contentSize.width - side)
        let y = min(max(contentOffset.y + contentInset.top, 0), contentSize.height - side)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: pixels, height: pixels), format: format).image { _ in
            photo.draw(in: CGRect(x: -x * zoom, y: -y * zoom, width: contentSize.width * zoom, height: contentSize.height * zoom))
        }
    }
}

// MARK: - 나중에 고치기

extension View {
    /// 팀 이름은 열두 자까지만 받는다.
    func limitsTeamName(_ name: Binding<String>) -> some View {
        onChange(of: name.wrappedValue) { _, new in
            if new.count > TeamProfile.nameLimit { name.wrappedValue = String(new.prefix(TeamProfile.nameLimit)) }
        }
    }
}

/// 나중에 팀 사진과 이름을 고치는 시트. 팀 관리와 방 정보에서 열고, 두 사람 누구나 고칠 수 있다.
struct TeamEditSheet: View {
    let slot: TeamSlot
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.vibe) private var outer
    /// 이 창은 색을 스스로 입으므로(VibeSheet), 줄과 글자도 앞 화면이 아니라 이 창의 색을 따른다.
    private var vibe: Tone? { outer?.sheet }
    /// 시트를 열 때의 값. 이것과 견주어 고친 것만 보낸다.
    @State private var original: TeamProfile
    @State private var draft: TeamProfile
    @State private var isBusy = false
    @State private var warning: String?
    @FocusState private var isFocused: Bool

    init(slot: TeamSlot) {
        self.slot = slot
        _original = State(initialValue: slot.team ?? TeamProfile())
        _draft = State(initialValue: slot.team ?? TeamProfile())
    }

    private var isChanged: Bool { draft != original }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TeamPhotoField(photo: $draft.photo, faces: [store.me.photo, slot.inviter?.photo])
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
                Section {
                    HStack(spacing: 0) {
                        TextField(tr("팀 이름"), text: $draft.name)
                            .limitsTeamName($draft.name)
                            .focused($isFocused)
                            .submitLabel(.done)
                            .tint(vibe?.ink ?? ReelBrand.accent)
                        if !draft.name.isEmpty {
                            Button {
                                draft.name = ""
                                isFocused = true
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(Color.secondary.opacity(0.6))
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(tr("지우기"))
                            // 누르는 곳은 44로 두고 줄의 높이와 오른쪽 여백은 그대로 둔다.
                            .padding(.vertical, -12)
                            .padding(.trailing, -12)
                        }
                    }
                .listRowBackground(vibe?.row)
                } footer: {
                    Text(warning ?? tr("상대 팀에게 이렇게 보여요."))
                        .foregroundStyle(warning == nil ? Color.white.opacity(0.85) : vibe?.ink ?? ReelBrand.warning)
                }
            }
            .disabled(isBusy)
            .modifier(VibeList())
            .navigationTitle(tr("팀 프로필"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { VibeBarButton(tr("취소")) { dismiss() }.disabled(isBusy) }
                ToolbarItem(placement: .confirmationAction) {
                    if isBusy {
                        ProgressView()
                    } else {
                        VibeBarButton(tr("저장"), action: save).disabled(!isChanged || draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
        .announcesWarning(warning)
        .modifier(VibeSheet())
        // 절반 높이(.medium)에서는 맨 아래 설명이 잘린다. 설명까지 다 보이는 높이로 연다.
        .presentationDetents([.height(400), .large])
        // 고친 것이 있으면 쓸어내려서 잃지 않게 "취소"로만 닫는다.
        .interactiveDismissDisabled(isBusy || isChanged)
    }

    private func save() {
        guard !isBusy else { return }
        draft.name = draft.name.trimmingCharacters(in: .whitespaces)
        isFocused = false
        isBusy = true
        warning = nil
        let edit = TeamEdit(from: original, to: draft)
        Task {
            do {
                try await store.meet.updateTeam(edit, team: slot.id.uuidString)
                store.updateTeam(id: slot.id, edit)
                Haptic.success()
                dismiss()
            } catch {
                isBusy = false
                Haptic.warning()
                warning = error.meetMessage(tr("저장하지 못했어요. 연결을 확인하고 다시 눌러 주세요."))
            }
        }
    }
}
