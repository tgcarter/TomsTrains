import Foundation
import Observation

@MainActor @Observable
final class TrainTracker {
    private let store: TrackingStore
    private let provider: any DepartureProviding
    private let clock: @Sendable () -> Date
    private var routeSettings: RouteSettings
    private var refreshing = false
    private var refreshingJourneys: Set<String> = []
    private(set) var journeys: [TrackedJourney]
    private var archivedJourneys: [TrackedJourney]
    var previouslyTracked: [TrackedJourney] {
        (journeys + archivedJourneys).sorted { $0.departure.scheduled > $1.departure.scheduled }
    }
    var errors: [String: String] = [:]
    private(set) var autoRules: [AutoTrackingRule]
    private var automaticErrors: [UUID: String] = [:]
    var autoTrackingError: String? {
        automaticErrors.isEmpty ? nil : "Auto-tracking couldn’t check some scheduled trains. It will retry while the app is open."
    }
    private var checkingAutomatic = false
    private var lastAutomaticChecks: [UUID: Date] = [:]


    init(defaults: UserDefaults = .standard, provider: any DepartureProviding = NationalRailProvider(),
         routeSettings: RouteSettings = .load(), clock: @escaping @Sendable () -> Date = { Date() }) {
        store = TrackingStore(defaults: defaults)
        self.provider = provider
        self.routeSettings = routeSettings
        self.clock = clock
        let saved = store.loadJourneys()
        journeys = saved.current
        archivedJourneys = saved.archived
        autoRules = store.loadRules()
        pruneExpired()
    }

    func journey(for departure: Departure) -> TrackedJourney? {
        journeys.first { $0.departure.matchesJourney(departure) }
    }

    func contains(_ departure: Departure) -> Bool { journey(for: departure) != nil }

    func pruneExpired(settings: RouteSettings? = nil) {
        if let settings { routeSettings = settings }
        let dayStart = routeSettings.travelDayStart(at: clock())
        let expired = journeys.filter { !$0.isCurrent(since: dayStart) }
        guard !expired.isEmpty else { return }
        let expiredIDs = Set(expired.map(\.id))
        journeys.removeAll { expiredIDs.contains($0.id) }
        archivedJourneys.append(contentsOf: expired)
        for id in expiredIDs { errors[id] = nil }
        save()
    }

    func canStartTracking(_ departure: Departure) -> Bool {
        let journey = TrackedJourney(departure: departure)
        return !journey.hasFinished && journey.isCurrent(since: routeSettings.travelDayStart(at: clock()))
    }

    func toggle(_ departure: Departure) {
        pruneExpired()
        if contains(departure) {
            removeFromHistory(departure)
            return
        }
        guard canStartTracking(departure) else { return }
        markAutomaticRulesHandled(for: departure)
        startTracking(departure)
    }

    private func startTracking(_ departure: Departure) {
        archivedJourneys.removeAll { $0.departure.matchesJourney(departure) }
        journeys.append(TrackedJourney(departure: departure))
        journeys.sort { $0.departure.scheduled < $1.departure.scheduled }
        save()
    }

    func removeFromHistory(_ departure: Departure) {
        let removed = journeys.filter { $0.departure.matchesJourney(departure) }
        if !removed.isEmpty { markAutomaticRulesHandled(for: departure) }
        journeys.removeAll { $0.departure.matchesJourney(departure) }
        archivedJourneys.removeAll { $0.departure.matchesJourney(departure) }
        for journey in removed { errors[journey.id] = nil }
        save()
    }

    private func markAutomaticRulesHandled(for departure: Departure) {
        for index in autoRules.indices where autoRules[index].matches(departure) {
            autoRules[index].lastHandledDay = JourneyDirection.londonCalendar.startOfDay(for: departure.scheduled)
        }
        store.saveRules(autoRules)
    }

    func receive(_ departure: Departure) {
        guard let index = journeys.firstIndex(where: { $0.departure.matchesJourney(departure) }) else { return }
        let updated = journeys[index].accepting(departure)
        if updated != journeys[index] {
            journeys[index] = updated
            save()
        }
        if updated.hasFinished || updated.departure.hasFreshReport(at: clock()) {
            errors[updated.id] = nil
        }
    }

    func refresh() async {
        pruneExpired()
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let now = clock()
        let activeIDs = journeys.filter(\.needsLiveDetails).map(\.id)
        let archiveIDs = archivedJourneys.filter { $0.needsArchiveFollowUp(at: now) }.map(\.id)
        for id in activeIDs + archiveIDs {
            guard !Task.isCancelled else { return }
            if let active = journeys.first(where: { $0.id == id }), active.needsLiveDetails {
                await refreshDetails(for: active)
            } else if let archived = archivedJourneys.first(where: { $0.id == id }), archived.needsArchiveFollowUp(at: clock()) {
                await refreshDetails(for: archived)
            }
        }
    }

