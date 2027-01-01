import SwiftUI

// 상대 팀을 보여 주는 포스터들. 둘러보기·신청 현황·동의·매칭·만남 화면이 함께 쓴다.
//   PairPhotos: 두 사람의 사진을 나란히. 넘기는 동안 한쪽이 넓어진다.
//   TeamPoster: 사진 둘과 팀 이름. 톡 누르면 돌아서며 두 사람의 소개가 나온다.
//   FourPoster: 네 사람이 다 모인 화면(통과된 확정 화면의 모습)

// MARK: - 사진 위의 이름

/// 사진 아래쪽에 큰 글자로 바로 적는 이름과 나이. 알약이나 유리판에 담지 않고, 화면 색이 사진 아래쪽에 스며 글자가 읽힌다.
/// (2027-01-01 사용자: 사진마다 붙은 유리 이름표를 두고 "이런식의 뭔가 표시가 많은데 이거 우리 ui랑 잘 안어울려")
/// 사진 칸의 너비를 다 쓰므로, 모서리가 둥근 사진에서는 얹은 다음에 모서리를 자른다.
struct PhotoLabel: View {
    /// 비우면 아래의 한마디만 적는다.
    let name: String
    var age = 0
    var isAI = false
    var hasOtherAI = false
    /// 이름 아래에 붙는 한마디
    var line = ""
    /// 이름의 높이
    var height: CGFloat = 46
    var inset: CGFloat = 16
    @Environment(\.vibe) private var vibe

    var body: some View {
        let tone = vibe ?? .blue
        VStack(alignment: .leading, spacing: 7) {
            if isAI || hasOtherAI { Text(isAI ? tr("AI로 생성된 프로필") : tr("AI 포함")).font(.footnote.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7) }
            if !name.isEmpty { NameWord(text: age > 0 ? "\(name) \(age)" : name, height: height) }
            if !line.isEmpty { Text(line).font(.subheadline.weight(.bold)).lineLimit(3).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).transition(.opacity) }
        }
        .foregroundStyle(tone.ink)
        .padding(.horizontal, inset)
        .padding(.bottom, inset)
        .padding(.top, height)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(stops: [.init(color: tone.ground.opacity(0), location: 0), .init(color: tone.ground.opacity(0.5), location: 0.5), .init(color: tone.ground.opacity(0.82), location: 1)], startPoint: .top, endPoint: .bottom))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

/// 제 너비만큼만 자리를 차지하는 큰 글자 이름. 너무 길면 굵은 보통 글자로 쓴다.
struct NameWord: View {
    let text: String
    var height: CGFloat = 46
    @Environment(\.vibe) private var vibe

    var body: some View {
        let units = text.reduce(CGFloat(0)) { $0 + Glyph.width(String($1)) }
        if units < 9 {
            Letters(word: text, axis: .horizontal, gap: 3, isStill: true).frame(maxWidth: units * height * 0.66).frame(height: height)
        } else {
            Text(text).font(.system(size: height * 0.66, weight: .heavy)).foregroundStyle((vibe ?? .blue).ink).lineLimit(2).minimumScaleFactor(0.5)
        }
    }
}

/// 두 사람의 사진을 나란히 놓는다. lean이 -1이면 오른쪽, 1이면 왼쪽 사진이 넓어진다.
struct PairPhotos: View {
    let members: [MatchPerson]
    var lean: CGFloat = 0
    var showsNames = true
    /// 지금 한마디 하는 사람. 그 사람의 이름표가 말풍선처럼 커지며 한마디가 나온다.
    var speaker: Int?

    var body: some View {
        GeometryReader { proxy in
            // 종류를 적어 둔다. 적지 않으면 Xcode 26.6이 Double로 보고 빌드를 멈춘다.
            let shift: CGFloat = max(-1, min(1, lean)) * 0.42
            let weights: [CGFloat] = members.indices.map { $0 == 0 ? 1 + shift : 1 - shift }
            let frames = Letters.frames(count: members.count, weights: weights, axis: .horizontal, size: proxy.size, gap: VibePageMetrics.gap)
            ZStack(alignment: .topLeading) {
                ForEach(Array(members.enumerated()), id: \.element.id) { index, person in
                    face(person, speaks: speaker == index)
                        .frame(width: frames[index].width, height: frames[index].height)
                        .offset(x: frames[index].minX)
                }
            }
        }
    }

