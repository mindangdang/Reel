import SwiftUI

// 일상 공유 답변 사진 한 장. 질문 당사자에게만 서버가
// 바이트를 주며, 취소된 뒤에는 자리표시만 남는다.
// Meeting 화면(S3-A) 연결 훅: 답변 DTO의 mediaRef(UUID 문자열)와
// applicationId·questionId로 AnswerMediaKey를 만들어 이 뷰를
// 답변 말풍선 안에 넣고, 답변 삭제·차단 시 store.invalidate를
// 호출한다. 자세한 계약은 핸드오프 문서 참조.
struct AnswerMediaView: View {
    let key: AnswerMediaKey
    @State private var store: AnswerMediaStore

    init(key: AnswerMediaKey, service: AnswerMediaService,
         cache: AnswerMediaCache = AnswerMediaCache()) {
        self.key = key
        _store = State(initialValue: AnswerMediaStore(
            service: service, cache: cache))
    }

    var body: some View {
        Group {
            switch store.phase {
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
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .task(id: key) { await store.load(key) }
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
