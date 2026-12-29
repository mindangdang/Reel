import SwiftUI

// 알림함 (2026-12-22 사용자 요청). 홈 "내 팀" 위 오른쪽 종 단추로 연다.
// 받은 초대, 수락, 팀이 생김, 초대·팀이 끝남, 후보 도착, 매칭, 뭐 할지 정해짐이 날짜별로 모인다.
// 누르면 그 일이 있었던 팀 자리로 들어간다. 보고 나오면 모두 읽음이 된다. 서버가 정본이다(MeetService.notices).

/// 알림 하나
struct ReelNotice: Identifiable, Equatable {
    enum Kind: String {
        case invited, accepted, teamMade, inviteEnded, sentExpired, teamEnded, candidates, matched, activityChosen
    }

    let id: String
    var kind: Kind
    /// 상대 이름(사람이 한 일일 때)
    var name = ""
    var date: Date
    var isRead = false
    /// 이 알림이 가리키는 앱 안의 팀 자리. 모르면 nil이고, 그 줄은 눌러도 들어가지 않는다.
    var slot: UUID?
    var photo: UIImage?
    /// 서버가 알려 주는 팀 id나 초대 토큰. 앱이 자리와 이을 때 쓴다.
    var target: String?

    var text: String {
        switch kind {
        case .invited: tr("\(name) 님이 팀원으로 초대했어요")
        case .accepted: tr("\(name) 님이 초대를 수락했어요")
        case .teamMade: tr("\(name) 님과 팀이 됐어요")
        case .inviteEnded: tr("\(name) 님의 초대가 끝났어요")
        case .sentExpired: tr("초대 기간이 끝났어요")
        case .teamEnded: tr("\(name) 님과의 팀이 끝났어요")
        case .candidates: tr("후보 팀이 도착했어요")
        case .matched: tr("상대 팀과 이어졌어요")
        case .activityChosen: tr("만나서 뭐 할지 정해졌어요")
        }
    }

    /// 사람이 한 일이면 그 사람의 얼굴을, 아니면 이 그림을 보여 준다.
    var symbol: String? {
        switch kind {
        case .invited, .accepted, .teamMade, .inviteEnded, .teamEnded: nil
        case .sentExpired: "clock"
        case .candidates: "person.2"
        case .matched: "bubble.left.and.bubble.right"
        case .activityChosen: "calendar"
        }
    }

    /// 끝난 일이면 얼굴과 그림이 흐리다.
    var isEnding: Bool { [.inviteEnded, .sentExpired, .teamEnded].contains(kind) }
}

/// 홈 "내 팀" 막대 오른쪽의 종 단추. 읽지 않은 알림이 있으면 파란 점이 붙는다.
struct NoticeBell: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        NavigationLink {
            NoticesView()
        } label: {
            Image(systemName: "bell")
                .overlay(alignment: .topTrailing) {
                    if store.unreadNotices > 0 {
                        Circle()
                            .fill(ReelBrand.accent)
                            .frame(width: 9, height: 9)
                            .offset(x: 3, y: -1)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .animation(.rState, value: store.unreadNotices > 0)
        }
        .accessibilityLabel(tr("알림"))
        .accessibilityValue(store.unreadNotices > 0 ? tr("새 알림 \(store.unreadNotices)개") : "")
        .accessibilityIdentifier("foundation-home-inbox")
    }
}

struct NoticesView: View {
    @Environment(AppStore.self) private var store
    @State private var isLoading = true
    @State private var failure: OnboardingFailure?

    var body: some View {
        content
            .navigationTitle(tr("알림"))
            .background(ReelBrand.background.ignoresSafeArea())
            .task { await load() }
            // 보고 나오면(팀으로 들어가도) 모두 읽음이 된다.
            .onDisappear { store.markNoticesRead() }
    }

