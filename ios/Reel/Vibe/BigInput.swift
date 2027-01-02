import SwiftUI
import Vision

/// 사진 칸. 확정 화면의 사진과 같은 모양이다. 칸이 좁거나 낮아져도 얼굴이 칸 안에 남는다. 사진이 없으면 웃는 얼굴이 자리를 지킨다.
struct VibePhoto: View {
    let image: UIImage?
    /// 사진에서 얼굴이 있는 자리. 비우면 사진에서 찾는다.
    var face: CGPoint?
    /// 칸 너비보다 사진을 얼마나 크게 둘지. 1보다 크면 옆으로 옮길 자리가 생긴다.
    var zoom: CGFloat = 1
    var corner = VibePageMetrics.corner
    /// 아래쪽에서 단추 같은 것에 덮이는 높이. 얼굴을 덮이지 않는 쪽에 맞춘다.
    var covered: CGFloat = 0
    @Environment(\.vibe) private var vibe
    @State private var found: CGPoint?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        ZStack {
            (vibe ?? .blue).well
            if let image {
                GeometryReader { proxy in
                    let at = face ?? found ?? FaceSpot.known(in: image) ?? CGPoint(x: 0.5, y: 0.4), room = proxy.size
                    let scale = max(room.width * zoom / image.size.width, room.height / image.size.height)
                    let width = image.size.width * scale, height = image.size.height * scale
                    Image(uiImage: image)
                        .resizable()
                        .frame(width: width, height: height)
                        .offset(x: min(0, max(room.width - width, room.width / 2 - width * at.x)), y: min(0, max(room.height - height, (room.height - covered) * 0.45 - height * at.y)))
                }
                .allowsHitTesting(false)
            } else {
                FaceMark()
                    .stroke(vibe?.ink ?? .white, style: StrokeStyle(lineWidth: 13, lineCap: .round, lineJoin: .round))
                    .frame(maxWidth: 110, maxHeight: 110)
                    .padding(20)
            }
        }
        .clipShape(shape)
        .contentShape(shape)
        .accessibilityHidden(true)
        .task(id: image.map(ObjectIdentifier.init)) {
            guard face == nil, let image else { return }
            let spot = await FaceSpot.find(in: image)
            if !Task.isCancelled, spot != found { found = spot }
        }
    }
}

/// 사진에서 가장 큰 얼굴의 가운데. 사진 밖으로 아무것도 보내지 않고 기기 안에서만 찾는다.
@MainActor
private enum FaceSpot {
    private static let spots = NSCache<UIImage, NSValue>()
    /// 얼굴 찾기는 한 번에 하나씩, 앱의 다른 일과 떨어진 줄에서 한다. 여러 장을 한꺼번에 찾게 했더니 서로를 기다리다가
    /// 앱의 다른 기다리는 일(신청 보내기 등)까지 모두 멈췄다(2026-12-31 시뮬레이터에서 확인).
    private static let line = DispatchQueue(label: "reel.face-spot", qos: .userInitiated)

    /// 이미 찾아 둔 자리. 같은 사진이 다시 나올 때 사진이 옮겨 가 보이지 않게 처음부터 쓴다.
    static func known(in image: UIImage) -> CGPoint? {
        spots.object(forKey: image).flatMap { $0.cgPointValue.x < 0 ? nil : $0.cgPointValue }
    }

    static func find(in image: UIImage) async -> CGPoint? {
        if spots.object(forKey: image) != nil { return known(in: image) }
        guard let small = await image.byPreparingThumbnail(ofSize: CGSize(width: 480, height: 480 * image.size.height / max(image.size.width, 1)))?.cgImage else { return nil }
        // 줄을 서는 사이 다른 칸이 같은 사진을 찾아 두었을 수 있다.
        if spots.object(forKey: image) != nil { return known(in: image) }
        let spot = await withCheckedContinuation { done in line.async { done.resume(returning: look(at: small)) } }
        spots.setObject(NSValue(cgPoint: spot ?? CGPoint(x: -1, y: -1)), forKey: image)
        return spot
    }

