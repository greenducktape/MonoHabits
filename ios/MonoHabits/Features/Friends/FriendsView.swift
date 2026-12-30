import SwiftUI

struct FriendsView: View {
    @Environment(AppModel.self) private var model
    @State private var invite: InviteLink?
    @State private var creatingInvite = false
    @State private var selected: FriendSummary?
    @State private var confirmRemove: FriendSummary?

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "Friends") {
                Text("\(model.friends.count)").font(.mono(11)).foregroundStyle(Brand.muted)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    inviteBlock.padding(.top, 18)

                    SectionTitle(text: "Today").padding(.top, 30)
                    if !model.friendsLoaded && model.friends.isEmpty {
                        PulsingLabel().frame(maxWidth: .infinity).padding(.vertical, 50)
                    } else if model.friends.isEmpty {
                        Text("No friends yet.").font(.display(26)).tracking(-1)
                        .foregroundStyle(Brand.ink)
                        .padding(.vertical, 24)
                    } else {
                        ForEach(model.friends) { f in
                            friendRow(f)
                                .contentShape(Rectangle())
                                .onTapGesture { selected = f }
                                .onLongPressGesture { confirmRemove = f }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 40)
            }
            .refreshable { await model.loadFriends() }
        }
        .background(Brand.paper)
        .task { await model.loadFriends() }
        .sheet(item: $selected) { FriendDetailView(friend: $0) }
        .confirmationDialog("Remove \(confirmRemove?.name ?? "")?", isPresented: Binding(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } }), titleVisibility: .visible, presenting: confirmRemove) { f in
            Button("Remove friend", role: .destructive) { Task { await model.removeFriend(f) } }
        } message: { _ in
            Text("You'll stop seeing each other's progress.")
        }
    }

    // MARK: - Invite

    private var inviteBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Run together.")
                .font(.display(34)).tracking(-1.5)
            Text("Friends see your progress. You see theirs.")
                .font(.sans(15)).foregroundStyle(Brand.muted)
            if let invite, let url = URL(string: invite.url) {
                ShareLink(item: url, subject: Text("Run with me on \(AppInfo.name)"),
                          message: Text("Follow my habits on \(AppInfo.name):")) {
                    Text("Share invite link").frame(maxWidth: .infinity)
                }
                .buttonStyle(.brutal(model.palette.accentColor, model.palette.onAccent))
                Text(invite.url).font(.mono(9)).foregroundStyle(Brand.muted).textSelection(.enabled)
            } else {
                Button {
                    creatingInvite = true
                    Task {
                        defer { creatingInvite = false }
                        do { invite = try await APIClient.shared.inviteLink() } catch { model.handle(error) }
                    }
                } label: { Text(creatingInvite ? "Creating…" : "Create invite link") }
                .buttonStyle(.brutal)
                .disabled(creatingInvite)
            }
        }
        .foregroundStyle(Brand.ink)
    }

    // MARK: - Row

    private func friendRow(_ f: FriendSummary) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text(f.name).font(.sans(19, weight: .heavy)).tracking(-0.4)
                Spacer()
                (Text("\(f.today.done)").foregroundColor(Brand.ink) + Text("/\(f.today.total)").foregroundColor(Brand.skippedStrong))
                    .font(.display(22)).tracking(-1)
            }
            HStack(spacing: 10) {
                // last 7 days as a mini band in the user's palette
                HStack(spacing: 0) {
                    ForEach(Array(f.last7.enumerated()), id: \.offset) { _, v in
                        Rectangle().fill(model.palette.color(for: v, tracked: v > 0)).frame(height: 8)
                    }
                }
                .frame(width: 112)
                Text("7 DAYS").font(.mono(8)).foregroundStyle(Brand.muted)
                Spacer()
                Text("STREAK \(f.currentStreak)").font(.mono(9, weight: .bold)).foregroundStyle(model.palette.accentColor)
                Text("\(f.completionRate)%").font(.mono(9)).foregroundStyle(Brand.muted)
            }
            // today's progress as a lane bar
            ZStack(alignment: .leading) {
                Rectangle().fill(Brand.hairline).frame(height: 1)
                Rectangle().fill(model.palette.accentColor).frame(height: 4)
                    .scaleEffect(x: f.today.total > 0 ? Double(f.today.done) / Double(f.today.total) : 0, y: 1, anchor: .leading)
            }
            .frame(height: 4)
        }
        .foregroundStyle(Brand.ink)
        .padding(.vertical, 14)
        .rule()
    }
}

// MARK: - Friend detail (read-only)

