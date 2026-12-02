import SwiftUI

struct BoardLoadingRows: View {
    var message: LocalizedStringKey = "Checking the latest departures…"
    var showsEarliestArrival = false

    var body: some View {
        header
        ForEach(0..<3) { index in
            BoardSkeletonRow(showsEarliestArrival: showsEarliestArrival && index == 0)
                .accessibilityHidden(true)
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "tram.fill")
                .font(.title2).foregroundStyle(.blue)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Finding Your Trains").font(.headline)
                Text(message)
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            ProgressView().accessibilityHidden(true)
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("board-loading")
    }
}

private struct BoardSkeletonRow: View {
    let showsEarliestArrival: Bool
    @ScaledMetric(relativeTo: .body) private var scale = 1.0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsEarliestArrival { bar(width: 112, height: 9) }
            HStack(spacing: 12) {
                bar(width: 72, height: 24)
                bar(width: 80, height: 14)
                Spacer()
            }
            HStack {
                bar(width: 136, height: 14)
                Spacer()
                bar(width: 68, height: 10)
            }
            HStack {
                bar(width: 78, height: 10)
                Spacer()
                bar(width: 90, height: 10)
            }
        }
        .padding(.vertical, 4)
    }

    private func bar(width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(.quaternary)
            .frame(width: width, height: height * scale)
    }
}
