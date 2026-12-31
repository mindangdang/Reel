import SwiftUI

// 상대 팀을 보여 주는 포스터들. 둘러보기·신청 현황·동의·매칭·만남 화면이 함께 쓴다.
//   PairPhotos: 두 사람의 사진을 나란히. 넘기는 동안 한쪽이 넓어진다.
//   TeamPoster: 사진 둘과 팀 이름. 톡 누르면 돌아서며 두 사람의 소개가 나온다.
//   PosterDeck: 포스터를 옆으로 넘기는 줄. 넘기는 만큼 화면 색도 함께 옮겨 간다.
//   FourPoster: 네 사람이 다 모인 화면(통과된 확정 화면의 모습)

// MARK: - 사진 위의 이름표

struct PhotoLabel: View {
    let name: String
    var age = 0
    var isAI = false
    var hasOtherAI = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if isAI || hasOtherAI {
                Text(isAI ? tr("AI로 생성된 프로필") : tr("AI 포함"))
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 10)
                    .frame(minHeight: 24)
                    .modifier(ClearGlass(shape: Capsule(), isInteractive: false, shade: 0.34))
            }
            HStack(spacing: 5) {
                Text(name).fontWeight(.semibold)
                if age > 0 { Text(verbatim: "\(age)").fontWeight(.medium) }
            }
            .font(.subheadline)
            .padding(.horizontal, 13)
            .frame(minHeight: 32)
            .modifier(ClearGlass(shape: Capsule(), isInteractive: false, shade: 0.34))
        }
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

/// 두 사람의 사진을 나란히 놓는다. lean이 -1이면 오른쪽, 1이면 왼쪽 사진이 넓어진다.
struct PairPhotos: View {
    let members: [MatchPerson]
    var lean: CGFloat = 0
    var showsNames = true

    var body: some View {
        GeometryReader { proxy in
            // 종류를 적어 둔다. 적지 않으면 Xcode 26.6이 Double로 보고 빌드를 멈춘다.
            let shift: CGFloat = max(-1, min(1, lean)) * 0.42
            let weights: [CGFloat] = members.indices.map { $0 == 0 ? 1 + shift : 1 - shift }
            let frames = Letters.frames(count: members.count, weights: weights, axis: .horizontal, size: proxy.size, gap: VibePageMetrics.gap)
            ZStack(alignment: .topLeading) {
                ForEach(Array(members.enumerated()), id: \.element.id) { index, person in
                    face(person)
                        .frame(width: frames[index].width, height: frames[index].height)
                        .offset(x: frames[index].minX)
                }
            }
        }
    }

    @ViewBuilder private func face(_ person: MatchPerson) -> some View {
        if let photo = person.photo {
            VibePhoto(image: photo)
                .overlay(alignment: .bottomLeading) {
                    if showsNames { PhotoLabel(name: person.name, age: person.age, isAI: person.isAIPhoto, hasOtherAI: person.hasOtherAIPhoto).padding(9) }
                }
        } else {
            PersonTile(name: person.name, photo: nil, note: person.age > 0 ? tr("만 \(person.age)세") : "")
        }
    }
}

/// 팀 이름을 큰 글자로. 두 낱말이면 두 줄로 나누고, 길면 굵은 보통 글자로 쓴다.
struct TeamNameWord: View {
    let name: String
    /// 한 줄의 높이
    var height: CGFloat = 88

    static func rows(_ name: String) -> [String] {
        let words = name.split(separator: " ").map(String.init)
        if name.filter({ $0 != " " }).count <= 6 { return [words.joined()] }
        return words.count == 2 && words.allSatisfy { $0.count <= 7 } ? words : []
    }

