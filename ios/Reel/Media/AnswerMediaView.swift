import SwiftUI

// 화면 진입과 관계 갱신 때마다 현재 권한으로 사진을 요청한다.
struct AnswerMediaView: View {
    private struct LoadID: Equatable {
        let key: AnswerMediaKey
        let revision: Int
    }

    let key: AnswerMediaKey
    @State private var store: AnswerMediaStore
    @Environment(\.scenePhase) private var scenePhase

    init(key: AnswerMediaKey, service: AnswerMediaService,
         cache: AnswerMediaCache? = nil) {
        self.key = key
        _store = State(initialValue: AnswerMediaStore(
            service: service, cache: cache))
    }

    var body: some View {
        Group {
            switch store.currentKey == key ? store.phase : .idle {
            case .loaded:
                if let data = store.data, let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    placeholder(symbol: "photo")
                }
            case .loading, .idle:
                placeholder(symbol: "photo")
                    .overlay { ProgressView() }
            case .unavailable:
                placeholder(symbol: "photo.slash")
            }
        }
        .frame(maxWidth: 240)
        .aspectRatio(4 / 3, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .task(id: LoadID(key: key, revision: store.refreshRevision)) {
            await store.load(key)
        }
        .onChange(of: scenePhase) { _, phase in
            // Do not rely on a parent list refresh: returning to
            // the foreground evicts displayed bytes and re-runs
            // the load task for a fresh authorization check.
            if phase == .active { store.revalidateOnForeground() }
        }
        .onDisappear { store.disappear() }
        .accessibilityLabel(
            store.phase == .unavailable ? "볼 수 없는 사진" : "일상 공유 사진")
    }

    private func placeholder(symbol: String) -> some View {
        ZStack {
            Color.secondary.opacity(0.12)
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
        }
    }
}
