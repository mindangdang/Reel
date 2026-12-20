import SwiftUI

// 전화번호 → 문자 인증번호. 가입의 첫 단계다 (2026-12-18 사용자 결정).
// 배치는 사용자가 준 참고 화면을 따랐다: 가운데 큰 숫자, 그 아래 설명, 알약 버튼, 자판 바로 위 진행 막대.
// 문자 발송과 확인은 model.service가 맡는다. 시연 서비스에서는 000000만 틀린 번호로 다룬다.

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
    @Environment(OnboardingModel.self) private var model
    @State private var isSending = false
    @State private var message: String?
    @State private var number = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        OnboardingPage(
            title: tr("전화번호를 알려 주세요"),
            subtitle: message ?? tr("가입 확인에만 써요. 상대에게는 보이지 않아요."),
            isWarning: message != nil,
            progress: model.progress(.phone)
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
                title: tr("다음"),
                isBusy: isSending,
                isReady: model.country.isValid(model.phone),
                onNotReady: {
                    message = model.phone.count < model.country.digitCount ? tr("숫자 \(model.country.digitCount)개가 다 있어야 해요") : tr("010으로 시작하는 번호를 적어 주세요")
                },
                demo: model.demoChoices([("문자 보내기 실패", .failed)]) { send() }
            ) { send() }
        }
        .onboardingBackHidden(isSending)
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

    private func send() {
        guard !isSending else { return }
        Task {
            isSending = true
            message = nil
            do {
                try await model.service.sendCode(to: model.country.format(model.phone))
                isSending = false
                model.codeSentAt = Date()
                model.advance(from: .phone)
            } catch {
                isSending = false
                Haptic.warning()
                let failure = error.onboardingFailure
                message = failure == .notConnected ? failure.message : tr("문자를 보내지 못했어요. 다시 눌러 주세요.")
            }
        }
    }
}

// MARK: - 인증번호

struct CodeStepView: View {
    @Environment(OnboardingModel.self) private var model
    @State private var code = ""
    /// 받아들인 숫자. 여섯 자리를 넘긴 글자는 여기에 들어오지 않는다.
    @State private var accepted = ""
    @State private var isChecking = false
    @State private var message: String?
    @State private var hasResent = false
    @FocusState private var isFocused: Bool

    /// 인증번호 자릿수. 서버가 보내는 문자와 같아야 한다 (여섯 자리로 확정, 2026-12-20 민준님 명세 D-05에 맞춤).
    private let length = 6

    var body: some View {
        OnboardingPage(
            title: tr("문자로 온 숫자 6개를 적어요"),
            subtitle: message ?? (hasResent ? tr("문자를 다시 보냈어요!") + "\n" : "") + tr("\(model.country.format(model.phone)) 번호로 보냈어요"),
            isWarning: message != nil,
            progress: model.progress(.code)
        ) {
            VStack(spacing: 22) {
                resendButton
                OnboardingInput(placeholder: "000000", text: $code, tracking: 1, isFocused: $isFocused)
                .onChange(of: code) { _, new in
                    // 여섯 자리를 넘기거나 확인하는 동안 친 글자는 바로 지운다.
                    let next = isChecking ? accepted : String(new.plainDigits.prefix(length))
                    if next != new { code = next }
                    guard next != accepted else { return }
                    accepted = next
                    if !next.isEmpty { message = nil }
                    // 여섯 자리가 차면 버튼을 누르지 않아도 확인한다.
                    if next.count == length { check() }
                }
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .accessibilityLabel(tr("인증번호 여섯 자리"))
            }
        } footer: {
            OnboardingPrimaryButton(
                title: tr("확인하기"),
                isBusy: isChecking,
                isReady: accepted.count == length,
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
                Task {
                    do { try await model.service.sendCode(to: model.country.format(model.phone)) } catch {
                        let failure = error.onboardingFailure
                        message = failure == .notConnected ? failure.message : tr("문자를 보내지 못했어요. 다시 눌러 주세요.")
                    }
                }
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
        guard !isChecking, accepted.count == length else { return }
        // 작업을 만들기 전에 켠다. 자동 확인과 버튼이 같은 순간에 겹쳐도 한 번만 확인한다.
        isChecking = true
        let sent = accepted
        Task {
            do {
                try await model.service.checkCode(sent, for: model.country.format(model.phone))
                isChecking = false
                Haptic.success()
                model.advance(from: .code)
            } catch {
                isChecking = false
                Haptic.warning()
                code = ""
                let failure = error.onboardingFailure
                message = failure == .wrongCode ? tr("숫자가 달라요. 문자를 다시 봐 주세요.") : failure.message
            }
        }
    }
}

// MARK: - 생일 (전화번호 인증으로 가입하는 길에서만)

/// PASS를 거치지 않으면 나이를 알 수 없어서 생일을 묻는다. 본인이 적는 값이라 확인된 나이는 아니다.
struct BirthStepView: View {
    @Environment(OnboardingModel.self) private var model
    @State private var date = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2000, month: 1, day: 1)) ?? .now
    @State private var isUnderage = false
    /// 날짜를 한 번이라도 골라야 넘어간다. 미리 놓인 날짜 그대로 "다음"만 눌러 지나가지 않게 한다.
    @State private var didPick = false
    @State private var asksToPick = false

    var body: some View {
        OnboardingPage(
            title: tr("생일을 알려 주세요"),
            subtitle: isUnderage ? tr("Reel은 만 19세부터 쓸 수 있어요.") : asksToPick ? tr("생일을 골라 주세요.") : tr("상대에게는 나이만 보여요."),
            isWarning: isUnderage || asksToPick,
            progress: model.progress(.birth)
        ) {
            DatePicker("", selection: $date, in: ...Date.now, displayedComponents: .date)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: 340)
                .onChange(of: date) { isUnderage = false; asksToPick = false; didPick = true }
                .accessibilityLabel(tr("생일"))
        } footer: {
            OnboardingPrimaryButton(title: tr("다음"), isReady: didPick, onNotReady: { asksToPick = true }) {
                if model.setBirth(date) {
                    model.advance(from: .birth)
                } else {
                    Haptic.warning()
                    withAnimation(.rState) { isUnderage = true }
                }
            }
        }
        .onAppear { if let saved = model.birthDate { date = saved; didPick = true } }
    }
}