    var body: some View {
        let rows = Self.rows(name)
        if rows.isEmpty {
            Text(name).font(.system(size: 36, weight: .bold)).lineLimit(2).minimumScaleFactor(0.6).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: height * 0.8)
        } else {
            VStack(spacing: VibePageMetrics.gap) {
                ForEach(rows.indices, id: \.self) { index in
                    Letters(word: rows[index], axis: .horizontal, gap: 5, isStill: true).frame(height: rows.count > 1 ? height * 0.78 : height)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

// MARK: - 팀 포스터

/// 두 사람의 사진과 팀 이름. 톡 누르면 돌아서며 두 사람의 소개와 약속이 나온다.
struct TeamPoster: View {
    let team: CandidateTeam
    var lean: CGFloat = 0
    /// 아래에 붙는 만남 조건: 굵은 줄과 작은 줄
    var terms: (title: String, detail: String)?
    /// 끝난 일이면 색을 뺀다.
    var isOver = false
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var isTurned = false

    var body: some View {
        FlipCard(angle: isTurned ? 180 : 0, front: TeamStory(team: team), back: face)
            .saturation(isOver ? 0.15 : 1)
            .contentShape(Rectangle())
            .onTapGesture {
                Haptic.light()
                withAnimation(calm ? nil : .timingCurve(0.45, 0, 0.2, 1, duration: 0.85)) { isTurned.toggle() }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isTurned ? TeamStory.reading(team) : [team.name, team.members.map { $0.age > 0 ? "\($0.name) \($0.age)" : $0.name }.dotted(), terms?.title ?? "", terms?.detail ?? "",
                                                                    team.members.contains(where: \.isAIPhoto) ? tr("AI로 생성된 프로필") : ""].filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityHint(tr("카드를 눌러 뒷면도 볼 수 있어요."))
            .accessibilityAddTraits(.isButton)
            .onChange(of: team.id) { isTurned = false }
    }

    private var face: some View {
        VStack(spacing: VibePageMetrics.gap) {
            PairPhotos(members: team.members, lean: lean).frame(minHeight: 150, maxHeight: .infinity)
            TeamNameWord(name: team.name)
            if let terms { TextTile(title: terms.title, detail: terms.detail, symbol: "info") }
        }
    }
}

/// 포스터의 뒷면: 두 사람의 소개와 이 팀이 올린 약속. 밝게 찬 판에 짙은 글자다.
private struct TeamStory: View {
    let team: CandidateTeam
    @Environment(\.vibe) private var vibe

    static func reading(_ team: CandidateTeam) -> String {
        ([team.reason ?? team.intro] + team.members.map { "\($0.name), \($0.bio), \($0.tags.dotted())" } + [team.plan?.whenText ?? "", team.activities.dotted(), Districts.shown(team.area)])
            .filter { !$0.isEmpty }.joined(separator: ". ")
    }

    var body: some View {
        let tone = vibe ?? .green
        GeometryReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                let line = team.reason ?? team.intro
                if !line.isEmpty { Text(line).font(.title3.weight(.bold)).fixedSize(horizontal: false, vertical: true) }
                ForEach(team.members) { person in
                    HStack(alignment: .top, spacing: 13) {
                        VibePhoto(image: person.photo, corner: 24).frame(width: proxy.size.width * 0.31, height: max(96, min(150, proxy.size.height * 0.25)))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: person.age > 0 ? "\(person.name) \(person.age)" : person.name).font(.title3.weight(.bold))
                            if person.isAIPhoto || person.hasOtherAIPhoto { Text(person.isAIPhoto ? tr("AI 사진") : tr("AI 포함")).font(.caption.weight(.semibold)).opacity(0.8) }
                            if !person.bio.isEmpty { Text(person.bio).font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true) }
                            if !person.tags.isEmpty { Text(person.tags.prefix(4).dotted()).font(.footnote.weight(.medium)).opacity(0.8) }
                        }
                    }
                }
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 10) {
                    if let when = team.plan?.whenText { row(tr("언제"), when) } else if !team.days.isEmpty { row(tr("되는 날"), dayList(team.days)) }
                    if !team.activities.isEmpty { row(tr("하고 싶은 것"), team.activities.dotted()) }
                    if !team.area.isEmpty { row(tr("동네"), Districts.shown(team.area)) }
                }
            }
            .padding(22)
            .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .topLeading)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(tone.deep)
        .background(tone.ink)
        .clipShape(RoundedRectangle(cornerRadius: VibePageMetrics.corner, style: .continuous))
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func row(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.footnote.weight(.semibold)).opacity(0.8)
            Text(text).font(.headline.weight(.bold)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - 넘겨 보는 줄

/// 팀 포스터를 옆으로 넘겨 본다. 옆 포스터가 가장자리에 살짝 걸쳐 있어서 넘길 수 있다는 것이 보인다.
struct PosterDeck: View {
    let teams: [CandidateTeam]
    /// 지금 가운데 있는 팀
    @Binding var shown: String?
    /// 목록에서 팀이 빠진 횟수. 바뀔 때마다 줄을 새로 만든다(CardDeck과 같은 까닭).
    let cuts: Int
    /// 옆으로 넘긴 정도 (0: 첫 팀, 1: 둘째 팀 …)
    @Binding var page: CGFloat
    let terms: (CandidateTeam) -> (title: String, detail: String)?
    /// 끝에 가까워졌다. 다음 묶음을 부를 때다.
    let onNearEnd: @MainActor () async -> Void

    /// 옆 포스터가 걸쳐 보이는 폭
    private let peek: CGFloat = 18
    private let gap: CGFloat = 9

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width - 2 * (teams.count > 1 ? peek + gap : VibePageMetrics.edge)
            let cut = cuts
            ScrollViewReader { scroller in
                ScrollView(.horizontal) {
                    HStack(spacing: gap) {
                        ForEach(Array(teams.enumerated()), id: \.element.id) { index, team in
                            let away = CGFloat(index) - page
                            Group {
                                if abs(away) < 2.6 { TeamPoster(team: team, lean: away, terms: terms(team)) } else { Color.clear }
                            }
                            .frame(width: width, height: proxy.size.height)
                            .opacity(Double(1 - min(1, abs(away)) * 0.35))
                            // 옆에 걸친 포스터는 손을 받지 않는다. 그 자리를 끌면 그대로 넘어간다.
                            .allowsHitTesting(abs(away) < 0.5)
                            .accessibilityHidden(abs(away) >= 0.5)
                            .id(team.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
                .scrollPosition(id: Binding { shown } set: { if cut == cuts { shown = $0 } })
                .contentMargins(.horizontal, (proxy.size.width - width) / 2, for: .scrollContent)
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                .modifier(PageReader(page: Binding { page } set: { if cut == cuts { page = $0 } }, step: width + gap))
                .onAppear {
                    page = CGFloat(teams.firstIndex { $0.id == shown } ?? 0)
                    if let shown, shown != teams.first?.id { scroller.scrollTo(shown, anchor: .center) }
                }
                .id(cut)
                .onChange(of: cuts) { page = CGFloat(teams.firstIndex { $0.id == shown } ?? 0) }
                .onChange(of: [shown ?? ""] + teams.map(\.id), initial: true) {
                    // 넘긴 정도를 읽지 못하는 iOS 17에서는 멈춘 자리만 안다.
                    if #unavailable(iOS 18.0), let index = teams.firstIndex(where: { $0.id == shown }) {
                        withAnimation(.smooth(duration: 0.5)) { page = CGFloat(index) }
                    }
                }
            }
        }
        .task(id: [shown ?? ""] + teams.map(\.id)) {
            guard let index = teams.firstIndex(where: { $0.id == shown }), index >= teams.count - 2 else { return }
            await onNearEnd()
        }
    }

    /// 지금 눈에 보이는 팀. 아래 단추는 이 팀에 신청하므로 실제로 멈춰 있는 자리를 먼저 믿는다.
    static func current(in teams: [CandidateTeam], page: CGFloat, shown: String?) -> CandidateTeam? {
        if #available(iOS 18.0, *), !teams.isEmpty { return teams[min(max(Int(page.rounded()), 0), teams.count - 1)] }
        return teams.first { $0.id == shown } ?? teams.first
    }
}

extension Tone {
    /// 넘기는 줄의 색들. 이웃한 색끼리는 색상각 줄 위에서도 이웃이라, 넘기는 동안 고운 색만 지나간다.
    private static let row: [Tone] = [.green, .teal, .blue, .violet, .rose, .violet, .blue, .teal]

    /// 넘긴 만큼(0: 첫 장, 0.5: 둘 사이)의 색
    static func at(page: CGFloat, count: Int) -> Tone {
        let page = Double(min(max(page, 0), CGFloat(max(count - 1, 0)))), index = Int(page), part = ease(page - Double(index))
        let a = row[index % row.count], b = row[(index + 1) % row.count]
        var mixed = a
        mixed.hue += (b.hue - a.hue) * part
        mixed.i += (b.i - a.i) * part
        return mixed
    }
}

// MARK: - 네 사람

/// 네 사람이 다 모였다. 사진과 양옆 큰 글자가 한 장의 고무판 위에 있어서, 사람을 누르면 그 높이의 사진과 글자가 함께 늘어나고
/// 화면도 그 사람의 색으로 물든다. 2026-12-30에 통과된 확정 화면의 모습이다.
struct FourPoster: View {
    struct Person: Identifiable, Equatable {
        let id: String
        var name: String
        var age: Int
        var line: String
        var photo: UIImage?
        var isAI = false
    }

    let people: [Person]
    /// 양옆의 큰 글자: 날짜와, 요일·시각
    let left: String
    let right: String
    @Binding var chosen: Int?
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.vibe) private var vibe

    /// 사람마다의 색
    static let tones: [Tone] = [.rose, .violet, .teal, .green]

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size, gap = VibePageMetrics.gap, side = size.width * 0.195, middle = size.width - side * 2 - 24
            let rest = Letters.frames(count: people.count, weights: [], axis: .vertical, size: size, gap: gap)
            let rows = Letters.frames(count: people.count, weights: people.indices.map { chosen == $0 ? 2.5 : 1 }, axis: .vertical, size: size, gap: gap)
            ZStack(alignment: .topLeading) {
                column(left, x: 0, width: side, size: size, rest, rows)
                column(right, x: size.width - side, width: side, size: size, rest, rows)
                ForEach(Array(people.enumerated()), id: \.element.id) { index, person in
                    tile(person, isOpen: chosen == index)
                        .opacity(chosen == nil || chosen == index ? 1 : 0.7)
                        .frame(width: middle, height: rows[index].height)
                        .rise(Double(index) / 3, distance: 92)
                        .offset(x: side + 12, y: rows[index].minY)
                }
            }
            // 칸들을 offset으로 옮겨 놓아서, 크기를 정해 주지 않으면 맨 위 칸 높이만큼만 눌린다.
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .onTapGesture { tap($0.y, rows) }
            .simultaneousGesture(scrub(size.height))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityRepresentation {
            VStack {
                Text(verbatim: left + " " + right)
                ForEach(Array(people.enumerated()), id: \.element.id) { index, person in
                    Button([person.name, person.age > 0 ? tr("만 \(person.age)세") : "", person.line, person.isAI ? tr("AI로 생성된 프로필") : ""].filter { !$0.isEmpty }.joined(separator: ", ")) { choose(chosen == index ? nil : index) }
                        .accessibilityAddTraits(chosen == index ? .isSelected : [])
                }
            }
        }
    }

    private func column(_ word: String, x: CGFloat, width: CGFloat, size: CGSize, _ rest: [CGRect], _ rows: [CGRect]) -> some View {
        let cells = word.map(String.init), gap = VibePageMetrics.gap
        let own = Letters.frames(count: cells.count, weights: [], axis: .vertical, size: size, gap: gap)
        return ForEach(cells.indices, id: \.self) { i in
            let from = i == 0 ? 0 : Self.warp(own[i].minY - gap / 2, rest, rows) + gap / 2
            let to = i == cells.count - 1 ? size.height : Self.warp(own[i + 1].minY - gap / 2, rest, rows) - gap / 2
            BigLetter(text: cells[i])
                .frame(width: width, height: max(10, to - from))
                .rise(Double(i) / Double(max(cells.count - 1, 1)))
                .offset(x: x, y: from)
        }
        .foregroundStyle((vibe ?? .blue).ink)
    }

    /// 가만히 있을 때의 높이가 지금은 어디로 갔는지. 글자도 사진과 같은 고무판 위에 있게 한다.
    private static func warp(_ y: CGFloat, _ rest: [CGRect], _ now: [CGRect]) -> CGFloat {
        for i in rest.indices where y <= rest[i].maxY + VibePageMetrics.gap / 2 || i == rest.count - 1 {
            return now[i].minY + (y - rest[i].minY) / max(rest[i].height, 1) * now[i].height
        }
        return y
    }

    @ViewBuilder private func tile(_ person: Person, isOpen: Bool) -> some View {
        if let photo = person.photo {
            VibePhoto(image: photo)
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(person.name).fontWeight(.semibold)
                            if isOpen, person.age > 0 { Text(verbatim: "\(person.age)").fontWeight(.medium).transition(.opacity) }
                        }
                        if isOpen, !person.line.isEmpty { Text(person.line).fontWeight(.medium).lineLimit(3).fixedSize(horizontal: false, vertical: true).transition(.opacity) }
                        if person.isAI { Text(isOpen ? tr("AI로 생성된 프로필") : tr("AI 사진")).font(.caption2.weight(.semibold)) }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .modifier(ClearGlass(shape: RoundedRectangle(cornerRadius: 17, style: .continuous), isInteractive: false, shade: 0.34))
                    .padding(8)
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                }
        } else {
            PersonTile(name: person.name, photo: nil, note: isOpen ? person.line : "")
        }
    }

    // MARK: 손

    /// 톡 누르면 그 사람이 열리고, 다시 누르면 닫힌다.
    private func tap(_ y: CGFloat, _ rows: [CGRect]) {
        let index = rows.lastIndex { $0.minY <= y } ?? 0
        choose(chosen == index ? nil : index)
    }

    /// 누른 채 위아래로 끌면 네 사람을 훑는다.
    private func scrub(_ height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { choose(min(people.count - 1, max(0, Int($0.location.y / max(height, 1) * CGFloat(people.count))))) }
    }

    private func choose(_ index: Int?) {
        guard index != chosen else { return }
        Haptic.select()
        withAnimation(calm ? .easeOut(duration: 0.2) : .spring(response: 0.95, dampingFraction: 1)) { chosen = index }
    }
}