struct FriendDetailView: View {
    let friend: FriendSummary
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var detail: FriendDetail?
    @State private var failed = false
    @State private var showPunch = false
    @State private var confirmBlock = false
    @State private var reporting = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Eyebrow(text: "Friend")
                    Text(friend.name).font(.display(30)).tracking(-1.2)
                }
                Spacer()
                Menu {
                    Button(role: .destructive) { reporting = true } label: { Label("Report", systemImage: "exclamationmark.bubble") }
                    Button(role: .destructive) { confirmBlock = true } label: { Label("Block", systemImage: "hand.raised") }
                    Button(role: .destructive) {
                        Task { await model.removeFriend(friend); dismiss() }
                    } label: { Label("Remove friend", systemImage: "person.badge.minus") }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 17, weight: .medium)).frame(width: 36, height: 36)
                }
                .accessibilityLabel("More")
                .accessibilityIdentifier("friendMenu")
                Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 17, weight: .medium)) }
                    .accessibilityLabel("Close")
            }
            .foregroundStyle(Brand.ink)
            .padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 12)
            .confirmationDialog("Block \(friend.name)?", isPresented: $confirmBlock, titleVisibility: .visible) {
                Button("Block", role: .destructive) { Task { await model.blockFriend(friend, reason: nil); dismiss() } }
            } message: {
                Text("You'll stop seeing each other and they can't punch you or add you again.")
            }
            .confirmationDialog("Report \(friend.name)", isPresented: $reporting, titleVisibility: .visible) {
                ForEach([String(localized: "Offensive habit names"), String(localized: "Harassing punches"),
                         String(localized: "Spam or fake account"), String(localized: "Something else")], id: \.self) { r in
                    Button(r, role: .destructive) { Task { await model.blockFriend(friend, reason: r); dismiss() } }
                }
            } message: {
                Text("They'll also be blocked. We review reports within 24 hours.")
            }
            .rule(Brand.ink)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let d = detail {
                        let summary = StatsSummary(d.stats)
                        punchButton.padding(.top, 14)
                        if let week = d.week, !week.habits.isEmpty { weekGrid(week) }
                        RacetrackView(year: Day.calendar.component(.year, from: Date()), summary: summary, palette: model.palette) { _ in }
                            .frame(height: 440)
                            .padding(.top, 8)
                        SectionTitle(text: "Numbers").padding(.top, 18)
                        row("Current streak", "\(summary.currentStreak)", accent: true)
                        row("Best streak", "\(summary.longestStreak)")
                        row("Completion", "\(d.stats.completionRate)%")
                        row("Perfect days", "\(summary.perfectDays)")

                        // Same rule as Today: scheduled or logged; counted unless skipped / not started.
                        let due = d.habits.filter { $0.started && ($0.isDue(on: Date()) || $0.status != nil) }
                        let counted = d.habits.due(on: Date())
                        SectionTitle(text: "Today · \(counted.filter { $0.isDone(on: Date()) }.count)/\(counted.count)").padding(.top, 26)
                        ForEach(Array(due.enumerated()), id: \.element.id) { i, h in
                            HabitRow(habit: h, lane: i + 1, showSchedule: false) {}
                                .allowsHitTesting(false)
                        }
                    } else if failed {
                        Text("Couldn't load \(friend.name).").font(.sans(16)).padding(.vertical, 40)
                    } else {
                        PulsingLabel().frame(maxWidth: .infinity).padding(.vertical, 80)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 40)
            }
        }
        .background(Brand.paper)
        .presentationDetents([.large])
        .presentationCornerRadius(0)
        .presentationBackground(Brand.paper)
        .task {
            do { detail = try await APIClient.shared.friend(friend.id, on: Day.todayKey) } catch { failed = true }
        }
        .sheet(isPresented: $showPunch) { PunchSheet(friend: friend) }
    }

    /// Punches unlock once you've done half of your own day.
    private var punchButton: some View {
        let p = model.todayProgress
        let unlocked = p.total > 0 && p.done * 2 >= p.total
        return VStack(alignment: .leading, spacing: 6) {
            Button { showPunch = true } label: { Text("👊 Send punch") }
                .buttonStyle(.brutal(model.palette.accentColor, model.palette.onAccent))
                .disabled(!unlocked)
                .opacity(unlocked ? 1 : 0.35)
            if !unlocked {
                Text("Do half of your own habits today to unlock (\(p.done)/\(p.total)).")
                    .font(.mono(9)).foregroundStyle(Brand.muted)
            }
        }
    }

    /// Last 7 days × habits: filled = done, red = missed / slipped, dashed = skipped, blank = not counted.
    private func weekGrid(_ week: FriendWeek) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: "Week").padding(.top, 26)
            HStack(spacing: 4) {
                Spacer()
                ForEach(week.days, id: \.self) { key in
                    Text(Day.date(key).map { Schedule.shortNames[Day.weekdayIndex($0)] } ?? "")
                        .font(.mono(9)).foregroundStyle(Brand.muted).frame(width: 22)
                }
            }
            .padding(.vertical, 6)
            ForEach(week.habits) { row in
                HStack(spacing: 4) {
                    HStack(spacing: 4) {
                        if row.kind == .avoid { Image(systemName: "nosign").font(.system(size: 10)).foregroundStyle(Brand.muted) }
                        Text(verbatim: row.title).font(.sans(14)).lineLimit(1)
                        if row.period == .week { Text("/WK").font(.mono(8)).foregroundStyle(Brand.muted) }
                    }
                    Spacer(minLength: 6)
                    ForEach(Array(row.days.enumerated()), id: \.offset) { _, o in
                        cell(o, avoid: row.kind == .avoid)
                    }
                }
                .foregroundStyle(Brand.ink)
                .padding(.vertical, 7)
                .rule()
            }
        }
    }

    @ViewBuilder
    private func cell(_ o: FriendWeek.Outcome, avoid: Bool) -> some View {
        switch o {
        case .done: Rectangle().fill(model.palette.accentColor.opacity(avoid ? 0.45 : 1)).frame(width: 22, height: 22)
        case .missed: Rectangle().fill(avoid ? Brand.red : Brand.empty).frame(width: 22, height: 22)
                .overlay(Rectangle().strokeBorder(avoid ? .clear : Brand.red, lineWidth: 1))
        case .skipped: Rectangle().strokeBorder(Brand.skippedStrong, style: StrokeStyle(lineWidth: 1, dash: [2, 2])).frame(width: 22, height: 22)
        case .off: Color.clear.frame(width: 22, height: 22)
        }
    }

    private func row(_ label: LocalizedStringKey, _ value: String, accent: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.sans(16, weight: .medium))
            Spacer()
            Text(value).font(.display(24)).tracking(-1)
                .foregroundStyle(accent ? model.palette.accentColor : Brand.ink)
        }
        .foregroundStyle(Brand.ink)
        .padding(.vertical, 11)
        .rule()
    }
}

