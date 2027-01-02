import SwiftUI

// S3-E 알림함 목록·상세. 이동은 통합자가 onSelect 훅으로
// 붙인다(destinationKind/destinationId만 전달; 공통
// 내비게이션은 이 패키지에서 수정하지 않는다).
struct InboxView: View {
    @State private var store: InboxStore
    /// 위쪽 제목. 다른 화면에 넣어 쓸 때는 그 화면의 제목을 넘긴다(안쪽 제목이 바깥 것을 덮는다).
    var title = tr("알림")
    /// 비어 있을 때 여기에 무엇이 모이는지
    var note = tr("친구가 초대에 답하거나 다른 팀이 신청하면 여기에 모여요.")
    let onSelect: (InboxEvent) -> Void
    /// Fired after the server confirms a read, so the home
    /// unread badge can mirror it immediately.
    let onMarkRead: (InboxEvent) -> Void
    @Environment(\.scenePhase) private var scenePhase

    init(service: InboxService, title: String = tr("알림"), note: String? = nil,
         onSelect: @escaping (InboxEvent) -> Void = { _ in },
         onMarkRead: @escaping (InboxEvent) -> Void = { _ in }) {
        _store = State(initialValue: InboxStore(service: service))
        self.title = title
        if let note { self.note = note }
        self.onSelect = onSelect
        self.onMarkRead = onMarkRead
    }

    var body: some View {
        Group {
            if store.isLoading && store.events.isEmpty {
                ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("foundation-inbox-loading")
            } else if store.loadFailed && store.events.isEmpty {
                ServerNotice {
                    Label("알림을 불러오지 못했어요",
                          systemImage: "bell.slash")
                } description: {
                    Text("연결을 확인하고 다시 시도해 주세요.")
                } actions: {
                    Button("다시 시도") {
                        Task { await store.load() }
                    }
                    .buttonStyle(ServerPill())
                    .accessibilityIdentifier("foundation-inbox-retry")
                }
            } else if store.events.isEmpty {
                VibeEmpty(word: poster("조용해요"), title: "아직 알림이 없어요", detail: note)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("foundation-inbox-empty")
            } else {
                List {
                    if store.loadFailed || store.markReadFailed {
                        HStack(spacing: 8) {
                            Text(store.loadFailed
                                 ? "새 알림을 불러오지 못했어요."
                                 : "읽음 표시를 저장하지 못했어요.")
                                .font(.footnote)
                                .foregroundStyle(.vibeSoft)
                            Spacer()
                            Button("다시 시도") {
                                Task {
                                    if store.markReadFailed,
                                       !store.loadFailed {
                                        await store.retryMarkRead(onConfirmed: onMarkRead)
                                    } else {
                                        await store.load()
                                    }
                                }
                            }
                            .font(.footnote.weight(.semibold))
                            .accessibilityIdentifier("foundation-inbox-retry")
                        }
                        .listRowBackground(Color.clear)
                    }
                    ForEach(store.events) { event in
                        Button {
                            Task {
                                if await store.markRead(event) {
                                    onMarkRead(event)
                                }
                            }
                            onSelect(event)
                        } label: {
                            InboxRow(event: event)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier(
                            "foundation-inbox-row-" + event.destinationKind.rawValue)
                        .listRowBackground(Color.clear)
                        .listRowSeparatorTint(.white.opacity(0.16))
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .refreshable { await store.load() }
            }
        }
        .navigationTitle(title)
        .task { await store.load() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await store.load() }
            }
        }
    }
}

private struct InboxRow: View {
    let event: InboxEvent

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: event.symbol)
                .frame(width: 28, height: 28)
                .foregroundStyle(event.isRead ? .secondary : .primary)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title)
                    .font(.body)
                    .fontWeight(event.isRead ? .regular : .semibold)
                    .foregroundStyle(.primary)
                Text(event.createdAt,
                     format: .dateTime.month().day().hour().minute())
                    .font(.footnote)
                    .foregroundStyle(.vibeSoft)
            }
            Spacer()
            if !event.isRead {
                Circle()
                    .fill(.vibeInk)
                    .frame(width: 8, height: 8)
                    .accessibilityLabel("읽지 않음")
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
