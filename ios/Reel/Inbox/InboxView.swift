import SwiftUI

// S3-E 알림함 목록·상세. 이동은 통합자가 onSelect 훅으로
// 붙인다(destinationKind/destinationId만 전달; 공통
// 내비게이션은 이 패키지에서 수정하지 않는다).
struct InboxView: View {
    @State private var store: InboxStore
    let onSelect: (InboxEvent) -> Void

    init(service: InboxService,
         onSelect: @escaping (InboxEvent) -> Void = { _ in }) {
        _store = State(initialValue: InboxStore(service: service))
        self.onSelect = onSelect
    }

    var body: some View {
        Group {
            if store.isLoading && store.events.isEmpty {
                ProgressView()
            } else if store.loadFailed && store.events.isEmpty {
                ContentUnavailableView(
                    "알림을 불러오지 못했어요",
                    systemImage: "bell.slash",
                    description: Text("잠시 뒤 다시 시도해 주세요."))
            } else if store.events.isEmpty {
                ContentUnavailableView(
                    "아직 알림이 없어요", systemImage: "bell")
            } else {
                List(store.events) { event in
                    Button {
                        Task { await store.markRead(event) }
                        onSelect(event)
                    } label: {
                        InboxRow(event: event)
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.plain)
                .refreshable { await store.load() }
            }
        }
        .navigationTitle("알림")
        .task { await store.load() }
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
