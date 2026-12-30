import Charts
import OhmKit
import SwiftUI

/// Energy and power history for one device: a bar chart of kWh for a day, week, month or year,
/// a day's power curve, and average while on / peak / time on.
struct UsageView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    let device: SmartDevice

    var body: some View {
        // Looked up here because the app replaces the history when the connection or the plug's sensors change.
        if let usage = app.usage(for: device) {
            UsageContent(usage: usage, powersPC: (app.device(device.id) ?? device).powersPC)
        } else {
            Text("Connect Home Assistant to see usage.")
                .foregroundStyle(palette.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.background.ignoresSafeArea())
        }
    }
}

private struct UsageContent: View {
    @Environment(\.palette) private var palette
    let usage: UsageModel
    let powersPC: Bool

    @State private var kind: UsagePeriod.Kind = .day
    /// A moment in the period on screen; nil follows the current one, also past midnight.
    @State private var anchor: Date?
    /// Start of the tapped bar's hour, day or month; tap it again to clear.
    @State private var selectedBar: Date?
    @State private var appeared = false

    private var calendar: Calendar { usage.calendar }

    private var period: UsagePeriod { UsagePeriod(kind, containing: anchor ?? Date(), calendar: calendar) }

    private func show(_ period: UsagePeriod) {
        withAnimation(.snappy) {
            kind = period.kind
            // The middle, so it's still the same period if the home's time zone changes.
            anchor = period.contains(Date()) ? nil : period.interval.start.addingTimeInterval(period.interval.duration / 2)
            selectedBar = nil
        }
    }

    /// Everything derived from the history, computed once per render.
    private struct Snapshot {
        var period: UsagePeriod
        var buckets: [EnergyBucket]
        var stats: UsageStats
        var selected: EnergyBucket?
    }

    private func makeSnapshot() -> Snapshot {
        let period = period
        let buckets = usage.history.energyBuckets(for: period)
        return Snapshot(
            period: period,
            buckets: buckets,
            stats: usage.history.stats(for: period),
            selected: selectedBar.flatMap { selected in buckets.first { $0.start == selected } }
        )
    }

