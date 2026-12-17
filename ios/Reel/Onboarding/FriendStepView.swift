import Contacts
import ContactsUI
import SwiftUI

// 친구 연결. 시스템 주소록 창을 그대로 쓴다: 권한을 묻지 않고, 고른 한 명의 정보만 앱에 온다.
// 초대 문자는 아직 보내지 않는다 (시연). 서버가 생기면 send()에서 초대 링크를 만든다.

struct OnboardingFriend: Equatable {
    var name: String
    var phone: String
    var photo: UIImage?
}

struct FriendStepView: View {
    @Environment(OnboardingModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var picker = ContactPicker()
    @State private var isSending = false
    @State private var warning: String?

    /// 가운데 자리에 있는 친구를 뺀, 이미 초대한 친구들
    private var others: [OnboardingFriend] { model.invited.filter { invited in model.friend.map { model.country.key($0.phone) != model.country.key(invited.phone) } ?? true } }

    var body: some View {
        OnboardingPage(title: title, subtitle: warning ?? subtitle, isWarning: warning != nil, progress: OnboardingStep.friend.progress) {
            VStack(spacing: 22) {
                // 친구를 고르면 떨어져 있던 두 자리가 하나로 이어진다.
                GlassGroup(spacing: 30) {
                    HStack(spacing: model.friend == nil ? 22 : -14) {
                        OnboardingPhoto(size: 116).padding(8).onboardingGlass(in: Circle())
                        Button(action: choose) { friendSeat }
                            .buttonStyle(TapStyle())
                            .disabled(isSending)
                            .accessibilityLabel(model.friend?.name ?? tr("주소록 열기"))
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if model.hasInvited { GlassCheck(size: 42).offset(x: -4, y: -4) }
                }
                if !others.isEmpty { invitedRow.transition(.opacity.combined(with: .scale(scale: 0.8))) }
            }
            .padding(.vertical, 8)
        } footer: {
            OnboardingButtonPair {
                Button(action: secondaryAction) { OnboardingSecondaryLabel(title: secondaryTitle) }
                    .onboardingSecondaryButton()
                    .disabled(isSending)
                OnboardingPrimaryButton(
                    title: model.hasInvited ? tr("다음") : model.friend == nil ? tr("주소록 열기") : tr("초대 보내기"),
                    showsArrow: model.hasInvited,
                    isBusy: isSending,
                    demo: model.friend == nil || model.hasInvited ? [] : [("초대 실패", { send(fails: true) })]
                ) {
                    if model.hasInvited { model.advance(from: .friend) } else if model.friend == nil { choose() } else { send(fails: false) }
                }
            }
        }
        .onboardingBackHidden(isSending)
    }

    private var title: String {
        guard let name = model.friend?.name else { return tr("누구랑 나갈래요?") }
        guard model.hasInvited else { return tr("\(name) 님이랑 한 팀 할까요?") }
        return model.invited.count > 1 ? tr("\(model.invited.count)명에게 초대장 슝!") : tr("\(name) 님에게 초대장 슝!")
    }

    private var subtitle: String {
        guard let friend = model.friend else { return tr("Reel은 친구와 둘이 한 팀이에요.\n주소록에서 한 명을 골라 주세요.") }
        guard model.hasInvited else { return tr("\(friend.phone)\n번호는 초대를 보낼 때만 써요.") }
        return model.invited.count > 1 ? tr("제일 먼저 수락한 친구랑 한 팀이에요!") : tr("친구가 수락하면 바로 한 팀이에요!")
    }

    private var secondaryTitle: String {
        if model.friend == nil { return tr("나중에") }
        if model.hasInvited { return tr("더 초대하기") }
        return model.invited.isEmpty ? tr("다시 고르기") : tr("취소")
    }

    private func secondaryAction() {
        if model.friend == nil { model.advance(from: .friend); return }
        guard !model.hasInvited, let last = model.invited.last else { choose(); return }
        // 더 초대하려다 그만두면 마지막에 초대한 친구로 돌아간다.
        warning = nil
        withAnimation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.2)) { model.friend = last }
    }

