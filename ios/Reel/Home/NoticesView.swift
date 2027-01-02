import SwiftUI

// 알림함 (2026-12-22 사용자 요청). 메인 오른쪽 위의 종 단추로 연다(MainActions).
// 받은 초대, 수락, 팀이 생김, 초대·팀이 끝남, 약속이 올라옴·공개됨·내려감, 신청, 매칭, 뭐 할지 정해짐이 날짜별로 모인다.
// 누르면 그 일이 있었던 팀 자리로 들어간다. 보고 나오면 모두 읽음이 된다. 서버가 정본이다(MeetService.notices).

/// 알림 하나
struct ReelNotice: Identifiable, Equatable {
    enum Kind: String {
        case invited, accepted, teamMade, inviteEnded, sentExpired, teamEnded, matched, activityChosen
        /// 우리 팀에 신청이 들어옴, 이어지지 않음, 네 명이 모두 동의함. 이 셋의 name은 그 팀의 이름이다.
        case applied, applyDeclined, allAgreed
        /// 팀원이 다른 팀에 신청해서 내가 동의할 차례. name은 팀원의 이름이다.
        case mateApplied
        /// 팀원이 약속을 올렸거나 고쳐서 내가 확인할 차례, 둘 다 확인해서 공개됨, 팀원이 약속을 내림 (2026-12-25)
        case planAsked, planPublished, planClosed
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
        case .matched: tr("상대 팀과 매칭됐어요")
        case .activityChosen: tr("만나서 뭐 할지 정해졌어요")
        case .applied: tr("\(name) 팀이 신청했어요")
        case .applyDeclined: tr("\(name) 팀과는 이어지지 않았어요")
        case .allAgreed: tr("\(name) 팀과 네 명이 모두 동의했어요")
        case .mateApplied: tr("\(name) 님이 다른 팀에 신청했어요")
        case .planAsked: tr("\(name) 님이 약속을 올렸어요")
        case .planPublished: tr("약속이 공개됐어요")
        case .planClosed: tr("\(name) 님이 약속을 내렸어요")
        }
    }

    /// 친구 한 사람이 한 일인지. 그러면 그 사람의 얼굴을, 아니면 우리 팀의 얼굴을 보여 준다.
    var isPersonal: Bool {
        switch kind {
        case .invited, .accepted, .teamMade, .inviteEnded, .teamEnded, .planAsked, .planClosed, .mateApplied: true
        case .sentExpired, .applied, .applyDeclined, .allAgreed, .matched, .activityChosen, .planPublished: false
        }
    }

    /// 끝난 일이면 얼굴과 그림이 흐리다.
    var isEnding: Bool { [.inviteEnded, .sentExpired, .teamEnded, .applyDeclined, .planClosed].contains(kind) }
}

struct NoticesView: View {
    /// 알림을 눌러 그 팀의 화면으로 갈 때
    let onOpen: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.vibe) private var vibe
    @Environment(AppStore.self) private var store
    @State private var isLoading = true
    @State private var failure: OnboardingFailure?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(tr("알림"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { VibeBarButton(tr("완료")) { dismiss() } }
                }
                .modifier(VibeList())
        }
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
            } else if vibe != nil {
                VibeEmpty(word: poster("조용해요"), title: tr("아직 알림이 없어요"), detail: tr("친구가 초대에 답하거나 다른 팀이 신청하면 여기에 모여요."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("foundation-inbox-empty")
            } else {
                ContentUnavailableView {
                    Label(tr("아직 알림이 없어요"), systemImage: "bell")
                } description: {
                    Text(tr("친구가 초대에 답하거나 다른 팀이 신청하면 여기에 모여요."))
                }
                .accessibilityIdentifier("foundation-inbox-empty")
            }
        } else {
            List {
                if let failure {
                    Text(failure == .notConnected ? failure.message : tr("새 알림을 불러오지 못했어요. 아래로 당겨 다시 시도해 주세요."))
                        .font(.footnote)
                        .foregroundStyle(vibe?.ink ?? ReelBrand.warning)
                        .listRowBackground(Color.clear)
                }
                ForEach(sections, id: \.title) { section in
                    Section {
                        ForEach(section.notices) { notice in
                            NoticeRow(notice: notice, slot: slot(of: notice)) { if let slot = slot(of: notice) { onOpen(slot.id) } }
                        }
                    } header: {
                        Text(section.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    }
                    .listRowBackground(vibe?.row)
                    .listRowSeparatorTint(.white.opacity(0.16))
                }
            }
            .listStyle(.insetGrouped)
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

    /// 어느 팀의 일인지. 자리가 없어졌으면 nil이고, 그 줄은 눌러도 들어가지 않는다.
    private func slot(of notice: ReelNotice) -> TeamSlot? { store.slots.first { $0.id == notice.slot } }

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

/// 알림 한 줄: 읽지 않음 점, 얼굴, 무슨 일인지, 어느 팀의 일인지와 언제인지.
private struct NoticeRow: View {
    let notice: ReelNotice
    /// 어느 팀의 일인지. 그 자리가 없어졌으면 nil이고, 눌러도 들어가지 않는다.
    let slot: TeamSlot?
    let onOpen: () -> Void
    @Environment(\.vibe) private var vibe
    @Environment(AppStore.self) private var store

    /// 어느 팀의 일인지. 받은 초대는 첫 줄이 이미 누구의 초대인지 말하니 다시 적지 않는다.
    private var team: String { [.invited, .inviteEnded].contains(notice.kind) ? "" : slot?.title ?? "" }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                Circle()
                    .fill(notice.isRead ? Color.clear : vibe?.ink ?? ReelBrand.accent)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                avatar
                VStack(alignment: .leading, spacing: 3) {
                    Text(notice.text)
                        .font(.subheadline.weight(notice.isRead ? .regular : .semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: [team, notice.date.formatted(.relative(presentation: .named).locale(AppLanguage.shared.locale))].filter { !$0.isEmpty }.dotted())
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.85))
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .disabled(slot == nil)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("foundation-inbox-row")
        .accessibilityValue(notice.isRead ? "" : tr("읽지 않음"))
        .accessibilityHint(slot == nil ? "" : tr("이 팀의 화면을 열어요"))
    }

    private var avatar: some View {
        Group {
            if notice.isPersonal {
                TeamFace(photo: notice.photo, size: 44)
            } else {
                // 자리가 없어진 알림이면 내 얼굴이다.
                TeamAvatar(photo: slot?.shownPhoto, faces: slot?.faces(me: store.me) ?? [store.me.photo], size: 44)
            }
        }
        .saturation(notice.isEnding ? 0 : 1)
        .opacity(notice.isEnding ? 0.6 : 1)
    }
}
