import SwiftUI

extension View {
    func pollingTrainDetails(when enabled: Bool, refresh: @escaping @MainActor () async -> Void) -> some View {
        foregroundPolling(id: enabled ? true : nil) { _ in await refresh() }
    }

    func foregroundPolling<ID: Equatable>(id: ID?,
                                          interval: @escaping @MainActor () -> TimeInterval = { 30 },
                                          refresh: @escaping @MainActor (ID) async -> Void) -> some View {
        modifier(ForegroundPolling(id: id, interval: interval, refresh: refresh))
    }
}

private struct ForegroundPolling<ID: Equatable>: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    let id: ID?
    let interval: @MainActor () -> TimeInterval
    let refresh: @MainActor (ID) async -> Void

    func body(content: Content) -> some View {
        let activeID = scenePhase == .active ? id : nil
        content.task(id: activeID) {
            guard let activeID else { return }
            while !Task.isCancelled {
                await refresh(activeID)
                do { try await Task.sleep(for: .seconds(interval())) }
                catch { return }
            }
        }
    }
}