    var body: some View {
        let data = makeSnapshot()
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Usage")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(palette.text)

                Picker("Range", selection: Binding {
                    kind
                } set: { kind in
                    show(data.period.switched(to: kind, selected: selectedBar, firstData: usage.history.firstDate, now: Date()))
                }) {
                    ForEach(UsagePeriod.Kind.allCases) { Text($0.rawValue.capitalized).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                periodBar(data.period)
                header(data)
                energyCard(data)
                if kind == .day {
                    PowerCard(usage: usage, day: data.period, averageWatts: data.stats.averageWattsWhileOn, appeared: appeared)
                }
                tiles(data.stats)
                footer(data.stats)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .background(palette.background.ignoresSafeArea())
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .livePolling(every: LivePoll.usage, id: ObjectIdentifier(usage)) {
            let error = await usage.refreshIfNeeded()
            await loadPowerCurve() // Again, if it failed before.
            return error
        }
        .task(id: PowerCurveID(usage: ObjectIdentifier(usage), day: kind == .day ? data.period.interval : nil)) {
            await loadPowerCurve()
        }
        .refreshable {
            await usage.refresh()
            await loadPowerCurve()
        }
        .onAppear { withAnimation(.spring(duration: 0.8, bounce: 0.2).delay(0.1)) { appeared = true } }
        .sensoryFeedback(.selection, trigger: selectedBar)
        .sensoryFeedback(.selection, trigger: data.period.interval)
    }

    private struct PowerCurveID: Equatable {
        var usage: ObjectIdentifier
        var day: DateInterval?
    }

    private func loadPowerCurve() async {
        guard kind == .day else { return }
        await usage.loadPowerCurve(on: period.interval)
    }

    // MARK: Period and header

    private func periodBar(_ period: UsagePeriod) -> some View {
        let previous = period.previous(firstData: usage.history.firstDate)
        let next = period.next(now: Date())
        return HStack {
            stepButton("Previous \(period.kind.rawValue)", systemImage: "chevron.left", to: previous)
            Text(period.title(now: Date()))
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(palette.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.opacity)
                .frame(maxWidth: .infinity)
            stepButton("Next \(period.kind.rawValue)", systemImage: "chevron.right", to: next)
        }
    }

    private func stepButton(_ title: String, systemImage: String, to target: UsagePeriod?) -> some View {
        CircleIconButton(title: title, systemImage: systemImage) {
            if let target { show(target) }
        }
        .disabled(target == nil)
        .opacity(target == nil ? 0.35 : 1)
    }

    private func header(_ data: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(data.selected.map { label(for: $0, in: data.period) } ?? "Energy used")
                .font(.system(size: 16))
                .foregroundStyle(palette.secondary)
                .contentTransition(.opacity)
            BigReading(value: data.selected.map(\.kWh) ?? data.stats.totalKWh, unit: "kWh", size: 88, digits: 2)
        }
        .animation(.snappy, value: selectedBar)
    }

    private func label(for bucket: EnergyBucket, in period: UsagePeriod) -> String {
        let style = calendar.dateStyle
        switch period.kind {
        case .day:
            let time = style.hour().minute()
            return bucket.start.formatted(time) + "–" + bucket.interval.end.formatted(time)
        case .week, .month: return bucket.start.formatted(style.weekday(.wide).day().month())
        case .year: return bucket.start.formatted(style.month(.wide).year())
        }
    }

    // MARK: Energy bars

    private func energyCard(_ data: Snapshot) -> some View {
        Card(radius: 24, padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(energyTitle)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.secondary)
                    Spacer()
                    if let selected = data.selected, selected.kWh != nil, let opens = kind.opens {
                        openButton(UsagePeriod(opens, containing: selected.start, calendar: calendar))
                    }
                }
                Chart(data.buckets) { bucket in
                    // Drawn from start to end instead of by calendar unit, which has no room for the
                    // hour that a clock change repeats.
                    let inset = bucket.interval.duration * 0.1
                    RectangleMark(
                        xStart: .value("Start", bucket.start.addingTimeInterval(inset)),
                        xEnd: .value("End", bucket.interval.end.addingTimeInterval(-inset)),
                        yStart: .value("Zero", 0),
                        yEnd: .value("kWh", appeared ? bucket.kWh ?? 0 : 0)
                    )
                    .foregroundStyle(barColor(for: bucket, selected: data.selected))
                    .clipShape(.rect(cornerRadius: kind == .month ? 3 : 5))
                }
                .chartXScale(domain: data.period.interval.start...data.period.interval.end)
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .gesture(SpatialTapGesture().onEnded { tap in
                                guard let date = proxy.date(at: tap.location.x, in: geometry),
                                      let tapped = data.buckets.first(where: { $0.start <= date && date < $0.interval.end })
                                else { return }
                                withAnimation(.snappy) {
                                    selectedBar = selectedBar == tapped.start ? nil : tapped.start
                                }
                            })
                            // Slide along the bars: the selection follows the finger and stays after lifting.
                            .chartScrub(onChanged: { location in
                                guard let date = proxy.date(at: location.x, in: geometry, clamped: true),
                                      let under = data.buckets.last(where: { $0.start <= date }) ?? data.buckets.first,
                                      under.start != selectedBar else { return }
                                withAnimation(.snappy) { selectedBar = under.start }
                            }, onEnded: {})
                    }
                }
                .chartXAxis { xAxis(data) }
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
                    if data.stats.totalKWh == nil {
                        Text(usage.state == .loading ? "Loading…" : data.period.contains(Date()) ? "No data yet" : "No data")
                            .font(.footnote)
                            .foregroundStyle(palette.secondary)
                    }
                }
            }
        }
    }

    private var energyTitle: String {
        switch kind {
        case .day: "Energy per hour"
        case .week, .month: "Energy per day"
        case .year: "Energy per month"
        }
    }

    /// "Open December": leads from the selected bar to its own chart.
    private func openButton(_ target: UsagePeriod) -> some View {
        let style = calendar.dateStyle
        let name = target.interval.start.formatted(
            target.kind == .month ? style.month(.wide) : style.weekday(.abbreviated).day().month(.abbreviated)
        )
        return Button { show(target) } label: {
            HStack(spacing: 4) {
                Text("Open \(name)")
                Image(systemName: "chevron.right").imageScale(.small)
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(palette.accent)
            .contentShape(Rectangle().inset(by: -12))
        }
        .buttonStyle(.plain)
        .transition(.opacity)
    }

    private func barColor(for bucket: EnergyBucket, selected: EnergyBucket?) -> Color {
        guard let selected else { return palette.accent }
        return bucket.start == selected.start ? palette.accent : palette.accent.opacity(0.3)
    }

    @AxisContentBuilder private func xAxis(_ data: Snapshot) -> some AxisContent {
        if kind == .day {
            dayAxis(data.period, color: palette.secondary)
        } else {
            // A mark at every bar's edge centers the labels under the bars; a month only spells out one a week.
            let labeled = Set(stride(from: 0, to: data.buckets.count, by: kind == .month ? 7 : 1).map { data.buckets[$0].start })
            AxisMarks(values: data.buckets.map(\.start) + [data.period.interval.end]) { value in
                AxisValueLabel(centered: true, collisionResolution: .disabled) {
                    if let date = value.as(Date.self), labeled.contains(date) { Text(axisLabel(date)).fixedSize() }
                }
                .foregroundStyle(palette.secondary)
            }
        }
    }

    private func axisLabel(_ date: Date) -> String {
        let style = calendar.dateStyle
        return switch kind {
        case .day: date.formatted(style.hour())
        case .week: date.formatted(style.weekday(.abbreviated))
        case .month: date.formatted(style.day())
        case .year: date.formatted(style.month(.narrow))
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
                        Text(stats.onTime.map(Self.duration) ?? "–")
                            .font(.system(size: 20, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(palette.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Text(powersPC ? "PC on" : "On")
                            .font(.system(size: 13))
                            .foregroundStyle(palette.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder private func footer(_ stats: UsageStats) -> some View {
        if stats.isPartial {
            note("Average, peak and time on cover only part of this period.")
        }
        if case .failed(let message) = usage.state {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(.orange)
        }
        if let first = usage.history.firstDate {
            note("History from \(first.formatted(calendar.dateStyle.day().month(.abbreviated).year())).")
        } else if usage.state == .loading {
            ProgressView().frame(maxWidth: .infinity)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(palette.secondary)
    }

    static func duration(_ seconds: TimeInterval) -> String {
        guard seconds >= 60 else { return "0m" }
        // Narrow, and without minutes when they hardly matter, so a whole year still fits its tile.
        let units: Set<Duration.UnitsFormatStyle.Unit> = seconds < 100 * 3600 ? [.hours, .minutes] : [.hours]
        return Duration.seconds(seconds).formatted(.units(allowed: units, width: .narrow, maximumUnitCount: 2))
    }
}

// MARK: - Power curve

/// One day's power curve. A view of its own, so sliding along it doesn't redraw the rest.
private struct PowerCard: View {
    @Environment(\.palette) private var palette
    let usage: UsageModel
    let day: UsagePeriod
    let averageWatts: Double?
    let appeared: Bool

    /// Where a finger is on the curve while it slides along it.
    @State private var scrubDate: Date?

    var body: some View {
        let samples = usage.powerCurve(on: day.interval)
        let stretches = (samples ?? []).stretches
        let scrubbed = scrubDate.flatMap { (samples ?? []).sample(at: $0) }
        Card(radius: 24, padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Power")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.secondary)
                    Spacer()
                    if let scrubDate, samples?.isEmpty == false {
                        Text(reading(scrubbed, at: scrubDate))
                            .font(.system(size: 15, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(palette.text)
                    } else if samples?.contains(where: { $0.duration >= 3600 }) == true {
                        // Home Assistant has deleted this day's 5-minute rows.
                        Text("Hourly averages")
                            .font(.footnote)
                            .foregroundStyle(palette.secondary)
                    }
                }
                Chart {
                    // One line per stretch, so time that wasn't recorded stays empty.
                    ForEach(stretches) { stretch in
                        ForEach(stretch.points, id: \.date) { point in
                            AreaMark(
                                x: .value("Time", point.date), y: .value("W", appeared ? point.watts : 0),
                                series: .value("Stretch", stretch.id), stacking: .unstacked
                            )
                            .interpolationMethod(.monotone)
                            .foregroundStyle(
                                LinearGradient(colors: [palette.accent.opacity(0.35), palette.accent.opacity(0.02)],
                                               startPoint: .top, endPoint: .bottom)
                            )
                            LineMark(
                                x: .value("Time", point.date), y: .value("W", appeared ? point.watts : 0),
                                series: .value("Stretch", stretch.id)
                            )
                            .interpolationMethod(.monotone)
                            .foregroundStyle(palette.accent)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                        }
                    }
                    if let scrubDate, !stretches.isEmpty {
                        RuleMark(x: .value("Time", scrubbed?.middle ?? scrubDate))
                            .foregroundStyle(palette.secondary.opacity(0.6))
                            .lineStyle(StrokeStyle(lineWidth: 1))
                    }
                    if let scrubbed {
                        PointMark(x: .value("Time", scrubbed.middle), y: .value("W", scrubbed.watts))
                            .symbolSize(70)
                            .foregroundStyle(palette.accent)
                    }
                    if let averageWatts, scrubDate == nil, !stretches.isEmpty {
                        RuleMark(y: .value("Average", averageWatts))
                            .foregroundStyle(palette.secondary.opacity(0.7))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .annotation(position: .top, alignment: .leading) {
                                Text("avg while on \(averageWatts.formatted(.number.precision(.fractionLength(0)))) W")
                                    .font(.caption2)
                                    .foregroundStyle(palette.secondary)
                            }
                    }
                }
                .chartXScale(domain: day.interval.start...day.interval.end)
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            // The line and reading follow the finger and clear when it lifts.
                            .chartScrub(onChanged: { location in
                                scrubDate = proxy.date(at: location.x, in: geometry, clamped: true)
                            }, onEnded: { scrubDate = nil })
                    }
                }
                .chartXAxis { dayAxis(day, color: palette.secondary) }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                        AxisGridLine().foregroundStyle(palette.muted)
                        AxisValueLabel().foregroundStyle(palette.secondary)
                    }
                }
                .frame(height: 160)
                .overlay {
                    if stretches.isEmpty {
                        Text(placeholder(isLoaded: samples != nil))
                            .font(.footnote)
                            .foregroundStyle(palette.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
            }
        }
        .onChange(of: day) { scrubDate = nil }
    }

    /// "14:05 · 92 W", "14:00–15:00 · 92 W" for an hourly average, "14:05 · no data" in a gap.
    private func reading(_ sample: PowerSample?, at date: Date) -> String {
        let time = day.calendar.dateStyle.hour().minute()
        guard let sample else { return "\(date.formatted(time)) · no data" }
        let span = sample.start.formatted(time) + (sample.duration >= 3600 ? "–" + sample.end.formatted(time) : "")
        return "\(span) · \(sample.watts.formatted(.number.precision(.fractionLength(0)))) W"
    }

    private func placeholder(isLoaded: Bool) -> String {
        if day.contains(Date()) { return usage.state == .loading ? "Loading…" : "No data yet" }
        if isLoaded { return "No data" }
        return usage.powerCurveError(on: day.interval) ?? "Loading…"
    }
}

// MARK: - Shared chart parts

/// Labels a day's chart at 0:00, 6:00, 12:00 and 18:00, also on days with a clock change.
private func dayAxis(_ day: UsagePeriod, color: Color) -> some AxisContent {
    let hours = [0, 6, 12, 18].compactMap { hour in
        hour == 0 ? day.interval.start : day.calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day.interval.start)
    }
    return AxisMarks(values: hours) { value in
        AxisValueLabel {
            if let date = value.as(Date.self) { Text(date.formatted(day.calendar.dateStyle.hour())) }
        }
        .foregroundStyle(color)
    }
}

extension ChartProxy {
    /// The date under `x` (in the overlay's coordinates). With `clamped`, a point past either edge
    /// of the plot reads as the edge, so dragging off the chart keeps the first or last value.
    fileprivate func date(at x: CGFloat, in geometry: GeometryProxy, clamped: Bool = false) -> Date? {
        guard let plotFrame else { return nil }
        let frame = geometry[plotFrame]
        var plotX = x - frame.origin.x
        if clamped { plotX = min(max(plotX, 0), max(frame.width - 1, 0)) }
        return value(atX: plotX)
    }
}