    func refreshArchivedJourney(id: String) async {
        guard let journey = archivedJourneys.first(where: { $0.id == id }),
              journey.needsLiveDetails, journey.departure.serviceRID != nil else { return }
        await refreshDetails(for: journey)
    }

    private func refreshDetails(for journey: TrackedJourney) async {
        let id = journey.id
        guard refreshingJourneys.insert(id).inserted else { return }
        defer { refreshingJourneys.remove(id) }
        do {
            let update = try await provider.serviceDetails(for: journey.departure)
            guard !Task.isCancelled else { return }
            pruneExpired()
            if let current = journeys.first(where: { $0.id == id && $0.departure.matchesJourney(update) }) {
                if update.hasFreshReport(at: clock()) { receive(update) }
                else { reportRefreshFailure(for: current) }
            } else if let index = archivedJourneys.firstIndex(where: { $0.id == id }) {
                let refreshed = archivedJourneys[index].accepting(update)
                if refreshed != archivedJourneys[index] {
                    archivedJourneys[index] = refreshed
                    save()
                }
            }
        } catch {
            guard !Task.isCancelled else { return }
            pruneExpired()
            if let current = journeys.first(where: { $0.id == id }) { reportRefreshFailure(for: current) }
        }
    }

    private func reportRefreshFailure(for journey: TrackedJourney) {
        guard !journey.hasFinished, !journey.departure.isCancelledAtDestination else { return }
        errors[journey.id] = journey.departure.hasFreshReport(at: clock())
            ? nil : "Live update unavailable · showing last report"
    }

    func configureAutomatic(_ rule: AutoTrackingRule) {
        guard rule.isValid else { return }
        let index = autoRules.firstIndex { $0.id == rule.id }
            ?? autoRules.firstIndex { $0.origin == rule.origin && $0.destination == rule.destination && $0.departureMinutes == rule.departureMinutes }
        var updated = rule
        if let index {
            let previous = autoRules[index]
            updated.id = previous.id
            updated.lastHandledDay = previous.origin == rule.origin && previous.destination == rule.destination
                && previous.departureMinutes == rule.departureMinutes ? previous.lastHandledDay : nil
        }
        if let current = journeys.first(where: { updated.matches($0.departure) })?.departure {
            updated.lastHandledDay = JourneyDirection.londonCalendar.startOfDay(for: current.scheduled)
        }
        if let index { autoRules[index] = updated } else { autoRules.append(updated) }
        lastAutomaticChecks[updated.id] = nil
        automaticErrors[updated.id] = nil
        store.saveRules(autoRules)
    }

    func removeAutomatic(id: UUID) {
        autoRules.removeAll { $0.id == id }
        lastAutomaticChecks[id] = nil
        automaticErrors[id] = nil
        store.saveRules(autoRules)
    }

    func autoTrack(at now: Date, lookup: (@Sendable (AutoTrackingRule, Date) async throws -> Departure?)? = nil) async {
        guard !checkingAutomatic else { return }
        checkingAutomatic = true
        defer { checkingAutomatic = false }
        for rule in autoRules {
            guard !Task.isCancelled else { return }
            guard autoRules.contains(rule), rule.isDue(on: now),
                  lastAutomaticChecks[rule.id].map({ now.timeIntervalSince($0) >= 60 }) ?? true else { continue }
            lastAutomaticChecks[rule.id] = now
            do {
                let departure: Departure?
                if let lookup { departure = try await lookup(rule, now) }
                else { departure = try await provider.automaticDeparture(for: rule, at: now) }
                guard !Task.isCancelled else { return }
                // An edit, removal or manual stop during the request invalidates only this rule.
                guard let index = autoRules.firstIndex(where: { $0 == rule }) else { continue }
                automaticErrors[rule.id] = nil
                guard let departure, rule.matches(departure),
                      JourneyDirection.londonCalendar.isDate(departure.scheduled, inSameDayAs: now) else { continue }
                autoRules[index].lastHandledDay = JourneyDirection.londonCalendar.startOfDay(for: now)
                store.saveRules(autoRules)
                guard canStartTracking(departure), !contains(departure) else { continue }
                startTracking(departure)
            } catch {
                guard !Task.isCancelled else { return }
                if autoRules.contains(rule) { automaticErrors[rule.id] = "Live lookup failed" }
            }
        }
    }

    private func save() { store.saveJourneys(.init(current: journeys, archived: archivedJourneys)) }
}