// MARK: - Punch: pick one of five prewritten pushes

struct PunchSheet: View {
    let friend: FriendSummary
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var sending: Punch?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Eyebrow(text: "Punch \(friend.name)").padding(.bottom, 12)
            ForEach(Punch.allCases) { p in
                Button {
                    sending = p
                    Task {
                        if await model.sendPunch(to: friend, p) { dismiss() }
                        sending = nil
                    }
                } label: {
                    HStack {
                        Text(verbatim: "👊 " + p.preview).font(.sans(16)).multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        if sending == p { ProgressView() }
                    }
                    .foregroundStyle(Brand.ink)
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                }
                .buttonStyle(DimPressStyle())
                .disabled(sending != nil)
                .rule()
            }
        }
        .padding(22)
        .background(Brand.paper)
        .presentationDetents([.medium])
        .presentationCornerRadius(0)
        .presentationBackground(Brand.paper)
        .sensoryFeedback(.impact(weight: .heavy), trigger: sending)
    }
}

// MARK: - Accepting an invite (opened from a link)

struct InviteSheet: View {
    let invite: AppModel.InviteRef
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name: String?
    @State private var accepting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Eyebrow(text: "Invitation")
            Text(name.map { "\($0) wants to run with you." } ?? "You were invited.")
                .font(.display(32)).tracking(-1.4)
            Text("You'll see each other's progress.")
                .font(.sans(15)).foregroundStyle(Brand.muted)
            Spacer(minLength: 10)
            Button {
                accepting = true
                Task {
                    await model.acceptInvite(invite.id)
                    accepting = false
                    dismiss()
                }
            } label: { Text(accepting ? "Accepting…" : "Accept") }
            .buttonStyle(.brutal(model.palette.accentColor, model.palette.onAccent))
            .disabled(accepting)
            Button("Not now") { dismiss() }
                .font(.mono(11))
                .foregroundStyle(Brand.muted)
                .frame(maxWidth: .infinity)
        }
        .foregroundStyle(Brand.ink)
        .padding(24)
        .background(Brand.paper)
        .presentationDetents([.height(360)])
        .presentationCornerRadius(0)
        .presentationBackground(Brand.paper)
        .task { name = try? await APIClient.shared.inviteInfo(invite.id).name }
    }
}