    @ViewBuilder private var content: some View {
        if store.notices.isEmpty {
            if isLoading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("foundation-inbox-loading")
            } else if let failure {
                ContentUnavailableView {
                    Label(tr("알림을 불러오지 못했어요"), systemImage: "wifi.exclamationmark")
                } description: {
                    Text(failure == .notConnected ? failure.message : tr("연결을 확인하고 다시 시도해 주세요."))
                } actions: {
                    Button(tr("다시 시도")) { Task { await load() } }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("foundation-inbox-retry")
                }
            } else {
                ContentUnavailableView {
                    Label(tr("아직 알림이 없어요"), systemImage: "bell")
                } description: {
                    Text(tr("친구가 초대에 답하거나 후보 팀이 도착하면 여기에 모여요."))
                }
                .accessibilityIdentifier("foundation-inbox-empty")
            }
        } else {
            List {
                if let failure {
                    Text(failure == .notConnected ? failure.message : tr("새 알림을 불러오지 못했어요. 아래로 당겨 다시 시도해 주세요."))
                        .font(.footnote)
                        .foregroundStyle(ReelBrand.warning)
                        .listRowBackground(Color.clear)
                }
                ForEach(sections, id: \.title) { section in
                    Section {
                        ForEach(section.notices) { notice in
                            NoticeRow(notice: notice, place: place(of: notice), canOpen: index(of: notice) != nil) { open(notice) }
                                // 홈의 팀 카드와 같은 옅은 바탕. 시스템 기본(흰색)은 밝은 화면에서 배경과 같아 묶음이 보이지 않았다.
                                .listRowBackground(Color.primary.opacity(0.05))
                        }
                    } header: {
                        Text(section.title)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .refreshable { await load() }
        }
    }

    /// 오늘, 최근 7일, 이전으로 나눈다. 빈 묶음은 보이지 않는다.
    private var sections: [(title: String, notices: [ReelNotice])] {
        let calendar = Calendar.current
        let weekAgo = calendar.date(byAdding: .day, value: -7, to: calendar.startOfDay(for: .now)) ?? .distantPast
        let today = store.notices.filter { calendar.isDateInToday($0.date) }
        let week = store.notices.filter { !calendar.isDateInToday($0.date) && $0.date >= weekAgo }
        let older = store.notices.filter { $0.date < weekAgo }
        return [(tr("오늘"), today), (tr("최근 7일"), week), (tr("이전"), older)].filter { !$0.1.isEmpty }
    }

    private func index(of notice: ReelNotice) -> Int? {
        guard let slot = notice.slot else { return nil }
        return store.slots.firstIndex { $0.id == slot }
    }

    /// 어느 팀의 일인지. 자리가 없어졌으면 비어 있다.
    private func place(of notice: ReelNotice) -> String {
        index(of: notice).map { store.slots[$0].title } ?? ""
    }

    private func open(_ notice: ReelNotice) {
        guard let index = index(of: notice) else { return }
        store.active = index
        store.showsHome = false
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            store.mergeNotices(try await store.meet.notices())
            failure = nil
        } catch {
            guard !Task.isCancelled else { return }
            failure = error.onboardingFailure
        }
    }
}

/// 알림 한 줄: 읽지 않음 점, 얼굴(또는 그림), 무슨 일인지, 어느 팀의 일인지와 언제인지.
private struct NoticeRow: View {
    let notice: ReelNotice
    /// 어느 팀의 일인지. 비어 있으면 보이지 않는다.
    let place: String
    let canOpen: Bool
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                Circle()
                    .fill(notice.isRead ? Color.clear : ReelBrand.accent)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                avatar
                VStack(alignment: .leading, spacing: 3) {
                    Text(notice.text)
                        .font(.subheadline.weight(notice.isRead ? .regular : .semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: [place, notice.date.formatted(.relative(presentation: .named))].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .disabled(!canOpen)
        .accessibilityIdentifier("foundation-inbox-row")
        .accessibilityElement(children: .combine)
        .accessibilityValue(notice.isRead ? "" : tr("읽지 않음"))
        .accessibilityHint(canOpen ? tr("이 팀의 화면을 열어요") : "")
    }

    @ViewBuilder private var avatar: some View {
        if let symbol = notice.symbol {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(notice.isEnding ? AnyShapeStyle(.secondary) : AnyShapeStyle(ReelBrand.accent))
                .frame(width: 44, height: 44)
                .background(notice.isEnding ? AnyShapeStyle(Color.primary.opacity(0.07)) : AnyShapeStyle(ReelBrand.accent.opacity(0.12)), in: Circle())
                .accessibilityHidden(true)
        } else {
            TeamFace(photo: notice.photo, size: 44)
                .saturation(notice.isEnding ? 0 : 1)
                .opacity(notice.isEnding ? 0.6 : 1)
        }
    }
}