// MARK: - 한 사람

/// 상대 팀 한 사람의 포스터: 사진이 가득하고, 이름이 큰 글자로, 그 아래에 한마디와 관심사가 있다.
struct MemberPoster: View {
    let person: MatchPerson

    var body: some View {
        VStack(alignment: .leading, spacing: VibePageMetrics.gap) {
            if let photo = person.photo {
                VibePhoto(image: photo)
                    .overlay(alignment: .bottomLeading) {
                        if person.isAIPhoto || person.hasOtherAIPhoto {
                            Text(person.isAIPhoto ? tr("AI로 생성된 프로필") : tr("AI 포함"))
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 13)
                                .frame(minHeight: 32)
                                .modifier(ClearGlass(shape: Capsule(), isInteractive: false, shade: 0.34))
                                .padding(10)
                        }
                    }
                    .frame(minHeight: 170, maxHeight: .infinity)
            }
            TeamNameWord(name: person.name, height: person.photo == nil ? 200 : 100)
                .frame(maxHeight: person.photo == nil ? .infinity : nil)
            TextTile(title: person.bio.isEmpty ? tr("만 \(person.age)세") : person.bio,
                     detail: ((person.bio.isEmpty || person.age == 0 ? [] : [tr("만 \(person.age)세")]) + person.tags.prefix(4)).dotted(), symbol: "")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([person.name, tr("만 \(person.age)세"), person.bio, person.tags.dotted(), person.isAIPhoto ? tr("AI로 생성된 프로필") : ""].filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

/// 만남 조건을 큰 글자와 한 칸으로: 언제, 어디서, 뭐 하는지.
struct TermsPoster: View {
    let terms: TeamPlan

    var body: some View {
        VStack(spacing: VibePageMetrics.gap) {
            Letters(word: terms.bigWhen, axis: .horizontal).frame(height: 92)
            TextTile(title: terms.whenText ?? "", detail: terms.whereAndWhat, symbol: "")
        }
    }
}
