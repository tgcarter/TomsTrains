import Foundation

enum DarwinDecoder {
    struct ServiceDetails {
        let object: [String: Any]
        let observedAt: Date

        init?(_ data: Data, rid: String) throws {
            let decoded = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
            if decoded is NSNull { return nil }
            guard let object = decoded as? [String: Any], object["rid"] as? String == rid,
                  let observedAt = DarwinDecoder.time(object["generatedAt"]) else { throw RailAPIError.invalidResponse }
            self.object = object
            self.observedAt = observedAt
        }

        var locations: [[String: Any]]? { object["locations"] as? [[String: Any]] }

        func boardingIndex(at station: Station, scheduled: Date) -> Int? {
            locations?.firstIndex {
                $0["crs"] as? String == station.rawValue && DarwinDecoder.time($0["std"]) == scheduled
            }
        }
    }

    static func object(_ data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) as? [String: Any] else { throw RailAPIError.invalidResponse }
        return object
    }

    /// Darwin location timestamps have London wall time; generatedAt includes its offset.
    static func time(_ raw: Any?) -> Date? {
        guard let value = raw as? String else { return nil }
        if let date = RailDate.timestamp(value) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = JourneyDirection.londonCalendar.timeZone
        formatter.isLenient = false
        for format in ["yyyy-MM-dd'T'HH:mm:ss.SSSSSSS", "yyyy-MM-dd'T'HH:mm:ss"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }

    static func reported(_ call: [String: Any], arrival: Bool, observed: Date) -> Date? {
        guard call[arrival ? "arrivalType" : "departureType"] as? String == "Actual",
              let value = time(call[arrival ? "ata" : "atd"]), value <= observed else { return nil }
        return value
    }

    // Display suppression hides a train from the live station board. A confirmed
    // movement remains useful in departure history and the journey's completed stops.
    private static func visibleOrCompleted(_ call: [String: Any], observed: Date) -> Bool {
        call["serviceIsSupressed"] as? Bool != true || reported(call, arrival: false, observed: observed) != nil
            || reported(call, arrival: true, observed: observed) != nil
    }

    static func isWithdrawn(_ service: [String: Any]) -> Bool {
        service["isDeleted"] as? Bool == true || service["isCancelled"] as? Bool == true
    }

    static func withdrawnDeparture(_ departure: Departure, service: [String: Any],
                                   observed: Date, rid: String, reason: String? = nil) -> Departure {
        var result = departure
        result.serviceRID = rid
        result.status = .cancelled
        result.arrivalStatus = "Cancelled"
        result.actualArrival = nil
        result.expectedArrival = nil
        result.terminalActual = nil
        result.platform = nil
        result.observedAt = observed
        result.delayReasonCode = nil
        result.cancellationReasonCode = reasonCode(service["cancelReason"])
        result.disruptionReason = reason ?? reasonText(service["cancelReason"])
        for index in result.routeStops?.indices ?? 0..<0 where result.routeStops?[index].actual == nil {
            result.routeStops?[index].isCancelled = true
            result.routeStops?[index].platform = nil
        }
        return result
    }

    static func reasonCode(_ raw: Any?) -> Int? {
        (raw as? [String: Any])?["Value"] as? Int
    }

    static func reasonText(_ raw: Any?) -> String? {
        guard let text = raw as? String else { return nil }
        let cleaned = StationNotice.plainText(text)
        return cleaned.isEmpty || Int(cleaned) != nil ? nil : cleaned
    }

    static func endpointNames(_ value: Any?, includeVia: Bool = true) -> String? {
        let names = (value as? [[String: Any]] ?? []).compactMap { location -> String? in
            guard location["isOperationalEndPoint"] as? Bool != true,
                  let name = nonblankName(location["locationName"]) else { return nil }
            if includeVia, let via = nonblankName(location["via"]) { return name + " " + via }
            return name
        }
        return names.isEmpty ? nil : names.joined(separator: " / ")
    }

    static func serviceDestination(_ service: [String: Any], onward: [[String: Any]]) -> ServiceDestination {
        let lastCall = onward.last(where: isPassengerCall)
        let lastName = nonblankName(lastCall?["locationName"])
        let scheduled = endpointNames(service["destination"])
        let cancelledEnd = lastCall.flatMap { isWithdrawn($0) ? lastName : nil }
        let sameEndpoint = endpointNames(service["destination"], includeVia: false)
            == endpointNames(service["currentDestinations"], includeVia: false)
        let current = sameEndpoint ? scheduled : endpointNames(service["currentDestinations"])
        return ServiceDestination(scheduled: scheduled ?? cancelledEnd, current: current, lastCall: lastName)
    }

    private static func nonblankName(_ value: Any?) -> String? {
        guard let name = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return name
    }

    static func calls(at station: Station, in locations: [[String: Any]]) -> [[String: Any]] {
        locations.filter { $0["crs"] as? String == station.rawValue && isPassengerCall($0) }
    }

    static func skips(_ station: Station, service: [String: Any], onward: [[String: Any]]) -> Bool {
        if service["filterLocationCancelled"] as? Bool == true { return true }
        let calls = calls(at: station, in: onward)
        return !calls.isEmpty && calls.allSatisfy(isWithdrawn)
    }

    static func departure(fromBoardService service: [String: Any], board: [String: Any],
                          origin: Station, destination: Station, observed: Date, id: String) -> Departure? {
        var boarding = service
        boarding["crs"] = origin.rawValue
        boarding["locationName"] = board["locationName"] ?? origin.name
        if board["platformsAreHidden"] as? Bool == true { boarding["platformIsHidden"] = true }
        if isWithdrawn(service) { boarding["isCancelled"] = true }
        let previous = service["previousLocations"] as? [[String: Any]] ?? []
        let locations = previous + [boarding] + (service["subsequentLocations"] as? [[String: Any]] ?? [])
        return departure(service: service, locations: locations, boarding: previous.count, destination: destination,
            observed: observed, id: id)
    }

    static func decode(_ data: Data, origin: Station, destination: Station, now: Date) throws -> DepartureSnapshot {
        let board = try object(data)
        guard board["crs"] as? String == origin.rawValue,
              board["servicesAreUnavailable"] as? Bool != true,
              let observed = time(board["generatedAt"]) else { throw RailAPIError.invalidResponse }
        if let services = board["trainServices"], !(services is [[String: Any]]) && !(services is NSNull) {
            throw RailAPIError.invalidResponse
        }
        let departures = (board["trainServices"] as? [[String: Any]] ?? []).compactMap { service -> Departure? in
            guard (service["serviceIsSupressed"] as? Bool != true || reported(service, arrival: false, observed: observed) != nil), service["isPassengerService"] as? Bool != false,
                  let rid = service["rid"] as? String, let scheduled = time(service["std"]) else { return nil }
            let call = BoardingCall(serviceID: rid, station: origin, scheduled: scheduled)
            return departure(fromBoardService: service, board: board, origin: origin, destination: destination,
                observed: observed, id: call.id)
        }
        var station = origin
        station.displayName = board["locationName"] as? String
        return DepartureSnapshot(fetchedAt: observed, departures: departures,
            stationNotices: StationNotice.decode(board["nrccMessages"], station: station))
    }

    static func isPassengerCall(_ call: [String: Any]) -> Bool {
        guard call["isOperational"] as? Bool != true,
              call["isOperationalCall"] as? Bool != true else { return false }
        if call["isPass"] as? Bool != true { return true }
        // A cancelled scheduled stop can become a pass. A cancelled timing
        // point with only a passing/departure time was never a passenger call.
        return call["isCancelled"] as? Bool == true && time(call["sta"]) != nil
    }

    static func forecast(_ call: [String: Any], arrival: Bool) -> Date? {
        guard call[arrival ? "arrivalType" : "departureType"] as? String == "Forecast" else { return nil }
        return time(call[arrival ? "eta" : "etd"])
    }

    static func status(_ call: [String: Any], arrival: Bool, observed: Date) -> ServiceStatus {
        if isWithdrawn(call) { return .cancelled }
        if call[arrival ? "arrivalType" : "departureType"] as? String == "Delayed" { return .delayedWithoutEstimate }
        guard let planned = time(call[arrival ? "sta" : "std"]),
              let report = reported(call, arrival: arrival, observed: observed) ?? forecast(call, arrival: arrival) else {
            return .unknown
        }
        return ServiceStatus.timing(scheduled: planned, reported: report)
    }

    static func platform(_ call: [String: Any], observed: Date) -> String? {
        // A completed call can keep its historical platform after Darwin hides it.
        let completed = !isWithdrawn(call) && (reported(call, arrival: false, observed: observed) != nil
            || reported(call, arrival: true, observed: observed) != nil)
        guard completed || (call["platformIsHidden"] as? Bool != true && call["serviceIsSupressed"] as? Bool != true),
              let value = call["platform"] as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func routeStops(_ locations: [[String: Any]], boarding: Int?, destination: Int?,
                           observed: Date, id: String, includesSuppressedEndpoints: Bool = false) -> [RouteStop] {
        locations.enumerated().compactMap { index, call -> RouteStop? in
            let isBoarding = index == boarding
            let isDestination = index == destination
            let cancelled = isWithdrawn(call)
            guard let code = call["crs"] as? String, !code.isEmpty, isPassengerCall(call),
                  visibleOrCompleted(call, observed: observed)
                    || includesSuppressedEndpoints && (isBoarding || isDestination) else { return nil }
            let atd = cancelled ? nil : reported(call, arrival: false, observed: observed)
            let ata = cancelled ? nil : reported(call, arrival: true, observed: observed)
            let sta = time(call["sta"])
            let std = time(call["std"])
            let eta = isBoarding ? nil : forecast(call, arrival: true)
            let etd = forecast(call, arrival: false)
            return RouteStop(id: "\(id)-\(index)", crs: code,
                name: call["locationName"] as? String ?? Station(rawValue: code)?.name ?? code,
                scheduled: isBoarding ? std : (sta ?? std),
                expected: cancelled ? nil : (eta ?? etd),
                actual: atd ?? ata, isCancelled: cancelled,
                estimate: call["departureType"] as? String == "Delayed"
                    || (!isBoarding && call["arrivalType"] as? String == "Delayed") ? "Delayed" : nil,
                isBoarding: isBoarding, isDestination: isDestination, platform: platform(call, observed: observed),
                reportedAt: observed, scheduledDeparture: std, actualDeparture: atd, scheduledArrival: sta,
                forecastEvent: eta != nil ? .arrival : (etd != nil ? .departure : nil))
        }
    }

    static func departure(service: [String: Any], locations: [[String: Any]], boarding: Int,
        destination: Station, observed: Date, id: String, hasCompleteRoute: Bool = false,
        knownSkippedDestination: Bool = false) -> Departure? {
        let originCall = locations[boarding]
        let hasBoardingReport = reported(originCall, arrival: false, observed: observed) != nil
        guard isPassengerCall(originCall),
              let originCode = originCall["crs"] as? String, var origin = Station(rawValue: originCode),
              let scheduled = time(originCall["std"]),
              (originCall["serviceIsSupressed"] as? Bool != true || hasBoardingReport || hasCompleteRoute),
              service["filterLocationOperational"] as? Bool != true else { return nil }
        origin.displayName = originCall["locationName"] as? String
        let onward = locations.dropFirst(boarding + 1)
        let destinationIndex = onward.firstIndex { $0["crs"] as? String == destination.rawValue && isPassengerCall($0) }
        let filterCancelled = service["filterLocationCancelled"] as? Bool == true
            || (destinationIndex == nil && knownSkippedDestination)
        guard destinationIndex != nil || filterCancelled else { return nil }
        var destinationCall = destinationIndex.map { locations[$0] } ?? [:]
        if filterCancelled { destinationCall["isCancelled"] = true }
        var routeLocations = locations
        if let destinationIndex { routeLocations[destinationIndex] = destinationCall }
        let keepsEndpoints = hasCompleteRoute || hasBoardingReport || isWithdrawn(destinationCall)
        guard visibleOrCompleted(destinationCall, observed: observed) || keepsEndpoints else { return nil }
        let route = routeStops(routeLocations, boarding: boarding, destination: destinationIndex, observed: observed,
            id: id, includesSuppressedEndpoints: keepsEndpoints)
        let terminal = routeLocations.dropFirst(boarding + 1).last { isPassengerCall($0) && !isWithdrawn($0) }
        let terminalActual = terminal.flatMap {
            reported($0, arrival: true, observed: observed) ?? reported($0, arrival: false, observed: observed)
        }
        let arrival = time(destinationCall["sta"])
        let actualArrival = isWithdrawn(destinationCall) ? nil : reported(destinationCall, arrival: true, observed: observed)
        let predictedArrival = isWithdrawn(destinationCall) ? nil : (actualArrival ?? forecast(destinationCall, arrival: true))
        // Darwin normally supplies ReasonCodeWithLocation objects. Preserve the
        // codes for official reference-data resolution; never treat a code as text.
        let delayReason = originCall["delayReason"].flatMap { $0 is NSNull ? nil : $0 } ?? service["delayReason"]
        let cancellationReason = originCall["cancelReason"].flatMap { $0 is NSNull ? nil : $0 } ?? service["cancelReason"]
        let reason = isWithdrawn(originCall) || isWithdrawn(destinationCall)
            ? reasonText(cancellationReason) ?? (reasonCode(cancellationReason) == nil ? reasonText(delayReason) : nil)
            : reasonText(delayReason)
        let destinationReport = serviceDestination(service, onward: Array(routeLocations.dropFirst(boarding + 1)))
        // Board history may be truncated; only the declared origin or a complete
        // service-details route can establish where the train actually starts.
        let declaredOrigin = (service["origin"] as? [[String: Any]])?.first
        let firstCall: [String: Any]?
        if hasCompleteRoute {
            firstCall = locations.first(where: isPassengerCall)
        } else if let code = declaredOrigin?["crs"] as? String {
            firstCall = locations.first { $0["crs"] as? String == code && isPassengerCall($0) }
        } else {
            firstCall = nil
        }
        let startName = declaredOrigin?["locationName"] as? String ?? firstCall?["locationName"] as? String
        let serviceOrigin = startName.map {
            Departure.ServiceOrigin(name: $0, scheduledDeparture: firstCall.flatMap { time($0["std"]) })
        }
        let arrivalStatus: String? = switch status(destinationCall, arrival: true, observed: observed) {
        case .cancelled: "Cancelled"
        case .delayedWithoutEstimate: "Delayed"
        default: nil
        }
        return Departure(id: id, origin: origin, destination: destinationReport.name ?? destination.name, callingAt: [destination], scheduled: scheduled,
            status: status(originCall, arrival: false, observed: observed), platform: platform(originCall, observed: observed),
            operatorName: service["operator"] as? String ?? "National Rail",
            journeyMinutes: arrival.map { Int($0.timeIntervalSince(scheduled) / 60) }, disruptionReason: reason,
            scheduledArrival: arrival, expectedArrival: predictedArrival,
            arrivalStatus: arrivalStatus,
            routeStops: route, observedAt: observed, operatorCode: service["operatorCode"] as? String,
            actualArrival: actualArrival, serviceRID: service["rid"] as? String, terminalActual: terminalActual,
            delayReasonCode: reasonCode(delayReason), cancellationReasonCode: reasonCode(cancellationReason),
            serviceOrigin: serviceOrigin, destinationReport: destinationReport)
    }

}
