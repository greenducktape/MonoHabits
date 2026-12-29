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
                VStack(alignment: .leading, spacing: 30) {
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
            Text("Everything is deleted forever.")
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
            case .reset: Text("Deletes all habits and history.")
            case .sample: Text("Replaces all your data.")
            case .logout: Text("Your data stays saved.")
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

    // MARK: - Sections (Stadion rows, fewest words)

    private func row<Trailing: View>(_ title: LocalizedStringKey, color: Color = Brand.ink, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack {
            Text(title).font(.sans(17)).foregroundStyle(color)
            Spacer()
            trailing()
        }
        .frame(minHeight: 50)
        .rule()
    }

    private func actionRow(_ title: LocalizedStringKey, icon: String, color: Color = Brand.ink, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            row(title, color: color) { Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(color) }
                .contentShape(Rectangle())
        }
        .buttonStyle(DimPressStyle())
    }

    private var profileSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: "Name")
            TextField("", text: $nameDraft, prompt: Text("Name").foregroundStyle(Brand.muted))
                .font(.sans(20, weight: .heavy))
                .foregroundStyle(Brand.ink)
                .tint(model.palette.accentColor)
                .submitLabel(.done)
                .onSubmit { Task { await model.saveDisplayName(nameDraft) } }
                .frame(minHeight: 50)
                .rule()
        }
    }

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(text: "Appearance")
            HStack(spacing: 0) {
                ForEach([("system", LocalizedStringKey("Auto")), ("light", "Light"), ("dark", "Dark")], id: \.0) { id, label in
                    let active = model.appearance == id
                    Button { model.appearance = id } label: {
                        Text(label)
                            .font(.mono(10))
                            .textCase(.uppercase)
                            .foregroundStyle(active ? Brand.paper : Brand.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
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
            SectionTitle(text: "Colours")
            ForEach(Palette.all) { p in
                let active = model.paletteID == p.id
                Button {
                    withAnimation(.snappy) { model.paletteID = p.id }
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(p.name).font(.sans(17, weight: active ? .heavy : .regular))
                            Spacer()
                            if active { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(p.accentColor) }
                        }
                        HStack(spacing: 0) {
                            ForEach(0..<7) { i in
                                Rectangle().fill(p.color(for: Double(i) / 6)).frame(height: 10)
                            }
                            Rectangle().fill(Brand.paper).frame(width: 8, height: 10)
                            Rectangle().fill(p.accentColor).frame(width: 30, height: 10)
                        }
                    }
                    .foregroundStyle(Brand.ink)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(DimPressStyle())
                .sensoryFeedback(.selection, trigger: active)
                .rule()
            }
        }
    }

    private var remindersSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: "Reminder")
            row("Daily") {
                Toggle("", isOn: $remindersOn).labelsHidden().tint(model.palette.accentColor)
            }
            if remindersOn {
                row("Time") {
                    DatePicker("", selection: $reminderTime, displayedComponents: .hourAndMinute).labelsHidden()
                }
            }
        }
        .onChange(of: remindersOn) { _, on in
            Task {
                if on {
                    let granted = await Reminders.requestPermission()
                    if !granted {
                        remindersOn = false
                        model.show(String(localized: "Allow notifications in iOS Settings"), isError: true)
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
            Reminders.reschedule(remaining: model.dueCount - model.completedCount, total: model.dueCount,
                                 streak: StatsSummary(model.stats).currentStreak)
        } else {
            Reminders.reschedule()
        }
    }

    /// Archived habits: archived by you, or automatically after 30 quiet days.
    private var archivedSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: "Archived")
            ForEach(model.archived) { h in
                HStack {
                    if h.kind == .avoid { Image(systemName: "nosign").font(.system(size: 12)).foregroundStyle(Brand.muted) }
                    Text(h.title).font(.sans(17)).foregroundStyle(Brand.ink).lineLimit(2)
                    Spacer()
                    Button { Task { await model.restore(h) } } label: {
                        Text("Restore").font(.mono(9, weight: .bold)).textCase(.uppercase)
                            .foregroundStyle(Brand.paper)
                            .padding(.horizontal, 10).frame(height: 28)
                            .background(Brand.ink)
                    }
                    .buttonStyle(DimPressStyle())
                }
                .frame(minHeight: 50)
                .rule()
            }
        }
    }

    private var dataSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: "Data")
            if let exportURL {
                ShareLink(item: exportURL) {
                    row("Export CSV", color: model.palette.accentColor) {
                        Image(systemName: "square.and.arrow.up").font(.system(size: 14, weight: .semibold)).foregroundStyle(model.palette.accentColor)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(DimPressStyle())
            } else {
                actionRow(exporting ? "Preparing…" : "Export CSV", icon: "arrow.down.doc") { export() }
                    .disabled(exporting)
            }
            HStack(spacing: 0) {
                actionRow(importing ? "Importing…" : "Import CSV", icon: "arrow.up.doc") { showImporter = true }
                    .disabled(importing)
                ShareLink(item: templateURL) {
                    Image(systemName: "doc.text").font(.system(size: 14)).foregroundStyle(Brand.muted)
                        .frame(width: 44, height: 50)
                }
                .accessibilityLabel("Share import template")
                .rule()
            }
        }
    }

    private var accountSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: "Account")
            row(LocalizedStringKey(model.email ?? "")) { EmptyView() }
            actionRow("Log out", icon: "rectangle.portrait.and.arrow.right") { confirm = .logout }
        }
    }

    private var dangerSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            #if DEBUG
            actionRow("Load sample data", icon: "wand.and.stars") { confirm = .sample }
            #endif
            actionRow("Reset all data", icon: "trash", color: Brand.red) { confirm = .reset }
            actionRow("Delete account", icon: "person.crop.circle.badge.xmark", color: Brand.red) {
                deletePassword = ""
                showDeleteAccount = true
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 10) {
            HStack(spacing: 18) {
                Link("Privacy", destination: URL(string: "https://mono-habits.vercel.app/privacy.html")!)
                Link("Support", destination: URL(string: "https://mono-habits.vercel.app/support.html")!)
            }
            .font(.mono(10))
            .textCase(.uppercase)
            .foregroundStyle(Brand.ink.opacity(0.6))
            Text(verbatim: "\(AppInfo.name) \(AppInfo.version)")
                .font(.mono(10))
                .foregroundStyle(Brand.muted)
                // Developer server override: debug builds only.
                .onLongPressGesture { if Self.isDebugBuild { showServer.toggle() } }
            if showServer {
                VStack(alignment: .leading, spacing: 8) {
                    Eyebrow(text: "Server")
                    TextField(APIClient.defaultBaseURL.absoluteString, text: $serverURL)
                        .font(.mono(13))
                        .foregroundStyle(Brand.ink)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .padding(10)
                        .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: 1))
                        .onSubmit {
                            AppGroup.defaults.set(serverURL.trimmingCharacters(in: .whitespaces), forKey: "api_base_url")
                            model.show(serverURL.isEmpty ? "Using production server" : "Server updated")
                        }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 10)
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
                model.show(String(localized: "Imported \(count) entries"))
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
