import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    @State private var remindersOn = Reminders.isEnabled
    @State private var reminderTime = Self.time(from: Reminders.minuteOfDay)
    @State private var exportURL: URL?
    @State private var exporting = false
    @State private var importing = false
    @State private var showImporter = false
    @State private var confirm: Confirm?
    @State private var showServer = false
    @State private var serverURL = AppGroup.defaults.string(forKey: "api_base_url") ?? ""
    @State private var showDeleteAccount = false
    @State private var nameDraft = ""
    @State private var deletePassword = ""

    enum Confirm: Identifiable {
        case reset, sample, logout
        var id: Self { self }
    }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            ScreenHeader(title: "Settings")
            ScrollView {
                VStack(alignment: .leading, spacing: 36) {
                    profileSection
                    paletteSection
                    appearanceSection
                    remindersSection
                    if !model.archived.isEmpty { archivedSection }
                    dataSection
                    accountSection
                    dangerSection
                    footer
                }
                .padding(.horizontal, 20)
                .padding(.top, 24)
                .padding(.bottom, 50)
            }
        }
        .background(Brand.paper)
        .task {
            nameDraft = model.displayName
            await model.loadArchived()
            if model.displayName.isEmpty, let n = try? await APIClient.shared.me().name, !n.isEmpty {
                model.displayName = n
                nameDraft = n
            }
        }
        .alert("Delete account?", isPresented: $showDeleteAccount) {
            SecureField("Password", text: $deletePassword)
            Button("Cancel", role: .cancel) {}
            Button("Delete forever", role: .destructive) {
                let pw = deletePassword
                Task { await model.deleteAccount(password: pw) }
            }
        } message: {
            Text("This permanently deletes your account, habits, history and milestones. Enter your password to confirm.")
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.commaSeparatedText, .plainText, .text]) { result in
            if case .success(let url) = result { importCSV(url) }
        }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible, presenting: confirm) { c in
            switch c {
            case .reset:
                Button("Delete everything", role: .destructive) { Task { await model.resetAll() } }
            case .sample:
                Button("Replace with sample data", role: .destructive) { Task { await model.loadSampleData() } }
            case .logout:
                Button("Log out", role: .destructive) { Task { await model.signOut() } }
            }
        } message: { c in
            switch c {
            case .reset: Text("Permanently deletes all habits and history. Export first if unsure.")
            case .sample: Text("Deletes ALL your data and fills the account with random demo data.")
            case .logout: Text("Your data stays on the server.")
            }
        }
    }

    private var confirmTitle: String {
        switch confirm {
        case .reset: "Reset all data?"
        case .sample: "Load sample data?"
        case .logout: "Log out?"
        case nil: ""
        }
    }

    // MARK: - Sections

    private var profileSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Your name")
            TextField("", text: $nameDraft, prompt: Text("Shown to friends").foregroundStyle(Brand.muted))
                .font(.sans(20, weight: .heavy))
                .foregroundStyle(Brand.ink)
                .tint(model.palette.accentColor)
                .submitLabel(.done)
                .onSubmit { Task { await model.saveDisplayName(nameDraft) } }
                .padding(.vertical, 8)
                .rule()
            Text("FRIENDS SEE THIS NAME. PRESS RETURN TO SAVE.").font(.mono(8)).foregroundStyle(Brand.muted)
        }
    }

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(text: "Appearance")
            HStack(spacing: 0) {
                ForEach([("system", "Auto"), ("light", "Light"), ("dark", "Dark")], id: \.0) { id, label in
                    let active = model.appearance == id
                    Button { model.appearance = id } label: {
                        Text(label)
                            .font(.mono(10))
                            .textCase(.uppercase)
                            .foregroundStyle(active ? Brand.paper : Brand.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(active ? Brand.ink : .clear)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: 1))
            .sensoryFeedback(.selection, trigger: model.appearance)
        }
    }

    /// Track colours: the user picks a palette; its accent tints the whole app.
    private var paletteSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: "Track colours")
            ForEach(Palette.all) { p in
                let active = model.paletteID == p.id
                Button {
                    withAnimation(.snappy) { model.paletteID = p.id }
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(p.name).font(.sans(18, weight: active ? .heavy : .regular))
                            Spacer()
                            Text(active ? "SELECTED" : "").font(.mono(9, weight: .bold)).foregroundStyle(p.accentColor)
                        }
                        HStack(spacing: 0) {
                            ForEach(0..<7) { i in
                                Rectangle().fill(p.color(for: Double(i) / 6)).frame(height: 12)
                            }
                            Rectangle().fill(Brand.paper).frame(width: 8, height: 12)
                            Rectangle().fill(p.accentColor).frame(width: 30, height: 12)
                        }
                    }
                    .foregroundStyle(Brand.ink)
                    .padding(.vertical, 13)
                    .padding(.leading, active ? 10 : 0)
                    .overlay(alignment: .leading) {
                        if active { Rectangle().fill(p.accentColor).frame(width: 3) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(DimPressStyle())
                .sensoryFeedback(.selection, trigger: active)
                .rule()
            }
            Text("THE SCALE COLOURS YOUR YEAR TRACK; THE LAST SWATCH IS THE ACCENT USED ACROSS THE APP.")
                .font(.mono(8)).foregroundStyle(Brand.muted).padding(.top, 8)
        }
    }

    private var remindersSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(text: "Daily reminder")
            VStack(spacing: 0) {
                Toggle(isOn: $remindersOn) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Remind me").font(.serif(20))
                        Text("Skipped once everything is done").font(.display(8)).textCase(.uppercase).tracking(1).foregroundStyle(Brand.ink.opacity(0.45))
                    }
                }
                .tint(Brand.green)
                .padding(14)
                if remindersOn {
                    Rectangle().frame(height: 2)
                    DatePicker(selection: $reminderTime, displayedComponents: .hourAndMinute) {
                        Text("Time").font(.serif(20))
                    }
                    .padding(14)
                }
            }
            .brutalCard()
            .padding(.trailing, 4)
        }
        .onChange(of: remindersOn) { _, on in
            Task {
                if on {
                    let granted = await Reminders.requestPermission()
                    if !granted {
                        remindersOn = false
                        model.show("Allow notifications in iOS Settings", isError: true)
                        return
                    }
                }
                Reminders.isEnabled = on
                applyReminders()
            }
        }
        .onChange(of: reminderTime) { _, t in
            let c = Calendar.current.dateComponents([.hour, .minute], from: t)
            Reminders.minuteOfDay = (c.hour ?? 20) * 60 + (c.minute ?? 0)
            applyReminders()
        }
    }

    private func applyReminders() {
        if model.isViewingToday {
            Reminders.reschedule(remaining: model.dueCount - model.completedCount, total: model.dueCount)
        } else {
            Reminders.reschedule()
        }
    }

    private var archivedSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(text: "Archived habits")
            ForEach(model.archived) { h in
                HStack {
                    Text(h.title).font(.serif(19)).lineLimit(2)
                    Spacer()
                    Button("Restore") { Task { await model.restore(h) } }
                        .font(.display(10))
                        .textCase(.uppercase)
                        .tracking(1.2)
                        .foregroundStyle(Brand.paper)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Brand.ink)
                        .buttonStyle(.plain)
                }
                .padding(14)
                .brutalCard()
            }
        }
        .padding(.trailing, 4)
    }

    private var dataSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(text: "Your data")
            VStack(alignment: .leading, spacing: 16) {
                Text("Export your full history as CSV, or import from a CSV with **Date** and **Habit Title** columns (optional **Status**: completed/skipped).")
                    .font(.serif(18))
                    .foregroundStyle(Brand.ink.opacity(0.75))

                if let exportURL {
                    ShareLink(item: exportURL) {
                        Label("Share export", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.brutal(Brand.green, .white, compact: true))
                } else {
                    Button { export() } label: {
                        Label(exporting ? "Preparing…" : "Export CSV", systemImage: "arrow.down.doc")
                    }
                    .buttonStyle(.brutal(Brand.ink, compact: true))
                    .disabled(exporting)
                }

                HStack(spacing: 12) {
                    Button { showImporter = true } label: {
                        Label(importing ? "Importing…" : "Import CSV", systemImage: "arrow.up.doc")
                    }
                    .buttonStyle(.brutal(Brand.ink, compact: true))
                    .disabled(importing)

                    ShareLink(item: templateURL) {
                        Image(systemName: "doc.text").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.brutal(Brand.card, Brand.ink, compact: true))
                    .frame(width: 64)
                    .accessibilityLabel("Share import template")
                }
            }
            .padding(16)
            .brutalCard()
            .padding(.trailing, 4)
        }
    }

    private var accountSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(text: "Account")
            HStack {
                Image(systemName: "person.crop.square")
                Text(model.email ?? "Signed in").font(.serif(19)).lineLimit(1)
                Spacer()
            }
            .padding(14)
            .brutalCard()
            .padding(.trailing, 4)
            Button("Log out") { confirm = .logout }
                .buttonStyle(.brutal(Brand.card, Brand.ink, compact: true))
                .padding(.trailing, 4)
        }
    }

    private var dangerSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(text: "Danger zone")
            #if DEBUG
            Button("Load sample data") { confirm = .sample }
                .buttonStyle(.brutal(Brand.card, Brand.ink, compact: true))
            #endif
            Button("Reset all data") { confirm = .reset }
                .buttonStyle(.brutal(Brand.red, .white, compact: true))
            Button("Delete account") {
                deletePassword = ""
                showDeleteAccount = true
            }
            .buttonStyle(.brutal(Brand.card, Brand.red, compact: true))
        }
        .padding(.trailing, 4)
    }

    private var footer: some View {
        VStack(spacing: 10) {
            HStack(spacing: 18) {
                Link("Privacy", destination: URL(string: "https://mono-habits.vercel.app/privacy.html")!)
                Link("Support", destination: URL(string: "https://mono-habits.vercel.app/support.html")!)
            }
            .font(.display(10))
            .textCase(.uppercase)
            .tracking(1.5)
            .foregroundStyle(Brand.ink.opacity(0.6))
            Text("\(AppInfo.name) \(AppInfo.version) · iOS")
                .font(.display(10))
                .textCase(.uppercase)
                .tracking(1.5)
                .foregroundStyle(Brand.ink.opacity(0.4))
                // Developer server override: debug builds only.
                .onLongPressGesture { if Self.isDebugBuild { showServer.toggle() } }
            if showServer {
                VStack(alignment: .leading, spacing: 8) {
                    Eyebrow(text: "Server (developer)")
                    TextField(APIClient.defaultBaseURL.absoluteString, text: $serverURL)
                        .font(.system(size: 14, design: .monospaced))
                        .foregroundStyle(Brand.ink)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .padding(10)
                        .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: 2))
                        .onSubmit {
                            AppGroup.defaults.set(serverURL.trimmingCharacters(in: .whitespaces), forKey: "api_base_url")
                            model.show(serverURL.isEmpty ? "Using production server" : "Server updated")
                        }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Actions

    private var templateURL: URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("monohabit_import_template.csv")
        try? CSVImport.template.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func export() {
        exporting = true
        Task {
            defer { exporting = false }
            do {
                let data = try await APIClient.shared.exportCSV()
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("monohabit_export_\(Day.todayKey).csv")
                try data.write(to: url, options: .atomic)
                exportURL = url
            } catch {
                model.handle(error)
            }
        }
    }

    private func importCSV(_ url: URL) {
        importing = true
        Task {
            defer { importing = false }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                    throw CSVImport.ParseError(message: "Couldn't read the file.")
                }
                let rows = try CSVImport.rows(from: text)
                // The server builds one INSERT per request; Postgres caps a
                // statement at 65k parameters (4 per row), so send in chunks.
                var count = 0
                for start in stride(from: 0, to: rows.count, by: 2000) {
                    count += try await APIClient.shared.importRows(Array(rows[start..<min(start + 2000, rows.count)]))
                }
                Cache.clearAll()
                await model.refreshAll()
                model.show("Imported \(count) entries")
            } catch {
                model.handle(error)
            }
        }
    }

    #if DEBUG
    private static let isDebugBuild = true
    #else
    private static let isDebugBuild = false
    #endif

    private static func time(from minutes: Int) -> Date {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
    }
}
