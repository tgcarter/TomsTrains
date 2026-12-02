#if RAIL_UI_TESTS
import Foundation

/// Compiled into the isolated UI-test app only.
actor BoardUITestFixtures {
    enum Scenario: String {
        case changeRoute, cachedLive, accessibility
    }

    static let scenario = ProcessInfo.processInfo.environment["TOMS_TRAINS_UI_TEST"].flatMap(Scenario.init)
    static let shared = BoardUITestFixtures()
    private let startsReversed = RouteSettings().isReversed(at: .now)
    private var liveRequests = 0

    @MainActor static func configure() {
        guard scenario != nil else { return }
        RouteSettings().save()
        var searches = LiveBoardSearches()
        if scenario == .cachedLive { searches.select(.stNeots) }
        searches.save()
    }

    func data(for request: URLRequest) async throws -> Data {
        guard let url = request.url else { throw RailAPIError.invalidResponse }
        let parts = url.pathComponents
        if parts.contains("GetStationList") {
            return Data(#"{"StationList":[{"crs":"SNO","Value":"St Neots"},{"crs":"KGX","Value":"King’s Cross"},{"crs":"STP","Value":"St Pancras International"}]}"#.utf8)
        }
        guard let endpoint = parts.firstIndex(of: "GetDepBoardWithDetails"),
              parts.indices.contains(endpoint + 1) else { throw RailAPIError.unavailable }
        let station = parts[endpoint + 1]
        let hasFilter = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .contains { $0.name == "filterCrs" } == true
        if !hasFilter && Self.scenario == .cachedLive {
            liveRequests += 1
            guard liveRequests == 1 else { throw RailAPIError.unavailable }
            return try board(station: station, observedAt: .now.addingTimeInterval(-295), services: [[
                "rid": "ui-test-service",
                "std": Date.now.addingTimeInterval(600).ISO8601Format(),
                "currentDestinations": [["locationName": "Fixture Destination"]]
            ]])
        }
        if Self.scenario == .changeRoute, (station != "SNO") == startsReversed {
            try await Task.sleep(for: .seconds(12))
        }
        return try board(station: station, observedAt: .now, services: [])
    }

    private func board(station: String, observedAt: Date, services: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "crs": station,
            "generatedAt": observedAt.ISO8601Format(),
            "trainServices": services
        ])
    }
}
#endif
