import SwiftUI

/// 오늘부터 두 주의 날들. 약속의 날을 고를 때, 날짜를 팀원에게 맡기는 방장이 안 되는 날을 뺄 때, 맡은 팀원이 날을 고를 때 함께 쓴다.
struct DayGrid: View {
    /// 누를 수 있는 날들. 나머지는 흐리다.
    let open: Set<Date>
    let picked: Set<Date>
    let onPick: (Date) -> Void
    @Environment(\.vibe) private var vibe

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 7), spacing: 5) {
            ForEach(Array(TeamPlan.choices().enumerated()), id: \.element) { index, day in
                cell(day, isToday: index == 0).rise(index < 7 ? 0.4 : 0.55)
            }
        }
        // 칸 크기가 정해져 있어서, 글자를 아주 크게 쓰는 설정에서는 숫자가 잘리지 않을 만큼만 커진다.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func cell(_ day: Date, isToday: Bool) -> some View {
        let isOn = picked.contains(day), isOpen = open.contains(day)
        return Button { onPick(day) } label: {
            let tone = vibe ?? .blue, shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
            VStack(spacing: 4) {
                // 첫 칸이 오늘이다. 오늘이 며칠인지 여기서 보인다 (2026-12-20 밤 사용자 요청).
                Text(isToday ? tr("오늘") : day.formatted(.inApp.weekday(.narrow)))
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(verbatim: "\(Calendar.current.component(.day, from: day))")
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
            }
            .padding(.horizontal, 2)
            .foregroundStyle(isOn ? tone.deep : .white)
            .frame(maxWidth: .infinity, minHeight: 78)
            .background(isOn ? tone.ink : tone.well, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(TapStyle(scale: 0.94, hasHaptic: false, bounce: 0))
        .disabled(!isOpen)
        .opacity(isOpen ? 1 : 0.35)
        .accessibilityLabel(day.formatted(.inApp.month().day().weekday(.wide)))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
