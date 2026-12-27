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
                        VStack(alignment: .leading, spacing: 6) {
                            Text("No friends yet.").font(.display(26)).tracking(-1)
                            Text("Send your link. When someone opens it and logs in, you'll see each other's day and year.")
                                .font(.sans(15)).foregroundStyle(Brand.muted)
                        }
                        .foregroundStyle(Brand.ink)
                        .padding(.vertical, 24)
                    } else {
                        ForEach(model.friends) { f in
                            friendRow(f)
                                .contentShape(Rectangle())
                                .onTapGesture { selected = f }
                                .onLongPressGesture { confirmRemove = f }
                        }
                        Text("HOLD A FRIEND TO REMOVE").font(.mono(8)).foregroundStyle(Brand.muted).padding(.top, 12)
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
            Text("Share your link. Friends who open it can see your day and your year, and you see theirs. Nobody can edit anything.")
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

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Eyebrow(text: "Friend · read-only")
                    Text(friend.name).font(.display(30)).tracking(-1.2)
                }
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 17, weight: .medium)) }
                    .accessibilityLabel("Close")
            }
            .foregroundStyle(Brand.ink)
            .padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 12)
            .rule(Brand.ink)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let d = detail {
                        let summary = StatsSummary(d.stats)
                        RacetrackView(year: Day.calendar.component(.year, from: Date()), summary: summary, palette: model.palette) { _ in }
                            .frame(height: 440)
                            .padding(.top, 8)
                        SectionTitle(text: "Numbers").padding(.top, 18)
                        row("Current streak", "\(summary.currentStreak)", accent: true)
                        row("Best streak", "\(summary.longestStreak)")
                        row("Completion", "\(d.stats.completionRate)%")
                        row("Perfect days", "\(summary.perfectDays)")

                        let due = d.habits.filter { $0.isDue(on: Date()) }
                        SectionTitle(text: "Today · \(due.filter(\.isCompleted).count)/\(due.filter { !$0.isSkipped }.count)").padding(.top, 26)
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
    }

    private func row(_ label: String, _ value: String, accent: Bool = false) -> some View {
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
            Text("You'll see each other's day, year and streaks. Nobody can change anything of yours.")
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
