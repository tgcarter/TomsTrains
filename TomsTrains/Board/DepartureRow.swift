import SwiftUI

struct DepartureRow: View {
    let departure: Departure
    let isNext: Bool
    var isEarlier = false
    var showsJourneyStatus = false
    private var displayedStatus: ServiceStatus { showsJourneyStatus ? departure.journeyStatus : departure.boardStatus }
    private var hasArrived: Bool { showsJourneyStatus && TrackedJourney(departure: departure).hasArrived }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let arrivalLabel = self.arrivalLabel
        VStack(alignment: .leading, spacing: 6) {
            if isNext && !departure.isCancelledAtDestination {
                Text("EARLIEST ARRIVAL").font(.caption2.weight(.bold))
                    .tracking(1).foregroundStyle(.secondary)
            }
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    departureTime
                    if let arrivalLabel { arrivalTime(arrivalLabel) }
                }
                Text(departure.routeLabel).font(.headline)
                platform
                status
                operatorSummary
            } else {
                HStack(alignment: .center, spacing: 8) {
                    departureTime
                    if let arrivalLabel {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                            arrivalTime(arrivalLabel)
                        }
                    }
                    Spacer(minLength: 0)
                    if let minutes = departure.journeyMinutes {
                        Text("\(minutes) min").font(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(departure.routeLabel).font(.subheadline.weight(.semibold))
                    Spacer(minLength: 8)
                    platform
                }
                HStack(alignment: .center) {
                    status
                    Spacer(minLength: 8)
                    operatorLabel
                }
            }
            if let notice = departure.terminationNotice {
                Text(notice).font(.caption).foregroundStyle(.orange)
            }
        }
        .trainBoardRowStyle(isPast: isEarlier)
    }

    private var shownDepartureTime: Date {
        guard departure.status != .cancelled else { return departure.scheduled }
        if let actual = departure.routeStops?.first(where: \.isBoarding)?.actualDeparture {
            return actual
        }
        return departure.expected ?? departure.scheduled
    }

    private func timeColor(for status: ServiceStatus) -> Color {
        switch status {
        case .delayed, .delayedWithoutEstimate: status.color
        case .early: .green
        default: .primary
        }
    }

    private var departureTime: some View {
        Text(RailTime.string(shownDepartureTime))
            .font(.title2.weight(.semibold)).monospacedDigit()
            .foregroundStyle(timeColor(for: departure.departureStatus))
            .strikethrough(departure.status == .cancelled)
            .accessibilityLabel("Departure \(RailTime.string(shownDepartureTime)), scheduled \(RailTime.string(departure.scheduled))")
    }

    private var arrivalLabel: String? {
        guard !departure.isCancelledAtDestination else { return nil }
        if hasArrived {
            return departure.actualArrival.map { "Arrived \(RailTime.string($0))" } ?? "Arrived"
        }
        if let expected = departure.expectedArrival { return "ETA \(RailTime.string(expected))" }
        if displayedStatus == .delayedWithoutEstimate { return nil }
        return departure.journeyStatus == .delayedWithoutEstimate ? departure.journeyStatus.label : "Arrival time unavailable"
    }

    private func arrivalTime(_ label: String) -> some View {
        Text(label)
            .font(.subheadline.weight(.medium)).monospacedDigit()
            .foregroundStyle(hasArrived && departure.actualArrival == nil ? .primary : timeColor(for: departure.journeyStatus))
    }

    private var platform: some View {
        Text(departure.platform.map { "Platform \($0)" } ?? "Platform —")
            .font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder private var status: some View {
        if isEarlier {
            if departure.status == .cancelled {
                Label("Cancelled", systemImage: "xmark.circle")
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
            } else if departure.isCancelledAtDestination {
                Label(departure.boardStatus.label, systemImage: departure.boardStatus.symbol)
                    .font(.caption.weight(.medium)).foregroundStyle(departure.boardStatus.color)
            } else if let actual = departure.routeStops?.first(where: \.isBoarding)?.actualDeparture {
                Text("Departed \(RailTime.string(actual)) · \(departure.departureStatus.label)")
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
            } else if departure.hasDeparted(at: departure.observedAt ?? .distantPast) {
                Text("Departed").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            } else {
                Text("Departure unconfirmed · \(departure.status.label)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } else if !hasArrived || departure.actualArrival != nil && displayedStatus != .unknown {
            Label(displayedStatus.label, systemImage: displayedStatus.symbol)
                .labelStyle(CompactStatusLabelStyle())
                .font(.caption.weight(.medium))
                .foregroundStyle(displayedStatus.color)
        }
    }

    private var operatorLabel: some View {
        OperatorLogo(name: departure.operatorName, code: departure.operatorCode)
    }

    private var operatorSummary: some View {
        HStack(spacing: 4) {
            operatorLabel
            if let minutes = departure.journeyMinutes {
                Text("· \(minutes) min").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

extension View {
    func trainBoardRowStyle(isPast: Bool) -> some View {
        padding(.vertical, 4)
            .saturation(isPast ? 0 : 1)
            .opacity(isPast ? 0.55 : 1)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
    }
}
