import SwiftUI

@main
struct TomsTrainsApp: App {
    #if RAIL_UI_TESTS
    init() { BoardUITestFixtures.configure() }
    #endif

    var body: some Scene {
        WindowGroup {
            #if RAIL_UI_TESTS
            if BoardUITestFixtures.scenario == .accessibility {
                MainTabs().environment(\.dynamicTypeSize, .accessibility5)
            } else {
                MainTabs()
            }
            #else
            MainTabs()
            #endif
        }
    }
}

private struct MainTabs: View {
    private enum Page { case commute, live, plan, tfl, settings }

    @State private var selection = Page.commute
    @State private var settings = RouteSettings.load()
    @State private var tracker = TrainTracker()
    @State private var liveBoard = LiveBoardState()

    var body: some View {
        TabView(selection: $selection) {
            Tab("Commute", systemImage: "tram.fill", value: Page.commute) {
                DepartureBoardView(settings: $settings, tracker: tracker, isVisible: selection == .commute)
            }
            Tab("Live", systemImage: "list.bullet.rectangle", value: Page.live) {
                LiveStationBoardView(isVisible: selection == .live, boardState: $liveBoard)
            }
            Tab("Plan", systemImage: "map", value: Page.plan) {
                JourneyPlannerView()
            }
            Tab("TfL", systemImage: "tram.tunnel.fill", value: Page.tfl) {
                TfLStatusView(isVisible: selection == .tfl)
            }
            Tab("Settings", systemImage: "gearshape", value: Page.settings) {
                SettingsView(settings: $settings, tracker: tracker)
            }
        }
        .tint(.blue)
        .preferredColorScheme(settings.appearance.colorScheme)
        .onChange(of: settings) { _, updated in
            updated.save()
            tracker.pruneExpired(settings: updated)
        }
        .foregroundPolling(id: true, interval: {
            max(0.1, min(30, settings.travelDayEnd(after: Date()).timeIntervalSinceNow))
        }) { _ in
            tracker.pruneExpired(settings: settings)
            await tracker.refresh()
            await tracker.autoTrack(at: Date())
        }
    }
}
