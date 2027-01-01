import SwiftUI
import UserNotifications

// 가입 끝부분에 더한 화면들 (2026-12-18 사용자 요청).
// 초대 링크로 들어온 사람의 첫 화면, 건너뛸 수 있는 선택 정보(키·MBTI·술·담배), 완성된 프로필 카드, 알림 묻기.

// MARK: - 초대 링크로 들어온 첫 화면

/// 시작 화면의 문구 자리에 초대한 친구가 보인다. 가입을 마치면 친구 고르기 없이 바로 한 팀이다.
struct InviteHero: View {
    let inviter: OnboardingInviter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.vibe) private var vibe
    @State private var isShown = false

    var body: some View {
        VStack(spacing: 14) {
            VibeHeader(title: tr("\(inviter.name) 님이\n같이 하자고 했어요").replacingOccurrences(of: "\n", with: " "), caption: tr("가입하면 바로 한 팀이 돼요."))
            // 초대한 친구와, 그 옆에 비어 있다가 천천히 열리는 내 자리.
            VStack(spacing: VibePageMetrics.gap) {
                GeometryReader { proxy in
                    let frames = Letters.frames(count: 2, weights: [1, isShown ? 1 : 0.4], axis: .horizontal, size: proxy.size, gap: VibePageMetrics.gap)
                    ZStack(alignment: .topLeading) {
                        PersonTile(name: inviter.name, photo: inviter.photo, isTall: true)
                            .frame(width: frames[0].width, height: frames[0].height)
                            .rise(0.25, distance: 92)
                        VibeTile(fill: vibe?.ink) {
                            Image(systemName: "plus").font(.system(size: 54, weight: .bold)).foregroundStyle(vibe?.deep ?? .black)
                        }
                        .frame(width: frames[1].width, height: frames[1].height)
                        .rise(0.6, distance: 92)
                        .offset(x: frames[1].minX)
                    }
                }
                Letters(word: poster("같이놀자"), axis: .horizontal).frame(height: 112)
            }
            .accessibilityHidden(true)
        }
        .onAppear { withAnimation(reduceMotion ? nil : .smooth(duration: 1.0).delay(0.5)) { isShown = true } }
    }
}

// MARK: - 선택 정보

struct ExtrasStepView: View {
    @Environment(OnboardingModel.self) private var model

    private static let pairs: [[Character]] = [["E", "I"], ["S", "N"], ["T", "F"], ["J", "P"]]
    @Environment(\.vibe) private var vibe
    private var lit: Tone { vibe ?? .blue }
    @State private var linking: SocialKind?
    @State private var draft = ""
    /// 목록을 아래로 내리는 중인지
    @State private var isSlim = false
    /// 많이 비워 둔 채 "다음"을 눌러서, 이대로 괜찮은지 묻는 중인지
    @State private var asksBlank = false
    /// 더 채우겠다고 해서 데려다줄 칸
    @State private var goal: Int?

    private func next() {
        if model.extrasFilled.filter(\.self).count * 2 < model.extrasFilled.count { asksBlank = true } else { model.advance(from: .extras) }
    }

