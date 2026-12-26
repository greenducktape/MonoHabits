import SwiftUI

@main
struct MonoHabitsApp: App {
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
                .onOpenURL { url in
                    // monohabits://today from the widget
                    if url.host == "today" { model.jump(to: Date()) }
                }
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
    }
}

enum Tab: String, CaseIterable {
    case today, trends, wall, settings

    var label: String { rawValue.capitalized }

    var icon: String {
        switch self {
        case .today: "calendar"
        case .trends: "chart.bar"
        case .wall: "square.grid.3x3.square"
        case .settings: "gearshape"
        }
    }
}

struct MainTabs: View {
    @State private var tab: Tab = {
        #if DEBUG
        if let t = UserDefaults.standard.string(forKey: "debug_tab"), let tab = Tab(rawValue: t) { return tab }
        #endif
        return .today
    }()

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $tab) {
                TodayView().tag(Tab.today).toolbar(.hidden, for: .tabBar)
                TrendsView().tag(Tab.trends).toolbar(.hidden, for: .tabBar)
                WallView().tag(Tab.wall).toolbar(.hidden, for: .tabBar)
                SettingsView().tag(Tab.settings).toolbar(.hidden, for: .tabBar)
            }
            BrutalTabBar(selection: $tab)
        }
        .onReceive(NotificationCenter.default.publisher(for: .showTodayTab)) { _ in tab = .today }
    }
}

struct BrutalTabBar: View {
    @Binding var selection: Tab

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Tab.allCases, id: \.self) { t in
                let active = t == selection
                Button {
                    selection = t
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: active ? "\(t.icon)" : t.icon)
                            .font(.system(size: 21, weight: active ? .heavy : .regular))
                            .symbolVariant(active ? .fill : .none)
                            .frame(height: 26)
                        Text(t.label)
                            .font(.display(9))
                            .textCase(.uppercase)
                            .tracking(1)
                    }
                    .foregroundStyle(active ? Brand.ink : Brand.ink.opacity(0.35))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 10)
                    .padding(.bottom, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.label)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
        .background(Brand.paper.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(Brand.ink).frame(height: Brand.border) }
    }
}
