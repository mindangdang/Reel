import SwiftUI

// 전화번호 → 문자 인증번호. 가입의 첫 단계다 (2026-12-18 사용자 결정).
// 배치는 사용자가 준 참고 화면을 따랐다: 가운데 큰 숫자, 그 아래 설명, 알약 버튼, 자판 바로 위 진행 막대.
// 문자는 아직 보내지 않는다. 시연에서는 000000만 틀린 번호로 다룬다.

struct PhoneCountry: Identifiable, Hashable {
    let id: String
    let flag: String
    let code: String
    /// 숫자 자리는 0, 나머지는 그대로 끼워 넣는다.
    let pattern: String
    /// 나라 이름은 시스템이 쓰는 언어로 준다.
    var name: String { Locale.current.localizedString(forRegionCode: id) ?? id }

    static let all = [
        PhoneCountry(id: "KR", flag: "🇰🇷", code: "+82", pattern: "010-0000-0000"),
        PhoneCountry(id: "US", flag: "🇺🇸", code: "+1", pattern: "000-000-0000"),
        PhoneCountry(id: "JP", flag: "🇯🇵", code: "+81", pattern: "090-0000-0000"),
        PhoneCountry(id: "CN", flag: "🇨🇳", code: "+86", pattern: "100-0000-0000"),
        PhoneCountry(id: "TW", flag: "🇹🇼", code: "+886", pattern: "0900-000-000"),
        PhoneCountry(id: "VN", flag: "🇻🇳", code: "+84", pattern: "090-000-0000"),
        PhoneCountry(id: "TH", flag: "🇹🇭", code: "+66", pattern: "080-000-0000")
    ]

    var digitCount: Int { pattern.filter(\.isNumber).count }

    /// 자동 완성이 "+82 10-…"처럼 국가 번호까지 넣어 줘도 받아들인다.
    func digits(from raw: String) -> String {
        var digits = raw.plainDigits
        let prefix = code.dropFirst()
        if raw.contains("+"), digits.hasPrefix(prefix) {
            digits.removeFirst(prefix.count)
            if pattern.hasPrefix("0"), id != "US", !digits.hasPrefix("0") { digits = "0" + digits }
        }
        return String(digits.prefix(digitCount))
    }

    func format(_ digits: String) -> String {
        var rest = digits[...]
        var result = ""
        for mark in pattern {
            guard let next = rest.first else { break }
            if mark.isNumber { result.append(next); rest.removeFirst() } else { result.append(mark) }
        }
        return result
    }

    /// 같은 번호인지 가릴 때 쓴다. "010-1234-5678"과 "+82 10-1234-5678"은 같다. 국가 번호가 없으면 이 나라 번호로 본다.
    func key(_ raw: String) -> String {
        let digits = raw.plainDigits
        let prefix = String(code.dropFirst())
        let isFull = raw.contains("+")
        guard !isFull || digits.hasPrefix(prefix) else { return digits }
        return prefix + (isFull ? digits.dropFirst(prefix.count) : digits[...]).drop { $0 == "0" }
    }

    func isValid(_ digits: String) -> Bool {
        digits.count == digitCount && (id != "KR" || digits.hasPrefix("010"))
    }
}

// MARK: - 전화번호

