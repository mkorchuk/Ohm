import Charts
import OhmKit
import SwiftUI

/// Energy and power history for one device: a bar chart of kWh, the power curve for
/// today, and average while on / peak / time the PC was on.
struct UsageView: View {
    @Environment(\.palette) private var palette
    let usage: UsageModel

    enum Range: String, CaseIterable, Identifiable {
        case today = "Today", week = "Week", month = "Month"
        var id: Self { self }
    }

    @State private var range: Range = .today
    /// Start of the tapped bar's hour/day; tap it again to clear.
    @State private var selectedBar: Date?
    @State private var appeared = false
    /// Where a finger is on the power curve while it slides along it.
    @State private var scrubDate: Date?

    private var calendar: Calendar { .current }

    private var interval: DateInterval {
        let todayStart = calendar.startOfDay(for: Date())
        let end = calendar.date(byAdding: .day, value: 1, to: todayStart) ?? Date()
        let days = switch range { case .today: 0; case .week: 6; case .month: 29 }
        let start = calendar.date(byAdding: .day, value: -days, to: todayStart) ?? todayStart
        return DateInterval(start: start, end: end)
    }

    private var bucketUnit: Calendar.Component { range == .today ? .hour : .day }

    /// Everything derived from the history, computed once per render.
    private struct Snapshot {
        var buckets: [EnergyBucket]
        var stats: UsageStats
        var powerPoints: [PowerSample]
        var hasEnergy: Bool
    }

    private func makeSnapshot() -> Snapshot {
        let history = usage.history
        return Snapshot(
            buckets: history.energyBuckets(by: bucketUnit, in: interval),
            stats: history.stats(in: interval),
            powerPoints: range == .today ? history.powerSeries(in: interval) : [],
            hasEnergy: history.latestEnergyDate != nil
        )
    }

    var body: some View {
        let data = makeSnapshot()
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Usage")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(palette.text)

                Picker("Range", selection: $range.animation(.snappy)) {
                    ForEach(Range.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)

                header(data)
                energyCard(data)
                if range == .today { powerCard(data) }
                tiles(data.stats)
                footer
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .background(palette.background.ignoresSafeArea())
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await usage.refreshIfNeeded() }
        .refreshable { await usage.refresh() }
        .onChange(of: range) {
            selectedBar = nil
            scrubDate = nil
        }
        .onAppear { withAnimation(.spring(duration: 0.8, bounce: 0.2).delay(0.1)) { appeared = true } }
        .sensoryFeedback(.selection, trigger: selectedBar)
    }

    // MARK: Header

