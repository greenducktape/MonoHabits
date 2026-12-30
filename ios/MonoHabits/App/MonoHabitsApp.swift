import SwiftUI

@main
struct MonoHabitsApp: App {
    @UIApplicationDelegateAdaptor(PushDelegate.self) private var pushDelegate
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        Fonts.register()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(model.colorScheme)
                .tint(Brand.ink)
                .onAppear { model.start() }
                .onOpenURL { url in model.handle(url: url) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, model.phase == .signedIn {
                Task { await model.refreshAll() }
            }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack(alignment: .top) {
            Brand.paper.ignoresSafeArea()
            switch model.phase {
            case .launching:
                PulsingLabel().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .signedOut:
                LoginView()
                    .transition(.opacity)
            case .signedIn:
                #if DEBUG
                if UserDefaults.standard.bool(forKey: "debug_widgets") {
                    WidgetPreview()
                } else {
                    MainTabs().transition(.opacity)
                }
                #else
                MainTabs()
                    .transition(.opacity)
                #endif
            }

            if let toast = model.toast {
                ToastView(toast: toast)
                    .padding(.top, 60)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { withAnimation { model.toast = nil } }
                    .zIndex(10)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: model.phase)
        // A palette change re-tints everything (accent is read from the palette).
        .id(model.paletteID)
        .sheet(item: Binding(get: { model.phase == .signedIn ? model.pendingInvite : nil },
                             set: { model.pendingInvite = $0 })) { invite in
            InviteSheet(invite: invite)
        }
    }
}

enum Tab: String, CaseIterable {
    case today, trends, friends, wall, settings

    var label: String {
        switch self {
        case .today: String(localized: "TODAY")
        case .trends: String(localized: "TRENDS")
        case .friends: String(localized: "FRIENDS")
        case .wall: String(localized: "WALL")
        case .settings: String(localized: "SETTINGS")
        }
    }

    var icon: String {
        switch self {
        case .today: "calendar"
        case .trends: "capsule.portrait"
        case .friends: "person.2"
        case .wall: "list.number"
        case .settings: "gearshape"
        }
    }
}

struct MainTabs: View {
    @Environment(AppModel.self) private var model
    @State private var tab: Tab = .today

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $tab) {
                TodayView().tag(Tab.today).toolbar(.hidden, for: .tabBar)
                TrendsView().tag(Tab.trends).toolbar(.hidden, for: .tabBar)
                FriendsView().tag(Tab.friends).toolbar(.hidden, for: .tabBar)
                WallView().tag(Tab.wall).toolbar(.hidden, for: .tabBar)
                SettingsView().tag(Tab.settings).toolbar(.hidden, for: .tabBar)
            }
            StadionTabBar(selection: $tab, accent: model.palette.accentColor)
        }
        .onReceive(NotificationCenter.default.publisher(for: .showTodayTab)) { _ in tab = .today }
        #if DEBUG
        .task {
            // Switch like a user would, after the first frame.
            if let t = UserDefaults.standard.string(forKey: "debug_tab"), let target = Tab(rawValue: t), target != .today {
                try? await Task.sleep(for: .seconds(1))
                tab = target
            }
        }
        #endif
        .onReceive(NotificationCenter.default.publisher(for: .showFriendsTab)) { _ in tab = .friends }
    }
}

/// Hairline-topped tab bar: thin icons, mono labels, accent for the active tab.
struct StadionTabBar: View {
    @Binding var selection: Tab
    let accent: Color

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Tab.allCases, id: \.self) { t in
                let active = t == selection
                Button {
                    selection = t
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: t.icon)
                            .font(.system(size: 18, weight: active ? .semibold : .light))
                            .frame(height: 22)
                        Text(t.label).font(.mono(8))
                    }
                    .foregroundStyle(active ? accent : Brand.ink.opacity(0.4))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 9)
                    .padding(.bottom, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.rawValue.capitalized)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
        .background(Brand.paper.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(Brand.ink).frame(height: 1) }
    }
}