    @ViewBuilder private func face(_ person: MatchPerson, speaks: Bool) -> some View {
        if let photo = person.photo {
            VibePhoto(image: photo)
                .overlay(alignment: .bottom) {
                    if showsNames { PhotoLabel(name: person.name, age: person.age, isAI: person.isAIPhoto, hasOtherAI: person.hasOtherAIPhoto, line: speaks ? person.bio : "", height: 38) }
                }
                .clipShape(RoundedRectangle(cornerRadius: VibePageMetrics.corner, style: .continuous))
        } else {
            PersonTile(name: person.name, photo: nil, note: speaks && !person.bio.isEmpty ? person.bio : person.age > 0 ? tr("만 \(person.age)세") : "")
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
    /// 사진 아래에 팀 이름을 크게 세울지. 사진만으로 충분한 화면에서는 뺀다(뒷면과 읽어 주기에는 그대로 있다).
    var showsName = true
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
                                                                    (team.members.first(where: \.isAIPhoto) ?? team.members.first(where: \.hasOtherAIPhoto))?.aiNote ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityHint(tr("카드를 눌러 뒷면도 볼 수 있어요."))
            .accessibilityAddTraits(.isButton)
            .onChange(of: team.id) { isTurned = false }
    }

    private var face: some View {
        VStack(spacing: VibePageMetrics.gap) {
            PairPhotos(members: team.members, lean: lean).frame(minHeight: 150, maxHeight: .infinity)
            if showsName { TeamNameWord(name: team.name) }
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

extension Tone {
    /// 넘기는 줄의 색들. 이웃한 팀끼리 밝기와 색이 모두 달라서, 넘길 때마다 새 화면을 만나는 느낌이 난다.
    // 이웃한 색끼리 섞이는 도중에 겨자색이나 보라가 끼지 않는 차례다.
    private static let row: [Tone] = [.orange, .pink, .wine, .forest, .sky, .navy, .green, .blue]

    /// 넘긴 만큼(0: 첫 장, 0.5: 둘 사이)의 색
    static func at(page: CGFloat, count: Int) -> Tone {
        let page = Double(min(max(page, 0), CGFloat(max(count - 1, 0)))), index = Int(page)
        return row[index % row.count].mixed(with: row[(index + 1) % row.count], ease(page - Double(index)))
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
    static let tones: [Tone] = [.red, .orange, .teal, .green]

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
                .overlay(alignment: .bottom) {
                    PhotoLabel(name: person.name, isAI: person.isAI, line: isOpen ? [person.age > 0 ? tr("만 \(person.age)세") : "", person.line].filter { !$0.isEmpty }.joined(separator: "\n") : "", height: 34, inset: 13)
                }
                .clipShape(RoundedRectangle(cornerRadius: VibePageMetrics.corner, style: .continuous))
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
    /// 아래쪽에서 떠 있는 단추에 덮이는 높이. 있으면 사진이 칸을 꽉 채우고 이름과 소개가 단추 바로 위, 사진 위에 앉는다.
    var under: CGFloat = 0
    @Environment(\.vibe) private var vibe

    var body: some View {
        Group {
            if under > 0, let photo = person.photo { full(photo) } else { stacked.padding(.bottom, under) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([person.name, tr("만 \(person.age)세"), person.bio, person.tags.dotted(), person.aiNote].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    private func full(_ photo: UIImage) -> some View {
        let tone = vibe ?? .blue, about = ((person.age == 0 ? [] : [tr("만 \(person.age)세")]) + person.tags.prefix(4)).dotted()
        // 단추와 카드의 모서리가 같은 중심을 돈다: 단추의 반지름 28에 여백 12를 더한다.
        return VibePhoto(image: photo, corner: 40, covered: under + 150)
            .overlay(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    if !person.aiNote.isEmpty { Text(person.aiNote).font(.footnote.weight(.bold)) }
                    NameWord(text: person.name, height: 84)
                    VStack(alignment: .leading, spacing: 3) {
                        if !person.bio.isEmpty { Text(person.bio).font(.title3.weight(.bold)).fixedSize(horizontal: false, vertical: true) }
                        Text(about).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(.white)
                }
                .foregroundStyle(tone.ink)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .padding(.horizontal, 24)
                .padding(.top, 90)
                .padding(.bottom, under)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LinearGradient(stops: [.init(color: tone.ground.opacity(0), location: 0), .init(color: tone.ground.opacity(0.62), location: 0.42), .init(color: tone.ground.opacity(0.62), location: 0.74), .init(color: tone.ground.opacity(0.3), location: 1)], startPoint: .top, endPoint: .bottom))
            }
            .clipShape(RoundedRectangle(cornerRadius: 40, style: .continuous))
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: VibePageMetrics.gap) {
            if let photo = person.photo {
                VibePhoto(image: photo)
                    .overlay(alignment: .bottomLeading) {
                        if !person.aiNote.isEmpty { PhotoLabel(name: "", line: person.aiNote) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: VibePageMetrics.corner, style: .continuous))
                    .frame(minHeight: 170, maxHeight: .infinity)
            }
            TeamNameWord(name: person.name, height: person.photo == nil ? 200 : 100)
                .frame(maxHeight: person.photo == nil ? .infinity : nil)
            TextTile(title: person.bio.isEmpty ? tr("만 \(person.age)세") : person.bio,
                     detail: ((person.bio.isEmpty || person.age == 0 ? [] : [tr("만 \(person.age)세")]) + person.tags.prefix(4)).dotted(), symbol: "")
        }
    }
}

/// 아래에서 올라오는 신청 창 안의 만남 한 장: 둘러보기에서 본 그 팀의 두 사람과 언제, 어디서, 뭐 하는지.
struct MeetPoster: View {
    let team: CandidateTeam
    /// 겹치는 시간이 없어졌으면 없다.
    let terms: TeamPlan?
    var height: CGFloat = 340

    var body: some View {
        CrossedPair(members: team.members, facts: terms.map { CollageFacts(meeting: $0) } ?? CollageFacts(team))
        .frame(height: height)
        // 사진이 창의 양 끝에 닿는다.
        .padding(.horizontal, -FittedMetrics.side)
    }
}