    private var invitedRow: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(others, id: \.phone) { friend in
                    VStack(spacing: 6) {
                        FriendFace(friend: friend, size: 48)
                        Text(friend.name).font(.caption.weight(.medium)).lineLimit(1).foregroundStyle(.secondary)
                    }
                    .frame(width: 64)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 8)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .defaultScrollAnchor(.center)
        .fixedSize(horizontal: others.count < 5, vertical: true)
    }

    private var friendSeat: some View {
        Group {
            if let friend = model.friend {
                FriendFace(friend: friend, size: 116)
            } else {
                Image(systemName: "plus").font(.largeTitle.weight(.medium)).foregroundStyle(.primary).frame(width: 116, height: 116)
            }
        }
        .padding(8)
        .contentShape(Circle())
        .onboardingGlass(in: Circle())
    }

    private func choose() {
        picker.present { friend in
            guard !model.isMe(friend) else {
                Haptic.warning()
                warning = tr("그건 내 번호예요! 친구를 골라 주세요.")
                return
            }
            guard !model.isInvited(friend) else {
                Haptic.warning()
                warning = tr("\(friend.name) 님은 벌써 초대했어요!")
                return
            }
            Haptic.medium()
            warning = nil
            withAnimation(reduceMotion ? nil : .spring(duration: 0.7, bounce: 0.25)) { model.friend = friend }
        }
    }

    private func send(fails: Bool) {
        guard !isSending, let friend = model.friend else { return }
        Task {
            isSending = true
            warning = nil
            try? await Task.sleep(for: .seconds(1.0))
            isSending = false
            if fails { Haptic.warning(); warning = tr("초대를 보내지 못했어요. 다시 눌러 주세요.") } else {
                Haptic.success()
                withAnimation(.spring(duration: 0.5, bounce: 0.3)) { model.invited.append(friend) }
            }
        }
    }
}

private struct FriendFace: View {
    let friend: OnboardingFriend
    let size: CGFloat

    var body: some View {
        Group {
            if let photo = friend.photo {
                Image(uiImage: photo).resizable().scaledToFill()
            } else {
                Text(friend.name.prefix(1))
                    .font(.system(size: size * 0.4, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(PersonPalette.color(at: 6))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

/// 시스템 주소록 선택 창. 전화번호가 있는 사람만 고를 수 있고, 번호가 여러 개면 시스템이 어느 번호인지 물어본다.
@MainActor
final class ContactPicker: NSObject, CNContactPickerDelegate {
    private var onPick: ((OnboardingFriend) -> Void)?

    func present(onPick: @escaping (OnboardingFriend) -> Void) {
        self.onPick = onPick
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        guard var top = window?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let picker = CNContactPickerViewController()
        picker.delegate = self
        picker.predicateForEnablingContact = NSPredicate(format: "phoneNumbers.@count > 0")
        picker.predicateForSelectionOfContact = NSPredicate(format: "phoneNumbers.@count == 1")
        picker.displayedPropertyKeys = [CNContactPhoneNumbersKey]
        top.present(picker, animated: true)
    }

    nonisolated func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) {
        finish(contact, phone: contact.phoneNumbers.first?.value.stringValue)
    }

    nonisolated func contactPicker(_ picker: CNContactPickerViewController, didSelect property: CNContactProperty) {
        finish(property.contact, phone: (property.value as? CNPhoneNumber)?.stringValue)
    }

    private nonisolated func finish(_ contact: CNContact, phone: String?) {
        guard let phone else { return }
        let name = CNContactFormatter.string(from: contact, style: .fullName) ?? phone
        let photo = (contact.imageDataAvailable ? contact.thumbnailImageData : nil).flatMap(UIImage.init(data:))
        Task { @MainActor in onPick?(OnboardingFriend(name: name, phone: phone, photo: photo)) }
    }
}
