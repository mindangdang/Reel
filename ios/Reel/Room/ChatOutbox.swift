import PhotosUI
import SwiftUI

// 방에 말을 보내는 일 (2026-12-22).
// 글·사진·음성은 누르는 순간 대화에 놓이고, 뒤에서 차례대로 올라간다. 못 올라가면 그 자리에 "보내지 못했어요"가 남아 다시 보내거나 지울 수 있다.
// 방 화면이 아니라 AppStore가 방마다 하나씩 들고 있는다(AppStore.outbox): 화면에 두었더니 보내는 사이 홈에서 다른 팀을 열면
// 상대에게는 갔는데 내 대화에는 영영 보이지 않았고, 적던 글과 보내지 못한 사진도 홈에 다녀오면 말없이 사라졌다(독립 리뷰).

/// 보내는 중이거나 보내지 못한 말 하나. 다 보내면 방의 말로 바뀐다.
struct OutgoingMessage: Identifiable {
    enum Content {
        case text(String)
        /// 앨범에서 고른, 아직 불러오지 않은 사진(아이클라우드에 있으면 내려받는다)
        case picked(PhotosPickerItem)
        case attachment(RoomAttachment)
    }

    let id = UUID().uuidString
    var date = Date.now
    var content: Content
    /// 누를 때 대화의 마지막이던 말의 id. 이 줄은 늘 그 말 바로 아래에 있다. 대화가 비어 있었으면 nil.
    var after: String?
    /// 보내는 데 오래 걸린다.
    var isSlow = false
    var hasFailed = false

    var isText: Bool { if case .text = content { true } else { false } }
    /// 대화에 보일 모습. 아직 불러오지 않은 사진은 글도 사진도 비어 있다.
    var message: RoomMessage {
        switch content {
        case .text(let text): RoomMessage(id: id, sender: MeetRoom.me, text: text, date: date)
        case .picked: RoomMessage(id: id, sender: MeetRoom.me, text: "", date: date)
        case .attachment(let attachment): RoomMessage(id: id, sender: MeetRoom.me, text: "", date: date, attachment: attachment)
        }
    }
}

/// 방 하나의 보내기함: 적던 글과, 아직 방의 말이 되지 않은 것들.
@MainActor
@Observable
final class ChatOutbox {
    let draft = ChatDraft()
    private(set) var items: [OutgoingMessage] = []
    /// 다 보낸 말의 id → 보내는 동안 쓰던 id. 다 보냈을 때 그 줄을 새로 그리지 않고 이어 쓰려고 적어 둔다.
    private(set) var rowIDs: [String: String] = [:]
    /// 보내기를 누른 횟수. 누를 때마다 대화를 끝으로 내린다.
    private(set) var posts = 0

    private let room: String
    @ObservationIgnored private weak var store: AppStore?
    /// 지금 불러오는 사진
    @ObservationIgnored private var loading: String?
    /// 지금 올리는 것(글이면 참). 글은 글끼리, 사진·음성은 그것끼리 차례를 지킨다: 큰 사진이 올라가는 동안에도 글은 바로 간다.
    @ObservationIgnored private var sending: [Bool: (id: String, work: Task<Void, Never>)] = [:]

    init(room: String, store: AppStore) {
        self.room = room
        self.store = store
    }

    // MARK: 누른 것

    func post(_ contents: [OutgoingMessage.Content]) {
        let last = lastMessage
        add(contents.map { OutgoingMessage(content: $0, after: last) })
    }

    /// 보내지 못한 것을 다시 보낸다. 지금 보내는 것이니 대화의 끝으로 옮긴다.
    func retry(_ id: String) {
        guard var item = items.first(where: { $0.id == id && $0.hasFailed }) else { return }
        item.date = .now
        item.after = lastMessage
        item.isSlow = false
        item.hasFailed = false
        add([item])
    }

    /// 보내지 않기로 한다. 올리는 중이었으면 멈춘다(이미 상대에게 간 뒤였으면 대화에 그대로 붙는다).
    func remove(_ id: String) {
        withAnimation(.smooth(duration: 0.2)) { items.removeAll { $0.id == id } }
        sending.values.first { $0.id == id }?.work.cancel()
        if loading == id { loading = nil }
        run()
    }