    nonisolated private static func look(at small: CGImage) -> CGPoint? {
        // 옆얼굴도 찾는 새 기능을 먼저 쓰고, 안 되면 정면만 찾는 옛 기능을 쓴다.
        let request = VNDetectFaceRectanglesRequest()
        #if targetEnvironment(simulator)
        // 시뮬레이터에는 이 기능이 쓰는 칩이 없어서 CPU로 돌린다.
        if #available(iOS 17.0, *), let stages = try? request.supportedComputeStageDevices {
            for (stage, devices) in stages {
                if let cpu = devices.first(where: { if case .cpu = $0 { true } else { false } }) { request.setComputeDevice(cpu, for: stage) }
            }
        }
        #endif
        try? VNImageRequestHandler(cgImage: small).perform([request])
        if let box = request.results?.map(\.boundingBox).max(by: { $0.width < $1.width }) { return CGPoint(x: box.midX, y: 1 - box.midY) }
        let picture = CIImage(cgImage: small)
        let finder = CIDetector(ofType: CIDetectorTypeFace, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        guard let box = finder?.features(in: picture).map(\.bounds).max(by: { $0.width < $1.width }) else { return nil }
        return CGPoint(x: box.midX / picture.extent.width, y: 1 - box.midY / picture.extent.height)
    }
}

/// 적는 글자가 칸을 꽉 채우는 큰 글자로 보이는 입력칸. 진짜 입력칸은 보이지 않게 뒤에 있고, 커서는 마지막 글자 뒤에서 깜빡인다.
struct BigInput: View {
    @Binding var text: String
    let placeholder: String
    /// 화면 읽기가 읽는 이름. 없으면 빈칸에 보이는 말이다.
    var label: String?
    let limit: Int
    var isFocused: FocusState<Bool>.Binding
    @Environment(\.vibe) private var vibe
    @Environment(\.accessibilityReduceMotion) private var calm

    private var cells: [String] { (text.isEmpty ? placeholder : text).map(String.init) }
    /// 다섯 글자까지는 한 줄이고, 더 길면 한 줄에 네 글자, 아주 길면 여섯 글자다. 띄어 쓴 말은 낱말에서 줄을 나누고,
    /// 그러지 못하면 끝 글자 하나만 다음 줄에 남지 않게 줄마다 고르게 나눈다.
    private var rows: [[String]] { Self.split(cells) }

    private static func split(_ cells: [String]) -> [[String]] {
        guard cells.count > 5 else { return [cells] }
        let most = cells.count > 8 ? 6 : 4
        if let words = pack(cells, most: most) { return words }
        let count = max(1, Int((Double(cells.count) / Double(most)).rounded(.up)))
        var at = 0
        return (0..<count).map { row in
            let size = cells.count / count + (row < cells.count % count ? 1 : 0)
            defer { at += size }
            return Array(cells[at..<at + size])
        }
    }

    /// 낱말을 쪼개지 않고 담은 줄들. 띄어쓰기가 없거나, 한 줄에 못 들어가는 낱말이나 혼자 남는 글자가 있으면 nil이다.
    private static func pack(_ cells: [String], most: Int) -> [[String]]? {
        var words = cells.split(separator: " ").map(Array.init)
        guard words.count > 1, words.allSatisfy({ $0.count <= most }) else { return nil }
        // 낱말을 치기 전에 띄어 둔 자리도 커서가 움직여 보이게 남긴다.
        if cells.last == " " { words[words.count - 1].append(" ") }
        var rows: [[String]] = []
        for word in words {
            if let last = rows.last, last.count + 1 + word.count <= most { rows[rows.count - 1] = last + [" "] + word } else { rows.append(word) }
        }
        return rows.contains { $0.count == 1 } ? cells.count <= 7 ? [cells] : nil : rows
    }