struct PhoneStepView: View {
    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var model
    @State private var isSending = false
    @State private var message: String?
    @State private var confirmsExit = false
    @State private var number = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        OnboardingPage(
            title: tr("저기요! 번호 좀 주세요!"),
            subtitle: message ?? tr("가입할 때만 써요. 상대에게는 비밀!"),
            isWarning: message != nil,
            progress: 1 / CGFloat(OnboardingStep.count)
        ) {
            VStack(spacing: 22) {
                countryPicker
                OnboardingInput(placeholder: model.country.pattern, text: $number, isFocused: $isFocused)
                    .onChange(of: number) { _, new in
                        // 보내는 중에는 번호를 바꾸지 못한다. 보낸 번호와 다음 화면에 적힌 번호가 달라지지 않게.
                        guard !isSending else { number = model.country.format(model.phone); return }
                        let digits = model.country.digits(from: new)
                        if digits != model.phone { message = nil }
                        model.phone = digits
                        number = model.country.format(digits)
                    }
                    .keyboardType(.numberPad)
                    .textContentType(.telephoneNumber)
                    .accessibilityLabel(tr("전화번호"))
            }
        } footer: {
            OnboardingPrimaryButton(
                title: tr("인증번호 받기"),
                showsArrow: false,
                isBusy: isSending,
                isReady: model.country.isValid(model.phone),
                onNotReady: {
                    message = model.phone.count < model.country.digitCount ? tr("숫자 \(model.country.digitCount)개가 다 있어야 해요") : tr("010으로 시작하는 번호를 적어 주세요")
                },
                demo: [("문자 보내기 실패", { send(fails: true) })]
            ) { send(fails: false) }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(tr("가입 그만두기"), systemImage: "xmark") {
                    guard !isSending else { return }
                    if model.phone.isEmpty { store.phase = .welcome } else { confirmsExit = true }
                }
                .confirmationDialog(tr("여기서 그만둘까요?"), isPresented: $confirmsExit, titleVisibility: .visible) {
                    Button(tr("그만두기"), role: .destructive) { store.phase = .welcome }
                    Button(tr("계속할래요"), role: .cancel) {}
                }
            }
        }
        .onAppear { number = model.country.format(model.phone) }
        .onboardingFocus($isFocused)
    }

    private var countryPicker: some View {
        Menu {
            Picker(tr("국가 번호"), selection: Binding { model.country } set: { new in
                guard !isSending else { return }
                model.country = new
                model.phone = ""
                number = ""
                message = nil
            }) {
                ForEach(PhoneCountry.all) { country in
                    Text("\(country.flag) \(country.name) \(country.code)").tag(country)
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(model.country.flag)
                Text(model.country.code).font(.headline)
                Image(systemName: "chevron.down").font(.footnote.weight(.bold)).foregroundStyle(ReelBrand.accent)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 18)
            .frame(minHeight: 46)
            .contentShape(Capsule())
            .onboardingGlass(in: Capsule())
        }
        .accessibilityLabel(tr("국가 번호") + ", \(model.country.name) \(model.country.code)")
    }

    private func send(fails: Bool) {
        guard !isSending else { return }
        Task {
            isSending = true
            message = nil
            try? await Task.sleep(for: .seconds(0.9))
            isSending = false
            if fails {
                Haptic.warning()
                message = tr("문자를 보내지 못했어요. 다시 눌러 주세요.")
            } else {
                model.codeSentAt = Date()
                model.advance(from: nil)
            }
        }
    }
}

// MARK: - 인증번호

struct CodeStepView: View {
    @Environment(OnboardingModel.self) private var model
    @State private var code = ""
    @State private var isChecking = false
    @State private var message: String?
    @State private var hasResent = false
    @FocusState private var isFocused: Bool

    private let length = 6

    var body: some View {
        OnboardingPage(
            title: tr("문자 갔어요! 숫자 여섯 개요"),
            subtitle: message ?? (hasResent ? tr("문자를 다시 보냈어요!") + "\n" : "") + tr("\(model.country.format(model.phone)) 번호로 보냈어요"),
            isWarning: message != nil,
            progress: OnboardingStep.code.progress
        ) {
            VStack(spacing: 22) {
                resendButton
                OnboardingInput(placeholder: "000000", text: Binding { code } set: { new in
                    let next = String(new.plainDigits.prefix(length))
                    guard next != code else { return }
                    code = next
                    message = nil
                    // 여섯 자리가 차면 버튼을 누르지 않아도 확인한다.
                    if next.count == length { check() }
                }, tracking: 1, isFocused: $isFocused)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .accessibilityLabel(tr("인증번호 여섯 자리"))
            }
        } footer: {
            OnboardingPrimaryButton(
                title: tr("확인하기"),
                isBusy: isChecking,
                isReady: code.count == length,
                onNotReady: { message = tr("숫자 여섯 개가 다 있어야 해요") }
            ) { check() }
        }
        .onboardingBackHidden(isChecking)
        .onboardingFocus($isFocused)
    }

    private var resendButton: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = max(0, 60 - Int(context.date.timeIntervalSince(model.codeSentAt)))
            Button {
                Haptic.select()
                code = ""
                message = nil
                hasResent = true
                model.codeSentAt = Date()
            } label: {
                Text(left > 0 ? tr("\(left)초 뒤 다시 받기") : tr("문자 다시 받기"))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(left > 0 ? .secondary : .primary)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 46)
                    .contentShape(Capsule())
                    .onboardingGlass(in: Capsule())
            }
            .buttonStyle(TapStyle())
            .disabled(left > 0 || isChecking)
        }
    }

    private func check() {
        guard !isChecking, code.count == length else { return }
        let submitted = code  // 확인하는 사이에 숫자를 고쳐도 낸 번호로 판정한다
        Task {
            isChecking = true
            try? await Task.sleep(for: .seconds(0.9))
            isChecking = false
            if submitted == "000000" {
                Haptic.warning()
                code = ""
                message = tr("숫자가 달라요. 문자를 다시 봐 주세요.")
            } else {
                Haptic.success()
                model.advance(from: .code)
            }
        }
    }
}