    private func header(_ data: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(headerLabel(data))
                .font(.system(size: 16))
                .foregroundStyle(palette.secondary)
                .contentTransition(.opacity)
            BigReading(value: headerValue(data), unit: "kWh", size: 88, digits: 2)
        }
        .animation(.snappy, value: selectedBar)
    }

    private func bucket(containing date: Date, in buckets: [EnergyBucket]) -> EnergyBucket? {
        buckets.first { bucket in
            let end = calendar.date(byAdding: bucketUnit, value: 1, to: bucket.start) ?? bucket.start
            return (bucket.start..<end).contains(date)
        }
    }

    /// Like `bucket(containing:)`, but a date before the first or after the last bucket gets that end bucket.
    private func nearestBucket(to date: Date, in buckets: [EnergyBucket]) -> EnergyBucket? {
        if let match = bucket(containing: date, in: buckets) { return match }
        guard let first = buckets.first else { return nil }
        return date < first.start ? first : buckets.last
    }

    private func selectedBucket(_ data: Snapshot) -> EnergyBucket? {
        selectedBar.flatMap { bucket(containing: $0, in: data.buckets) }
    }

    private func headerValue(_ data: Snapshot) -> Double? {
        if let selected = selectedBucket(data) { return selected.kWh }
        return data.hasEnergy ? data.stats.totalKWh : nil
    }

    private func headerLabel(_ data: Snapshot) -> String {
        if let selectedBucket = selectedBucket(data) {
            return range == .today
                ? selectedBucket.start.formatted(.dateTime.hour().minute()) + "–" +
                  (calendar.date(byAdding: .hour, value: 1, to: selectedBucket.start) ?? selectedBucket.start)
                    .formatted(.dateTime.hour().minute())
                : selectedBucket.start.formatted(.dateTime.weekday(.wide).day().month())
        }
        switch range {
        case .today: return "Used today"
        case .week: return "Last 7 days"
        case .month: return "Last 30 days"
        }
    }

    // MARK: Energy bars

    private func energyCard(_ data: Snapshot) -> some View {
        Card(radius: 24, padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Text(range == .today ? "Energy per hour" : "Energy per day")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.secondary)
                Chart(data.buckets) { bucket in
                    BarMark(
                        x: .value("Time", bucket.start, unit: bucketUnit),
                        y: .value("kWh", appeared ? bucket.kWh : 0)
                    )
                    .foregroundStyle(barColor(for: bucket, selected: selectedBucket(data)))
                    .clipShape(.rect(cornerRadius: range == .month ? 3 : 5))
                }
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .gesture(SpatialTapGesture().onEnded { tap in
                                guard let date = plotDate(at: tap.location.x, proxy: proxy, geometry: geometry),
                                      let tapped = bucket(containing: date, in: data.buckets) else { return }
                                withAnimation(.snappy) {
                                    selectedBar = selectedBar == tapped.start ? nil : tapped.start
                                }
                            })
                            // Slide along the bars: the selection follows the finger and stays after lifting.
                            .chartScrub(onChanged: { location in
                                guard let date = plotDate(at: location.x, proxy: proxy, geometry: geometry, clamped: true),
                                      let under = nearestBucket(to: date, in: data.buckets),
                                      under.start != selectedBar else { return }
                                withAnimation(.snappy) { selectedBar = under.start }
                            }, onEnded: {})
                    }
                }
                .chartXAxis { xAxis }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine().foregroundStyle(palette.muted)
                        AxisValueLabel {
                            if let kWh = value.as(Double.self) { Text(kWh.formatted(.number.precision(.fractionLength(0...2)))) }
                        }
                        .foregroundStyle(palette.secondary)
                    }
                }
                .frame(height: 180)
                .overlay {
                    if !data.hasEnergy { placeholder }
                }
            }
        }
    }

    /// The date under `x` (in the overlay's coordinates). With `clamped`, a point past either edge
    /// of the plot reads as the edge, so dragging off the chart keeps the first or last value.
    private func plotDate(at x: CGFloat, proxy: ChartProxy, geometry: GeometryProxy, clamped: Bool = false) -> Date? {
        guard let plot = proxy.plotFrame else { return nil }
        let frame = geometry[plot]
        var plotX = x - frame.origin.x
        if clamped { plotX = min(max(plotX, 0), max(frame.width - 1, 0)) }
        return proxy.value(atX: plotX)
    }

    private func barColor(for bucket: EnergyBucket, selected: EnergyBucket?) -> Color {
        guard let selected else { return palette.accent }
        return bucket.start == selected.start ? palette.accent : palette.accent.opacity(0.3)
    }

    private var xAxis: some AxisContent {
        AxisMarks(values: xAxisValues) { value in
            AxisValueLabel {
                if let date = value.as(Date.self) {
                    switch range {
                    case .today: Text(date.formatted(.dateTime.hour()))
                    case .week: Text(date.formatted(.dateTime.weekday(.abbreviated)))
                    case .month: Text(date.formatted(.dateTime.day()))
                    }
                }
            }
            .foregroundStyle(palette.secondary)
        }
    }

    private var xAxisValues: AxisMarkValues {
        switch range {
        case .today: .stride(by: .hour, count: 6)
        case .week: .stride(by: .day)
        case .month: .stride(by: .day, count: 7)
        }
    }

    // MARK: Power curve (today)

    private func powerCard(_ data: Snapshot) -> some View {
        Card(radius: 24, padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                let points = data.powerPoints
                let scrubbed = scrubDate.flatMap { points.nearest(to: $0) }
                HStack(alignment: .firstTextBaseline) {
                    Text("Power")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.secondary)
                    Spacer()
                    if let scrubbed {
                        Text("\(scrubbed.date.formatted(.dateTime.hour().minute())) · \(scrubbed.watts.formatted(.number.precision(.fractionLength(0)))) W")
                            .font(.system(size: 15, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(palette.text)
                    }
                }
                Chart {
                    ForEach(points, id: \.date) { point in
                        AreaMark(x: .value("Time", point.date), y: .value("W", appeared ? point.watts : 0))
                            .interpolationMethod(.monotone)
                            .foregroundStyle(
                                LinearGradient(colors: [palette.accent.opacity(0.35), palette.accent.opacity(0.02)],
                                               startPoint: .top, endPoint: .bottom)
                            )
                        LineMark(x: .value("Time", point.date), y: .value("W", appeared ? point.watts : 0))
                            .interpolationMethod(.monotone)
                            .foregroundStyle(palette.accent)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                    }
                    if let scrubbed {
                        RuleMark(x: .value("Time", scrubbed.date))
                            .foregroundStyle(palette.secondary.opacity(0.6))
                            .lineStyle(StrokeStyle(lineWidth: 1))
                        PointMark(x: .value("Time", scrubbed.date), y: .value("W", scrubbed.watts))
                            .symbolSize(70)
                            .foregroundStyle(palette.accent)
                    }
                    if let average = data.stats.averageWattsWhileOn, scrubbed == nil {
                        RuleMark(y: .value("Average", average))
                            .foregroundStyle(palette.secondary.opacity(0.7))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .annotation(position: .top, alignment: .leading) {
                                Text("avg while on \(average.formatted(.number.precision(.fractionLength(0)))) W")
                                    .font(.caption2)
                                    .foregroundStyle(palette.secondary)
                            }
                    }
                }
                .chartXScale(domain: interval.start...interval.end)
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            // The line and reading follow the finger and clear when it lifts.
                            .chartScrub(onChanged: { location in
                                scrubDate = plotDate(at: location.x, proxy: proxy, geometry: geometry, clamped: true)
                            }, onEnded: { scrubDate = nil })
                    }
                }
                .chartXAxis { xAxis }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                        AxisGridLine().foregroundStyle(palette.muted)
                        AxisValueLabel().foregroundStyle(palette.secondary)
                    }
                }
                .frame(height: 160)
                .overlay {
                    if points.isEmpty { placeholder }
                }
            }
        }
    }

    // MARK: Tiles & footer

    private func tiles(_ stats: UsageStats) -> some View {
        Grid(horizontalSpacing: 10) {
            GridRow {
                StatTile(value: stats.averageWattsWhileOn, digits: 0, label: "avg W on")
                StatTile(value: stats.peakWatts, digits: 0, label: "peak W")
                Card(radius: 20, padding: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Self.duration(stats.runningTime))
                            .font(.system(size: 20, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(palette.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Text("PC on")
                            .font(.system(size: 13))
                            .foregroundStyle(palette.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder private var footer: some View {
        switch usage.state {
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(.orange)
        case .loading where usage.history.isEmpty:
            ProgressView().frame(maxWidth: .infinity)
        default:
            if let first = [usage.history.energy.first?.date, usage.history.power.first?.date].compactMap({ $0 }).min() {
                Text("History from \(first.formatted(date: .abbreviated, time: .shortened)). Tuya keeps reports for a limited time, so Ohm saves them on this device.")
                    .font(.footnote)
                    .foregroundStyle(palette.secondary)
            }
        }
    }

    private var placeholder: some View {
        Text(usage.state == .loading ? "Loading…" : "No data yet")
            .font(.footnote)
            .foregroundStyle(palette.secondary)
    }

    static func duration(_ seconds: TimeInterval) -> String {
        guard seconds >= 60 else { return "0 min" }
        return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 2))
    }
}
