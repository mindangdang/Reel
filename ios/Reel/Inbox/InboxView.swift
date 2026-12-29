import SwiftUI

// S3-E 알림함 목록·상세. 이동은 통합자가 onSelect 훅으로
// 붙인다(destinationKind/destinationId만 전달; 공통
// 내비게이션은 이 패키지에서 수정하지 않는다).
struct InboxView: View {
    @State private var store: InboxStore
    let onSelect: (InboxEvent) -> Void
    /// Fired after the server confirms a read, so the home
    /// unread badge can mirror it immediately.
    let onMarkRead: (InboxEvent) -> Void
    @Environment(\.scenePhase) private var scenePhase

    init(service: InboxService,
         onSelect: @escaping (InboxEvent) -> Void = { _ in },
         onMarkRead: @escaping (InboxEvent) -> Void = { _ in }) {
        _store = State(initialValue: InboxStore(service: service))
        self.onSelect = onSelect
        self.onMarkRead = onMarkRead
    }

    var body: some View {
        Group {
            if store.isLoading && store.events.isEmpty {
                ProgressView()
                    .accessibilityIdentifier("foundation-inbox-loading")
            } else if store.loadFailed && store.events.isEmpty {
                ContentUnavailableView {
                    Label("알림을 불러오지 못했어요",
                          systemImage: "bell.slash")
                } description: {
                    Text("연결을 확인하고 다시 시도해 주세요.")
                } actions: {
                    Button("다시 시도") {
                        Task { await store.load() }
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("foundation-inbox-retry")
                }
            } else if store.events.isEmpty {
                ContentUnavailableView(
                    "아직 알림이 없어요", systemImage: "bell")
                    .accessibilityIdentifier("foundation-inbox-empty")
            } else {
                List {
                    if store.loadFailed || store.markReadFailed {
                        HStack(spacing: 8) {
                            Text(store.loadFailed
                                 ? "새 알림을 불러오지 못했어요."
                                 : "읽음 표시를 저장하지 못했어요.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("다시 시도") {
                                Task {
                                    if store.markReadFailed,
                                       !store.loadFailed {
                                        await store.retryMarkRead()
                                    } else {
                                        await store.load()
                                    }
                                }
                            }
                            .font(.footnote.weight(.semibold))
                            .accessibilityIdentifier("foundation-inbox-retry")
                        }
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
                    }
                }
                .listStyle(.plain)
                .refreshable { await store.load() }
            }
        }
        .navigationTitle("알림")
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
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !event.isRead {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 8, height: 8)
                    .accessibilityLabel("읽지 않음")
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
