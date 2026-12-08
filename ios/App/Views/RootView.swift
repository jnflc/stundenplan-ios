import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            switch model.phase {
            case .launching:
                ProgressView()
                    .controlSize(.large)
            case .loggedOut:
                LoginView()
                    .transition(.opacity)
            case .loggedIn:
                if model.profile != nil {
                    MainTabView()
                        .transition(.opacity)
                } else {
                    NavigationStack {
                        ContentUnavailableView {
                            Label("Keine Verbindung", systemImage: "wifi.exclamationmark")
                        } description: {
                            Text(model.startError ?? "WebUntis ist gerade nicht erreichbar.")
                        } actions: {
                            Button("Erneut versuchen") { Task { await model.start() } }
                                .buttonStyle(.borderedProminent)
                            Button("Abmelden", role: .destructive) { Task { await model.logout() } }
                        }
                    }
                }
            }
        }
        .animation(.default, value: model.phase)
        .overlay {
            if model.isLocked {
                LockView()
            }
        }
        .task { await model.start() }
    }
}

struct MainTabView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
            Tab("Stundenplan", systemImage: "calendar", value: AppTab.plan) {
                NavigationStack(path: $model.planPath) {
                    MyPlanView().appDestinations()
                }
            }
            Tab("Lehrkräfte", systemImage: "person.2", value: AppTab.teachers) {
                NavigationStack(path: $model.teachersPath) {
                    TeachersView().appDestinations()
                }
            }
            Tab("Räume", systemImage: "door.left.hand.open", value: AppTab.rooms) {
                NavigationStack(path: $model.roomsPath) {
                    RoomsView().appDestinations()
                }
            }
            Tab("Schule", systemImage: "building.columns", value: AppTab.school) {
                NavigationStack(path: $model.schoolPath) {
                    SchoolView().appDestinations()
                }
            }
            .badge(model.wishAlerts)
            Tab("Einstellungen", systemImage: "gear", value: AppTab.settings) {
                NavigationStack(path: $model.settingsPath) {
                    SettingsView().appDestinations()
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
    }
}

struct LockView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThickMaterial)
                .ignoresSafeArea()
            VStack(spacing: 20) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.secondary)
                Text("Stundenplan ist gesperrt")
                    .font(.headline)
                Button("Entsperren") { model.unlock() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
        }
        .transition(.opacity)
    }
}

extension View {
    /// Ziele, die aus jeder Ansicht heraus geöffnet werden können
    func appDestinations() -> some View {
        self
            .navigationDestination(for: PlanTarget.self) { target in
                TimetableView(target: target)
            }
            .navigationDestination(for: Lesson.self) { lesson in
                LessonDetailView(lesson: lesson)
            }
            .navigationDestination(for: TeacherRoute.self) { route in
                TeacherDetailView(route: route)
            }
            .navigationDestination(for: WishesRoute.self) { _ in
                WishesView()
            }
    }
}