    var body: some View {
        ZStack {
            TextField("", text: $text)
                .accessibilityLabel(label ?? placeholder)
                .focused(isFocused)
                .modifier(Unseen())
                .onChange(of: text) { _, new in if new.count > limit { text = String(new.prefix(limit)) } }
            GeometryReader { proxy in
                let gap = VibePageMetrics.gap, height = Self.lineHeight(rows, in: proxy.size)
                VStack(spacing: gap) {
                    ForEach(rows.indices, id: \.self) { row in
                        HStack(spacing: gap) {
                            if row == 0, text.isEmpty { caret }
                            Letters(word: rows[row].joined(), axis: .horizontal, isLive: true)
                                .opacity(text.isEmpty ? 0.32 : 1)
                            if row == rows.count - 1, !text.isEmpty { caret }
                        }
                        .frame(height: max(20, height))
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .animation(.smooth(duration: 0.42), value: cells.count)
            .animation(.smooth(duration: 0.3), value: text.isEmpty)
            .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .onTapGesture { isFocused.wrappedValue = true }
        .rise(0.4)
    }

    /// 적은 글자 하나하나가 놓이는 자리(띄어쓰기는 뺀다). 다른 데서 온 글자가 이 칸으로 이어질 때 쓴다(TeamBirth). 아래 body의 배치와 같아야 한다.
    static func frames(of text: String, in size: CGSize) -> [CGRect] {
        let rows = split(text.map(String.init)), gap = VibePageMetrics.gap, height = max(20, lineHeight(rows, in: size))
        var y = (size.height - height * CGFloat(rows.count) - gap * CGFloat(rows.count - 1)) / 2
        return rows.enumerated().flatMap { index, row in
            defer { y += height + gap }
            let room = CGSize(width: size.width - (index == rows.count - 1 ? caretWidth + gap : 0), height: height)
            return Letters.frames(count: row.count, weights: row.map { Glyph.width($0) }, axis: .horizontal, size: room, gap: 7)
                .enumerated().filter { row[$0.offset] != " " }.map { $0.element.offsetBy(dx: 0, dy: y) }
        }
    }

    /// 글자는 너비의 1.8배까지만 늘어난다. 그보다 길면 이름이 한눈에 읽히지 않는다.
    private static func lineHeight(_ rows: [[String]], in size: CGSize) -> CGFloat {
        let gap = VibePageMetrics.gap, cell = size.width / CGFloat(rows.map(\.count).max() ?? 1)
        return min((size.height + gap) / CGFloat(rows.count) - gap, cell * 1.8, 330)
    }
    private static let caretWidth: CGFloat = 5

    private var caret: some View {
        PhaseAnimator([1.0, 0.0]) { on in
            Capsule().fill(vibe?.ink ?? .white).frame(width: Self.caretWidth).padding(.vertical, 6).opacity(calm ? 1 : on)
        } animation: { _ in .easeInOut(duration: 0.55) }
        .opacity(isFocused.wrappedValue ? 1 : 0)
    }
}

/// 큰 글자 뒤에 숨은 진짜 입력칸. 자판과 자동 완성, 화면 읽기는 이것이 맡는다.
struct Unseen: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.system(size: 16)).foregroundStyle(.clear).tint(.clear).frame(height: 44).allowsHitTesting(false)
    }
}

/// 숫자 칸들. 적은 숫자는 또렷하고, 남은 자리는 옅다. 지금 적을 칸은 조금 넓어져서 어디까지 적었는지 보인다.
struct BigDigits: View {
    /// 줄마다의 (글자, 적었는지)
    let rows: [[(text: String, isOn: Bool)]]
    /// 지금 적을 칸 (앞에서부터 센 순서). 다 적었으면 nil.
    var next: Int?
    @Environment(\.vibe) private var vibe
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        VStack(spacing: VibePageMetrics.gap) {
            ForEach(rows.indices, id: \.self) { row in
                let first = rows[..<row].reduce(0) { $0 + $1.count }
                GeometryReader { proxy in
                    let weights = rows[row].indices.map { first + $0 == next ? CGFloat(1.45) : 1 }
                    let frames = Letters.frames(count: rows[row].count, weights: weights, axis: .horizontal, size: proxy.size, gap: VibePageMetrics.gap)
                    ZStack(alignment: .topLeading) {
                        ForEach(rows[row].indices, id: \.self) { i in
                            digit(rows[row][i], isNext: first + i == next)
                                .frame(width: frames[i].width, height: frames[i].height)
                                .offset(x: frames[i].minX)
                        }
                    }
                }
                .rise(rows.count == 1 ? 0.4 : 0.2 + 0.6 * Double(row) / Double(rows.count - 1))
            }
        }
        .foregroundStyle(vibe?.ink ?? .primary)
        .animation(.smooth(duration: 0.42), value: next)
        .accessibilityHidden(true)
    }

    private func digit(_ cell: (text: String, isOn: Bool), isNext: Bool) -> some View {
        ZStack {
            if cell.isOn {
                BigLetter(text: cell.text)
                    .id(cell.text)
                    .transition(.asymmetric(insertion: calm ? .opacity : .opacity.combined(with: .offset(y: 26)), removal: .opacity))
            } else {
                BigLetter(text: cell.text).opacity(isNext ? 0.46 : 0.26).transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.34), value: cell.isOn)
        .animation(.smooth(duration: 0.34), value: cell.text)
    }
}