    var body: some View {
        @Bindable var model = model
        VibePage(
            title: tr("조금 더 알려 주세요"),
            // 채우는 쪽이 훨씬 좋다는 것을 제목 바로 아래에서 알려 준다 (2026-12-19 사용자 요청).
            caption: tr("채울수록 상대가 나를 더 잘 알 수 있어요.\n잘 맞는 팀도 더 쉽게 만나요."),
            scrolls: true,
            isSlim: isSlim,
            primary: VibeButton(title: tr("다음"), demo: model.demoChoices([("카드 만들기 실패", .failed)]) { model.advance(from: .extras) }, action: next),
            secondary: VibeButton(title: tr("건너뛰기")) {
                // 건너뛰면 적던 것도 남기지 않는다.
                model.clearExtras()
                model.advance(from: .extras)
            },
            progress: model.progress(.extras)
        ) {
            ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    VibeSection(word: bigLabel("키"), label: tr("키")) { heightPicker }.id(0)
                    VibeSection(word: "MBTI", label: "MBTI") { mbtiPicker }.id(1)
                    VibeSection(word: bigLabel("학교"), label: tr("학교와 하는 일")) {
                        VStack(spacing: 8) {
                            input(tr("학교"), $model.school)
                            input(tr("전공"), $model.major)
                            input(tr("하는 일"), $model.job)
                        }
                    }
                    .id(2)
                    VibeSection(word: bigLabel("성격"), label: tr("성격"), hint: tr("3개까지")) { traitPicker }.id(3)
                    VibeSection(word: bigLabel("친구"), label: tr("친구들이 말하는 나"), hint: tr("친구들이 말하는 나")) { input(tr("예: 리액션이 큰 사람"), $model.friendsSay, limit: 30) }.id(4)
                    VibeSection(word: bigLabel("소셜"), label: tr("소셜 미디어")) { socialPicker }.id(5)
                    VibeSection(word: bigLabel("술"), label: tr("술")) { habit(\.drinking, [tr("안 마셔요"), tr("가끔 마셔요"), tr("즐겨 마셔요")]) }.id(6)
                    VibeSection(word: bigLabel("담배"), label: tr("담배")) { habit(\.smoking, [tr("안 피워요"), tr("가끔 피워요"), tr("피워요")]) }.id(7)
                    VibeSection(word: bigLabel("운동"), label: tr("운동")) { habit(\.exercise, [tr("안 해요"), tr("가끔 해요"), tr("자주 해요")]) }.id(8)
                    VibeSection(word: bigLabel("동물"), label: tr("반려동물")) { habit(\.pets, [tr("없어요"), tr("좋아해요"), tr("키워요")]) }.id(9)
                    VibeSection(word: bigLabel("연락"), label: tr("연락")) { habit(\.texting, [tr("필요할 때만"), tr("적당히"), tr("자주 해요")]) }.id(10)
                    VibeSection(word: bigLabel("주말"), label: tr("주말")) { habit(\.weekend, [tr("집에서 쉬어요"), tr("반반이에요"), tr("밖에 나가요")]) }.id(11)
                    Text(tr("건너뛰어도 괜찮아요.\n프로필에서 언제든 바꿀 수 있어요."))
                        .font(.footnote.weight(.medium)).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                }
                .padding(.horizontal, VibePageMetrics.edge)
                .padding(.top, 18)
                .padding(.bottom, 26)
                .modifier(SlimsBars(isSlim: $isSlim))
            }
            .scrollDismissesKeyboard(.interactively)
            .modifier(LongScroll())
            .onChange(of: goal) { _, place in
                guard let place else { return }
                withAnimation(.smooth(duration: 0.8)) { scroller.scrollTo(place, anchor: UnitPoint(x: 0.5, y: 0.25)) }
                goal = nil
            }
            }
        }
        .sheet(isPresented: $asksBlank) {
            BlankExtrasSheet(filled: model.extrasFilled.filter(\.self).count, count: model.extrasFilled.count) {
                // 비어 있는 첫 칸으로 데려다준다.
                goal = model.extrasFilled.firstIndex(of: false)
            } onSkip: {
                model.advance(from: .extras)
            }
        }
    }

    private func input(_ placeholder: String, _ text: Binding<String>, limit: Int = 20) -> some View {
        TextField("", text: text, prompt: Text(placeholder).foregroundStyle(.white.opacity(0.72)))
            .font(.headline)
            .tint(.white)
            .submitLabel(.done)
            .padding(.horizontal, 22)
            .frame(minHeight: 54)
            .onboardingGlass(in: Capsule())
            .onChange(of: text.wrappedValue) { _, value in
                if value.count > limit { text.wrappedValue = String(value.prefix(limit)) }
            }
            .accessibilityLabel(placeholder)
    }

    /// 아이디만 받아 둔다. 실제 계정 로그인 연결은 서버가 붙을 때 이 자리에서 바꾼다.
    private var socialPicker: some View {
        GlassGroup {
            VStack(spacing: 8) {
                ForEach(SocialKind.allCases) { kind in
                    let handle = model.socials[kind.rawValue]
                    Button {
                        draft = handle ?? ""
                        linking = kind
                    } label: {
                        HStack(spacing: 10) {
                            Text(verbatim: kind.title).font(.headline).foregroundStyle(.primary)
                                .lineLimit(1).fixedSize()  // 큰 글씨에서 이름이 글자 중간에 끊기지 않게
                            Spacer(minLength: 8)
                            if let handle {
                                Text(verbatim: "@" + handle).font(.subheadline.weight(.medium))
                                    .lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.7)
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(lit.ink)
                            } else {
                                Text(tr("연결하기")).font(.subheadline.weight(.semibold)).foregroundStyle(lit.ink)
                            }
                        }
                        .padding(.horizontal, 22)
                        .frame(minHeight: 54)
                        .contentShape(Capsule())
                        .onboardingGlass(in: Capsule())
                    }
                    .buttonStyle(TapStyle(scale: 0.97))
                }
            }
        }
        .alert(tr("\(linking?.title ?? "") 아이디를 알려 주세요"), isPresented: Binding(get: { linking != nil }, set: { if !$0 { linking = nil } }), presenting: linking) { kind in
            TextField(tr("아이디"), text: $draft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button(tr("연결하기")) {
                let handle = SocialKind.clean(draft)
                withAnimation(.rState) { model.socials[kind.rawValue] = handle.isEmpty ? nil : handle }
                if !handle.isEmpty { Haptic.success() }
            }
            if model.socials[kind.rawValue] != nil {
                Button(tr("연결 끊기"), role: .destructive) { withAnimation(.rState) { model.socials[kind.rawValue] = nil } }
            }
            Button(tr("취소"), role: .cancel) {}
        } message: { _ in
            Text(tr("프로필에 아이디가 보여요."))
        }
    }

    /// 3개까지 고른다. 다 찼을 때 더 누르면 바뀌지 않는다.
    private var traitPicker: some View {
        GlassGroup {
            ChipFlowLayout(spacing: 8, alignment: .leading) {
                ForEach(PersonTrait.all, id: \.id) { trait in
                    let isSelected = model.traits.contains(trait.id)
                    Button {
                        if isSelected {
                            Haptic.select()
                            withAnimation(.rState) { model.traits.removeAll { $0 == trait.id } }
                        } else if model.traits.count < PersonTrait.limit {
                            Haptic.select()
                            withAnimation(.rState) { model.traits.append(trait.id) }
                        } else {
                            Haptic.warning()
                        }
                    } label: {
                        Text(tr(trait.name))
                            .font(.body.weight(.medium))
                            .foregroundStyle(isSelected ? lit.deep : .white)
                            .padding(.horizontal, 18)
                            .frame(minHeight: 46)
                            .contentShape(Capsule())
                            .onboardingGlass(in: Capsule(), selected: isSelected)
                    }
                    .buttonStyle(TapStyle(hasHaptic: false))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }

    private var heightPicker: some View {
        @Bindable var model = model
        return Menu {
            Picker(tr("키"), selection: $model.height) {
                Text(tr("선택 안 함")).tag(Int?.none)
                ForEach(Array(model.heightRange), id: \.self) { Text("\($0)cm").tag(Int?.some($0)) }
            }
        } label: {
            HStack {
                Text(model.height.map { "\($0)cm" } ?? tr("선택 안 함"))
                    .font(.headline)
                    .foregroundStyle(.white.opacity(model.height == nil ? 0.8 : 1))
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
            }
            .padding(.horizontal, 22)
            .frame(minHeight: 54)
            .contentShape(Capsule())
            .onboardingGlass(in: Capsule())
        }
        .accessibilityLabel(tr("키"))
        .accessibilityValue(model.height.map { "\($0)cm" } ?? tr("선택 안 함"))
    }

    /// 글자를 한 쌍씩 고른다. 다시 누르면 지워진다. 네 글자가 다 차야 MBTI로 저장한다.
    private var mbtiPicker: some View {
        // 글자 하나하나가 큰 칸이다. 고른 칸이 밝게 찬다.
        HStack(spacing: VibePageMetrics.gap) {
            ForEach(Self.pairs.indices, id: \.self) { index in
                VStack(spacing: VibePageMetrics.gap) {
                    ForEach(Self.pairs[index], id: \.self) { letter in
                        let isSelected = model.mbti[index] == letter
                        Button {
                            Haptic.select()
                            withAnimation(.smooth(duration: 0.35)) { model.mbti[index] = isSelected ? nil : letter }
                        } label: {
                            BigLetter(text: String(letter))
                                .foregroundStyle(isSelected ? lit.deep : lit.ink)
                                .padding(.horizontal, 15)
                                .padding(.vertical, 17)
                                .frame(maxWidth: .infinity)
                                .frame(height: 92)
                                .background(isSelected ? lit.ink : lit.well, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                                .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        }
                        .buttonStyle(TapStyle(hasHaptic: false, bounce: 0))
                        .accessibilityLabel(String(letter))
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }
        }
    }

    private func habit(_ value: ReferenceWritableKeyPath<OnboardingModel, Habit?>, _ labels: [String]) -> some View {
        GlassGroup {
            ChipFlowLayout(spacing: 8, alignment: .leading) {
                ForEach(Array(zip(Habit.allCases, labels)), id: \.0) { option, label in
                    let isSelected = model[keyPath: value] == option
                    Button {
                        Haptic.select()
                        withAnimation(.rState) { model[keyPath: value] = isSelected ? nil : option }
                    } label: {
                        Text(label)
                            .font(.body.weight(.medium))
                            .foregroundStyle(isSelected ? lit.deep : .white)
                            .padding(.horizontal, 18)
                            .frame(minHeight: 46)
                            .contentShape(Capsule())
                            .onboardingGlass(in: Capsule(), selected: isSelected)
                    }
                    .buttonStyle(TapStyle(hasHaptic: false))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }
}

// MARK: - 완성된 프로필 카드

/// 선택 정보 다음에 온다. 먼저 서버가 프로필을 저장하는 동안 "만들고 있어요"를 보여 주고(2026-12-18 밤 사용자 요청),
/// 끝나면 완성된 카드가 돌면서 나타난다. 카드는 상대 팀에게 보이는 모습 그대로다.
struct DoneStepView: View {
    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private enum Phase { case building, failed, ready }
    @State private var phase: Phase = .building
    @State private var isCompact = false
    @State private var isSaving = false
    @State private var warning: String?
    // 만드는 동안에는 Reel 로고가 그려지고, 다 되면 그 자리에서 카드가 톡 튀어나오며 돌아서서 완성된 앞면을 보여 준다
    // (2026-12-19 사용자 요청: "릴 로고 애니메이션 넣어주고, 좀 더 뿅하고 튀어나오게. 지금은 너무 조용한 느낌").
    // 카드는 한 장이다. 사진만 먼저 보였다가 글자가 얹히는 일이 없다 (2026-12-19 사용자 지적).
    /// 카드가 튀어나왔다. 그 전에는 카드를 감춰 두고 로고만 보여 준다.
    @State private var pops = false
    /// 카드가 보이기 시작했다. 떠오르는 움직임(pops)보다 조금 빨리 또렷해져서, 반투명한 채로 오래 겹쳐 보이지 않는다.
    @State private var shows = false
    /// 다시 시도할 때마다 로고를 처음부터 다시 그린다.
    @State private var attempt = 0
    /// 3D 카드를 화면에 올렸다. 카드 준비는 무거워서 로고를 그리는 동안 하면 로고가 뚝 끊긴다. 로고를 다 그린 뒤에 올린다.
    @State private var showsCard = false
    /// 카드가 돌아서기 시작했다. 만드는 중이라는 글은 이때 사라진다(새 글과 겹쳐 보이지 않게).
    @State private var isTurning = false
    /// 카드가 돌아서는 동안 뒤에서 빛이 번진다.
    @State private var blooms = false
    /// 카드가 앞면으로 섰다. 이때 제목이 나타난다.
    @State private var hasLanded = false
    /// 제목이 자리 잡은 뒤에 버튼이 나타난다. 한꺼번에 나오면 급해 보인다 (2026-12-19 사용자 지적).
    @State private var showsButton = false
    /// 카드를 돌려세우기 시작했다. 그 전에는 엎어 둔 채(로고만 있는 뒷면) 서 있다.
    @State private var isReleased = false
    /// 줄어든 로고가 카드의 로고와 겹쳐진 뒤 사라졌다.
    @State private var logoGone = false

    /// 프로필을 저장한다. 끝나면 카드를 보여 주고, 실패하면 다시 시도할 수 있게 한다.
    private func build() async {
        isTurning = false
        isReleased = false
        logoGone = false
        blooms = false
        hasLanded = false
        showsButton = false
        pops = false
        shows = false
        withAnimation(.rState) { phase = .building }
        warning = nil
        let began = ContinuousClock.now
        do {
            try await model.service.saveProfile(model)
            guard model.path.last == .done else { return }
            if reduceMotion {
                showMade()
                landed()
                return
            }
            // 저장이 아주 빨리 끝나도 로고가 다 그려질 때까지는 기다린다. 그리다 만 로고에서 넘어가면 어색하다.
            let least = Duration.seconds(ReelLogoWriting.settleTime() + 0.25)
            let waited = ContinuousClock.now - began
            if waited < least { try? await Task.sleep(for: least - waited) }
            guard model.path.last == .done else { return }
            // 새 순서 (2026-12-20 밤 사용자 지적: 로고 뒤에 카드가 나오는 애니메이션이 별로다):
            // "방금 그린 로고가 카드에 찍힌 로고가 되고, 그 카드가 돌아선다."
            // 1. 만드는 중이라는 글이 물러나고, 로고가 제자리에서 카드 뒷면의 로고 크기로 줄어든다.
            //    같은 자리에 카드 뒷면(로고만 있는 까만 표지)이 로고를 감싸며 나타난다. 카드는 아래에서 올라오지 않는다.
            showsCard = true
            withAnimation(.easeInOut(duration: 0.55)) { isTurning = true }
            withAnimation(.easeOut(duration: 0.4).delay(0.18)) { shows = true }
            withAnimation(.smooth(duration: 0.6).delay(0.1)) { pops = true }
            // 줄어든 로고는 카드의 로고와 겹쳐진 뒤에 사라진다. 그래서 로고가 끊기지 않고 카드로 옮겨 간 것처럼 보인다.
            withAnimation(.easeOut(duration: 0.22).delay(0.5)) { logoGone = true }
            try? await Task.sleep(for: .milliseconds(950))
            guard model.path.last == .done else { return }
            // 2. 잠깐 서 있던 카드가 한 호흡으로 돌아서서 앞면을 보여 준다. 뒤에서는 색 없는 빛이 천천히 번진다.
            UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.9)
            phase = .ready
            isReleased = true
            withAnimation(.easeOut(duration: 1.1)) { blooms = true }
            // 3. 앞면으로 서면 landed()가 불린다. 혹시 불리지 않아도 버튼은 나오게 한다.
            try? await Task.sleep(for: .milliseconds(3_000))
            if model.path.last == .done { landed() }
        } catch {
            Haptic.warning()
            let failure = error.onboardingFailure
            warning = failure == .notConnected ? failure.message : tr("연결을 확인하고 다시 눌러 주세요.")
            withAnimation(.rState) { phase = .failed }
        }
    }

    /// 움직임 없이 다 만든 카드를 보여 준다. 친구 초대에서 돌아왔을 때는 제목과 버튼도 처음부터 있다.
    private func showMade() {
        showsCard = true
        phase = .ready
        isReleased = true
        logoGone = true
        blooms = true
        shows = true
        pops = true
        if model.isCardMade { hasLanded = true; showsButton = true }
    }

    /// 카드가 앞면으로 섰다. 성공 진동과 함께 제목과 버튼이 나타난다.
    private func landed() {
        guard !hasLanded else { return }
        model.isCardMade = true
        Haptic.success()
        AccessibilityNotification.Announcement(tr("프로필이 완성됐어요!")).post()
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.7)) { hasLanded = true }
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.5).delay(0.55)) { showsButton = true }
    }

    /// 친구 초대가 남아 있으면 그리로 넘어가고, 아니면(초대받아 들어온 사람) 여기서 가입을 저장한다.
    private func start() {
        guard !isSaving else { return }
        if phase == .failed {
            // 누르는 즉시 상태를 바꿔서, 빠르게 두 번 눌러도 저장이 두 번 돌지 않게 한다.
            attempt += 1
            withAnimation(.rState) { phase = .building }
            Task { await build() }
            return
        }
        if model.invitesAfterCard { model.advance(from: .done); return }
        Task {
            isSaving = true
            warning = nil
            do {
                try await model.complete(into: store)
                isSaving = false
                Haptic.success()
            } catch {
                isSaving = false
                Haptic.warning()
                let failure = error.onboardingFailure
                warning = failure == .notConnected ? failure.message : tr("저장하지 못했어요. 연결을 확인하고 다시 눌러 주세요.")
            }
        }
    }

    /// 만드는 중이거나, 진짜 카드가 아직 나타나는 중이다.
    private var isWaiting: Bool { phase == .building || (phase == .ready && !showsButton) }

    private var title: String {
        switch phase {
        // 넘어가는 동안에는 글을 비워서, 옛 글과 새 글이 겹쳐 보이지 않게 한다.
        case .building: isTurning ? "\u{00A0}" : tr("프로필 카드를 만들고 있어요")
        case .failed: tr("카드를 만들지 못했어요")
        case .ready: hasLanded ? tr("프로필이 완성됐어요!") : "\u{00A0}"
        }
    }

    var body: some View {
        VibePage(
            title: title,
            // 다 됐을 때도 한 줄 자리는 남긴다. 자리가 없어지면 카드가 덜컥 움직인다.
            caption: warning ?? (phase == .building && !isTurning ? tr("잠시만 기다려 주세요.") : phase == .ready && hasLanded ? tr("카드를 눌러 뒷면도 볼 수 있어요.") : phase == .failed ? "" : "\u{00A0}"),
            isWarning: warning != nil,
            // 만드는 동안에는 단추가 없다. 자리는 바깥 틀이 남겨 둔다.
            primary: isWaiting ? nil : VibeButton(
                title: phase == .failed ? tr("다시 시도") : model.invitesAfterCard ? tr("다음") : tr("시작하기"),
                isBusy: isSaving,
                demo: phase != .ready || model.invitesAfterCard ? [] : model.demoChoices([("저장 실패", .failed)]) { start() }
            ) { start() },
            progress: model.progress(.done),
            back: VibeBack(isHidden: isSaving || isWaiting, swipes: false)
        ) {
            VStack(spacing: 6) {
            // 카드가 앞면으로 서면 그 위에 큰 글자가 한 줄기로 올라온다.
            ZStack { if hasLanded { Letters(word: poster("프로필완성"), axis: .horizontal) } }
                .frame(minHeight: isCompact ? 56 : 84, maxHeight: 132)
            ZStack {
                // 완성되는 순간 카드 뒤에서 색 없는 빛이 번졌다가, 은은하게 남는다. 흐림 효과 없이 그러데이션만 써서 커지는 동안 끊기지 않는다.
                Ellipse()
                    .fill(RadialGradient(stops: [.init(color: .white.opacity(0.3), location: 0), .init(color: .white.opacity(0.17), location: 0.35),
                                                 .init(color: .white.opacity(0.06), location: 0.7), .init(color: .clear, location: 1)],
                                         center: .center, startRadius: 0, endRadius: 210))
                    // 이 크기가 카드가 놓이는 자리의 크기도 정한다(가장 큰 것에 맞춰진다). 바꾸면 카드 크기가 같이 바뀐다.
                    .frame(width: 420, height: 520)
                    .scaleEffect((blooms ? (hasLanded ? 1 : 1.1) : 0.7) * (isCompact ? 0.76 : 1))
                    .opacity(blooms ? (hasLanded ? 0.6 : 0.95) : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                // 만드는 동안: Reel 로고가 그려진다. 실패하면 흐리게 남는다.
                if !hasLanded {
                    ReelLogoWriting(width: isCompact ? 150 : 190, onDrawn: { showsCard = true })
                        .id(attempt)
                        // 제자리에서 카드 뒷면의 로고 크기(132pt × 엎어 둔 카드의 크기 0.9)로 줄어든다. 카드의 로고와 딱 겹친 뒤에 사라진다.
                        .scaleEffect(isTurning ? 132 * 0.9 * (isCompact ? 0.76 : 1) / (isCompact ? 150 : 190) : 1)
                        .opacity(logoGone ? 0 : phase == .failed ? 0.4 : 1)
                        .zIndex(1)
                }
                // 만드는 동안에는 엎어 둔 채 감춰 두고, 다 되면(phase == .ready) 튀어나오며 돌아선다.
                if showsCard {
                    ProfileCard(info: model.cardInfo(teammate: teammate.map { tr("\($0) 님의 초대") }), startsFaceDown: true, onLand: landed, isHeld: !isReleased)
                        .opacity(shows ? 1 : 0)
                        // 작은 화면에서는 카드도 같이 줄인다. 자리만 줄이면 카드가 제목과 안내 글을 가린다.
                        // 나타날 때는 아주 조금 큰 데서 제자리로 내려앉는다(로고 둘레에 카드가 생기는 느낌).
                        .scaleEffect((isCompact ? 0.76 : 1) * (pops ? 1 : 1.06))
                        .allowsHitTesting(hasLanded)
                        .accessibilityHidden(!hasLanded)
                }
                // 움직임을 줄인 화면에서는 로고가 그려지지 않고 서 있으므로, 만드는 동안 돌아가는 표시를 아래에 함께 보여 준다.
                if reduceMotion, phase == .building {
                    ProgressView().controlSize(.large).offset(y: 96)
                }
            }
            // 작은 화면(iPhone SE 등)에서는 카드를 줄여서 아래 설명과 버튼이 가려지지 않게 한다.
            .frame(width: isCompact ? 244 : 320, height: isCompact ? 328 : 430)
            Spacer(minLength: 0)
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.height < 560 } action: { isCompact = $0 }
        .onAppear { if model.isCardMade { showMade() } }
        .task { if phase == .building { await build() } }
    }

    /// 친구 초대는 카드 다음이라, 이 화면에서 팀이 정해져 있는 사람은 초대 링크로 들어온 사람뿐이다.
    private var teammate: String? { model.inviter?.name }
}

// MARK: - 내 프로필 카드

extension OnboardingModel {
    /// 내 프로필 카드에 들어갈 내용. 상대 팀에게 보이는 모습 그대로다.
    func cardInfo(teammate: String? = nil) -> ProfileCardInfo {
        ProfileCardInfo(
            photo: photo,
            name: nickname.trimmingCharacters(in: .whitespaces),
            detail: tr("만 \(verifiedAge ?? 0)세") + " · " + Districts.shown(region),
            bio: bio.trimmingCharacters(in: .whitespacesAndNewlines),
            tags: InterestCategory.all.flatMap(\.items).filter { interests.contains($0) }.prefix(6).map { InterestCategory.label(for: $0) },
            facts: cardFacts,
            about: cardAbout,
            photoIsAI: photoIsAI,
            isAgeVerified: !ageIsSelfReported,
            teammate: teammate,
            socials: SocialKind.allCases.compactMap { kind in socials[kind.rawValue].map { kind.title + " @" + $0 } }
        )
    }

    private var cardFacts: [String] {
        var list: [String] = []
        if let height = height { list.append("\(height)cm") }
        if let mbti = mbtiText { list.append(mbti) }
        // 카드에서는 제목 없이 한 줄로 보이므로, 무엇에 대한 답인지 문장에 담는다 (다른 언어에서 "가끔"만 남지 않게).
        if let drinking = drinking { list.append([tr("술은 안 마셔요"), tr("술은 가끔 마셔요"), tr("술을 즐겨 마셔요")][Habit.allCases.firstIndex(of: drinking) ?? 0]) }
        if let smoking = smoking { list.append([tr("담배는 안 피워요"), tr("담배는 가끔 피워요"), tr("담배를 피워요")][Habit.allCases.firstIndex(of: smoking) ?? 0]) }
        if let exercise = exercise { list.append([tr("운동은 안 해요"), tr("운동은 가끔 해요"), tr("운동을 자주 해요")][Habit.allCases.firstIndex(of: exercise) ?? 0]) }
        if let pets = pets { list.append([tr("반려동물은 없어요"), tr("동물을 좋아해요"), tr("반려동물을 키워요")][Habit.allCases.firstIndex(of: pets) ?? 0]) }
        if let texting = texting { list.append([tr("연락은 필요할 때만 해요"), tr("연락은 적당히 해요"), tr("연락을 자주 해요")][Habit.allCases.firstIndex(of: texting) ?? 0]) }
        if let weekend = weekend { list.append([tr("주말엔 집에서 쉬어요"), tr("주말엔 집 반 밖 반이에요"), tr("주말엔 밖에 나가요")][Habit.allCases.firstIndex(of: weekend) ?? 0]) }
        return list
    }

    private var cardAbout: [String] {
        var list: [String] = []
        let study = [school, major].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " · ")
        let job = job.trimmingCharacters(in: .whitespaces)
        let say = friendsSay.trimmingCharacters(in: .whitespaces)
        if !study.isEmpty { list.append(study) }
        if !job.isEmpty { list.append(job) }
        list += traits.map(PersonTrait.label)
        if !say.isEmpty { list.append("“" + say + "”") }
        return list
    }
}

// MARK: - 비워 둔 칸 알리기

/// 절반도 채우지 않고 "다음"을 누르면 한 번만 묻는다
/// (2027-01-01 사용자: "이거 다음 눌렀을 때 여기 입력 안하면 내 정보나 뭐 그런게 좀 부족할 수 있다 이런거 괜찮냐 하는 안내 팝업").
struct BlankExtrasSheet: View {
    let filled: Int
    let count: Int
    let onFill: () -> Void
    let onSkip: () -> Void
    @Environment(\.dismiss) private var dismiss
    /// 무엇을 골랐는지. 창이 다 닫힌 다음에 움직인다.
    @State private var choice: (() -> Void)?

    var body: some View {
        OnboardingSheet(word: bigLabel("괜찮아요?"), title: filled == 0 ? tr("아직 아무것도 안 채웠어요") : tr("\(count)개 중 \(filled)개만 채웠어요"),
                        message: tr("정보가 적으면 상대 팀이 나를 잘 알기 어려워요.\n나중에 프로필에서 채워도 돼요.")) {
            OnboardingPrimaryButton(title: tr("더 채울게요"), isWide: true, showsArrow: false) { close(onFill) }
            Button { close(onSkip) } label: { OnboardingSecondaryLabel(title: tr("이대로 갈게요"), isWide: true) }
                .onboardingSecondaryButton()
        }
        .onDisappear { choice?() }
    }

    private func close(_ next: @escaping () -> Void) {
        choice = next
        dismiss()
    }
}

// MARK: - 알림 묻기

/// 초대를 보낸 직후에만 묻는다. "알림 받기"를 눌러야 시스템 창이 뜬다.
struct NotificationAskSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        OnboardingSheet(word: bigLabel("알림"), title: tr("친구가 수락하면 알려 드릴까요?"), message: tr("알림을 켜 두면 답이 오는 순간 바로 알 수 있어요.")) {
            OnboardingPrimaryButton(title: tr("알림 받기"), isWide: true, showsArrow: false) {
                Task {
                    _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                    dismiss()
                }
            }
            Button { dismiss() } label: { OnboardingSecondaryLabel(title: tr("나중에"), isWide: true) }
                .onboardingSecondaryButton()
        }
    }
}