    /// 방에서 나가거나 로그아웃한다: 올리던 것을 멈추고, 줄 서 있던 것도 보내지 않는다. 나가지 못하고 방에 남으면 그 자리에서 다시 보낼 수 있다.
    func stop() {
        for item in items { fail(item.id) }
        for (_, work) in sending.values { work.cancel() }
    }

    private func add(_ fresh: [OutgoingMessage]) {
        let ids = Set(fresh.map(\.id))
        withAnimation(.smooth(duration: 0.3)) {
            items.removeAll { ids.contains($0.id) }
            items += fresh
        }
        posts += 1
        run()
        Task {
            try? await Task.sleep(for: .milliseconds(800))
            withAnimation(.smooth(duration: 0.2)) {
                for index in items.indices where ids.contains(items[index].id) { items[index].isSlow = true }
            }
        }
    }

    // MARK: 보내기

    private var lastMessage: String? { store?.room(room)?.messages.last?.id }

    private func run() {
        guard !items.isEmpty else { return }
        // 방에서 나갔거나 방이 닫혔으면 더 보내지 않는다.
        guard let here = store?.room(room), here.closed == nil else {
            for item in items { fail(item.id) }
            return
        }
        loadNext()
        sendNext(isText: true)
        sendNext(isText: false)
    }

    /// 고른 사진을 고른 차례대로 한 장씩 불러온다. 한꺼번에 불러오면 큰 원본 여러 장을 함께 들고 있게 된다.
    private func loadNext() {
        guard loading == nil else { return }
        for item in items where !item.hasFailed {
            guard case .picked(let picked) = item.content else { continue }
            loading = item.id
            Task {
                let data = try? await picked.loadTransferable(type: Data.self)
                let photo = await data.flatMap(UIImage.init(data:))?.fittedForChat()
                // 기다리는 사이에 지웠으면 그 자리를 이미 다음 사진이 쓰고 있다.
                if loading == item.id { loading = nil }
                if let photo, let index = items.firstIndex(where: { $0.id == item.id }) {
                    items[index].content = .attachment(.photo(photo))
                } else {
                    fail(item.id)
                }
                run()
            }
            return
        }
    }

    /// 차례가 된 것 하나를 올린다. 아직 불러오는 사진이면 다 불러온 뒤에 다시 온다.
    private func sendNext(isText: Bool) {
        guard sending[isText] == nil, let store, let next = items.first(where: { $0.isText == isText && !$0.hasFailed }) else { return }
        if case .picked = next.content { return }
        sending[isText] = (next.id, Task {
            do {
                let message = switch next.content {
                case .attachment(let attachment): try await store.meet.send(attachment, id: next.id, room: room)
                case .text(let text): try await store.meet.send(text, id: next.id, room: room)
                case .picked: throw OnboardingFailure.failed
                }
                settle(next.id, as: message)
            } catch {
                fail(next.id)
            }
            sending[isText] = nil
            run()
        })
    }

    /// 다 보냈다: 서 있던 자리 그대로 방의 말이 된다.
    private func settle(_ id: String, as message: RoomMessage) {
        rowIDs[message.id] = id
        let position = items.firstIndex { $0.id == id }
        // 올리는 사이에 지웠지만 이미 상대에게 간 뒤였으면 대화의 끝에 붙인다.
        let after = position.map { items[$0].after } ?? lastMessage
        store?.updateRoom(room) { room in
            guard !room.messages.contains(where: { $0.id == message.id }) else { return }
            let above = room.messages.firstIndex { $0.id == after }
            room.messages.insert(message, at: above.map { $0 + 1 } ?? (after == nil ? 0 : room.messages.count))
        }
        guard let position else { return }
        // 같은 말 아래에 뒤이어 놓인 것들은 이제 이 말 아래에 선다(차례가 바뀌지 않게).
        for index in items.indices where index > position && items[index].after == after { items[index].after = message.id }
        items.remove(at: position)
    }

    private func fail(_ id: String) {
        guard let index = items.firstIndex(where: { $0.id == id && !$0.hasFailed }) else { return }
        withAnimation(.smooth(duration: 0.2)) { items[index].hasFailed = true }
    }
}
