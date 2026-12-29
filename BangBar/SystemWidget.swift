import AppKit
import Combine
import Darwin
import SwiftUI

struct SystemWidget: View {
    let isActive: Bool
    @StateObject private var metrics = SystemMetricsService()
    @Environment(\.panelTheme.accent) private var accentColor

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: batterySymbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accentColor)

                Text(batteryLabel)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.72))

                Spacer()

                PulsingStatusDot(color: NSColor(statusColor), isPulsing: isActive)
                    .frame(width: 22, height: 22)

                Text(metrics.statusLabel)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(statusColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(height: 18)

            HStack(spacing: 7) {
                SystemMetricCard(
                    title: "CPU",
                    history: metrics.cpuHistory,
                    color: accentColor
                )

                Rectangle()
                    .fill(Color.white.opacity(0.14))
                    .frame(width: 1, height: 38)

                SystemMetricCard(
                    title: "RAM",
                    history: metrics.memoryHistory,
                    color: accentColor
                )
            }
            .frame(height: 57)

            HStack(spacing: 5) {
                Image(systemName: "internaldrive")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .frame(width: 14)

                Text(diskLabel)
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .lineLimit(1)

                Spacer(minLength: 0)

                Button(action: copyIPAddress) {
                    HStack(spacing: 4) {
                        Image(systemName: metrics.ipAddress == nil ? "wifi.slash" : "network")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(accentColor)
                        Text(metrics.ipAddress ?? "Offline")
                            .font(.system(size: 8, weight: .medium, design: .monospaced))
                            .lineLimit(1)
                    }
                    .foregroundStyle(metrics.ipAddress == nil ? statusColor : .white.opacity(0.72))
                }
                .buttonStyle(.plain)
                .disabled(metrics.ipAddress == nil)
                .help(metrics.ipAddress == nil ? "No active IPv4 address" : "Copy local IP address")
            }
            .foregroundStyle(.white.opacity(0.72))
            .frame(height: 17)
        }
        .frame(width: PanelLayout.systemWidgetWidth, height: PanelLayout.nowPlayingWidgetHeight)
        .onAppear {
            updateActivity()
        }
        .onChange(of: isActive) { _, _ in
            updateActivity()
        }
        .onDisappear {
            metrics.stop()
        }
    }

    private var statusColor: Color {
        metrics.needsAttention ? .orange : accentColor
    }

    private var batterySymbol: String {
        BatteryStatus.symbolName(level: metrics.batteryLevel, isCharging: metrics.isCharging)
    }

    private var batteryLabel: String {
        if let batteryLevel = metrics.batteryLevel {
            return "\(batteryLevel)%\(metrics.isCharging ? " ⚡" : "")"
        }
        return "—"
    }

    private var diskLabel: String {
        metrics.diskFreeGB.map { "\($0)GB" } ?? "—"
    }

    private func updateActivity() {
        if isActive {
            metrics.start()
        } else {
            metrics.stop()
        }
    }

    private func copyIPAddress() {
        guard let ipAddress = metrics.ipAddress else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ipAddress, forType: .string)
    }
}

/// A Core Animation pulse: a repeatForever SwiftUI animation re-lays out the whole panel every display frame.
private struct PulsingStatusDot: NSViewRepresentable {
    let color: NSColor
    let isPulsing: Bool

    func makeNSView(context: Context) -> PulsingStatusDotView {
        PulsingStatusDotView()
    }

    func updateNSView(_ view: PulsingStatusDotView, context: Context) {
        view.update(color: color, isPulsing: isPulsing)
    }
}

private final class PulsingStatusDotView: NSView {
    private static let pulseKey = "pulse"

    private let ring = CALayer()
    private let dot = CALayer()
    private var isPulsing = false

    /// Starts in the resting look the pulse breathes out of.
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        ring.bounds = CGRect(x: 0, y: 0, width: 19, height: 19)
        ring.cornerRadius = 9.5
        ring.borderWidth = 1
        ring.opacity = 0.42
        ring.transform = CATransform3DMakeScale(0.9, 0.9, 1)
        dot.bounds = CGRect(x: 0, y: 0, width: 6, height: 6)
        dot.cornerRadius = 3
        dot.shadowOffset = .zero
        dot.shadowOpacity = 0.45
        dot.shadowRadius = 3
        let noActions: [String: CAAction] = [
            "position": NSNull(), "borderColor": NSNull(), "backgroundColor": NSNull(), "shadowColor": NSNull()
        ]
        for layer in [ring, dot] {
            layer.actions = noActions
            self.layer?.addSublayer(layer)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        ring.position = center
        dot.position = center
    }

    /// The pulse runs only while on screen; a window that comes back restarts it.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyPulse()
    }

    func update(color: NSColor, isPulsing: Bool) {
        ring.borderColor = color.cgColor
        dot.backgroundColor = color.cgColor
        dot.shadowColor = color.cgColor
        guard isPulsing != self.isPulsing else { return }
        self.isPulsing = isPulsing
        applyPulse()
    }

    private func applyPulse() {
        ring.removeAnimation(forKey: Self.pulseKey)
        dot.removeAnimation(forKey: Self.pulseKey)
        guard isPulsing, window != nil else { return }
        ring.add(pulse([("opacity", 0.42, 0.16), ("transform.scale", 0.9, 1.32)]), forKey: Self.pulseKey)
        dot.add(pulse([("shadowOpacity", 0.45, 0.9), ("shadowRadius", 3, 7)]), forKey: Self.pulseKey)
    }

    private func pulse(_ properties: [(keyPath: String, from: CGFloat, to: CGFloat)]) -> CAAnimationGroup {
        let group = CAAnimationGroup()
        group.animations = properties.map { property in
            let animation = CABasicAnimation(keyPath: property.keyPath)
            animation.fromValue = property.from
            animation.toValue = property.to
            return animation
        }
        group.duration = 1.55
        group.autoreverses = true
        group.repeatCount = .infinity
        group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        group.preferredFrameRateRange = .ambientAnimation
        return group
    }
}

private struct SystemMetricCard: View {
    let title: String
    let history: MetricHistory
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.62))

                Spacer(minLength: 2)

                // Room for the longest value; the shown one sits at its trailing edge.
                MetricValueText(value: 100)
                    .hidden()
                    .overlay { PanelIsland(takesClicks: false) { MetricValueReader(history: history) } }
            }

            MetricDotGrid()
                .overlay { MetricSparkline(history: history, color: NSColor(color)) }
        }
    }
}

private struct MetricValueReader: View {
    @ObservedObject var history: MetricHistory

    var body: some View {
        MetricValueText(value: history.current)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
    }
}

private struct MetricValueText: View {
    let value: Int

    var body: some View {
        Text("\(value)%")
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(.white.opacity(0.82))
    }
}

/// Core Animation layers: the endpoint glides after every reading, and SwiftUI laid out the whole panel for each
/// frame of that.
private struct MetricSparkline: NSViewRepresentable {
    let history: MetricHistory
    let color: NSColor

    func makeNSView(context: Context) -> MetricSparklineView {
        MetricSparklineView()
    }

    func updateNSView(_ view: MetricSparklineView, context: Context) {
        view.update(history: history, color: color)
    }
}

private final class MetricSparklineView: NSView {
    private static let glideDuration: CFTimeInterval = 0.35

    private let area = CAGradientLayer()
    private let areaMask = CAShapeLayer()
    private let line = CAShapeLayer()
    private let endpoint = CALayer()
    private var values: [Double] = []
    private var history: MetricHistory?
    private var subscription: AnyCancellable?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        area.startPoint = CGPoint(x: 0.5, y: 1)
        area.endPoint = CGPoint(x: 0.5, y: 0)
        area.mask = areaMask
        line.fillColor = nil
        line.lineWidth = 1.5
        line.lineCap = .round
        line.lineJoin = .round
        line.shadowOffset = .zero
        line.shadowOpacity = 0.62
        line.shadowRadius = 4
        endpoint.bounds = CGRect(x: 0, y: 0, width: 4, height: 4)
        endpoint.cornerRadius = 2
        endpoint.shadowOffset = .zero
        endpoint.shadowOpacity = 0.9
        endpoint.shadowRadius = 2
        [area, line, endpoint].forEach { layer?.addSublayer($0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        draw(glides: false)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        [area, areaMask, line, endpoint].forEach { $0.contentsScale = scale }
    }

    func update(history: MetricHistory, color: NSColor) {
        withoutImplicitAnimations {
            area.colors = [color.withAlphaComponent(0.34).cgColor, color.withAlphaComponent(0.02).cgColor]
            line.strokeColor = color.cgColor
            line.shadowColor = color.cgColor
            endpoint.backgroundColor = color.cgColor
            endpoint.shadowColor = color.cgColor
        }
        guard history !== self.history else { return }
        self.history = history
        values = history.values
        draw(glides: false)
        subscription = history.$values.dropFirst().sink { [weak self] values in
            self?.values = values
            self?.draw(glides: true)
        }
    }

    private func draw(glides: Bool) {
        guard bounds.width > 0, !values.isEmpty else { return }
        let points = values.enumerated().map { index, value in
            CGPoint(
                x: values.count > 1 ? bounds.width * CGFloat(index) / CGFloat(values.count - 1) : bounds.maxX,
                y: height(of: value)
            )
        }
        let linePath = CGMutablePath()
        linePath.addLines(between: points)
        let areaPath = CGMutablePath()
        areaPath.addLines(between: [.zero] + points + [CGPoint(x: bounds.maxX, y: 0)])
        areaPath.closeSubpath()

        let position = CGPoint(
            x: max(2, bounds.width - 2),
            y: max(2, min(bounds.height - 2, height(of: values[values.count - 1])))
        )
        let shownPosition = endpoint.presentation()?.position ?? endpoint.position
        withoutImplicitAnimations {
            [area, areaMask, line].forEach { $0.frame = bounds }
            areaMask.path = areaPath
            line.path = linePath
            endpoint.position = position
        }
        guard glides, shownPosition != position else { return }
        let glide = CABasicAnimation(keyPath: "position")
        glide.fromValue = shownPosition
        glide.duration = Self.glideDuration
        glide.timingFunction = CAMediaTimingFunction(name: .easeOut)
        endpoint.add(glide, forKey: "glide")
    }

    private func height(of value: Double) -> CGFloat {
        bounds.height * min(max(value, 0), 100) / 100
    }

    private func withoutImplicitAnimations(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}

private struct MetricDotGrid: View {
    private let spacing: CGFloat = 8
    private let dotSize: CGFloat = 1.25

    var body: some View {
        Canvas { context, size in
            var dots = Path()
            var y = spacing / 2

            while y < size.height {
                var x = spacing / 2
                while x < size.width {
                    dots.addEllipse(
                        in: CGRect(
                            x: x - dotSize / 2,
                            y: y - dotSize / 2,
                            width: dotSize,
                            height: dotSize
                        )
                    )
                    x += spacing
                }
                y += spacing
            }

            context.fill(dots, with: .color(.white.opacity(0.24)))
        }
        .allowsHitTesting(false)
    }
}

/// The latest readings of one metric. Separate from the service, so a reading re-renders only its own card.
final class MetricHistory: ObservableObject {
    private static let maximumCount = 24
    @Published private(set) var values: [Double] = [0]
    private(set) var current = 0

    func record(_ value: Int) {
        current = value
        values = (values + [Double(value)]).suffix(Self.maximumCount)
    }
}

@MainActor
final class SystemMetricsService: NSObject, ObservableObject {
    @Published private(set) var isCPUHigh = false
    @Published private(set) var isMemoryHigh = false
    @Published private(set) var batteryLevel: Int?
    @Published private(set) var isCharging = false
    @Published private(set) var diskFreeGB: Int?
    @Published private(set) var ipAddress: String?
    @Published private(set) var thermalState = ProcessInfo.processInfo.thermalState
    let cpuHistory = MetricHistory()
    let memoryHistory = MetricHistory()

    private var timer: Timer?
    private var previousCPUTicks: [UInt64]?
    private var lastAuxiliaryRefresh: Date?
    private var lastDiskRefresh: Date?

    var needsAttention: Bool { statusLabel != "GOOD" }

    var statusLabel: String {
        switch thermalState {
        case .serious: return "WARM"
        case .critical: return "HOT"
        default:
            if ipAddress == nil { return "OFFLINE" }
            if let batteryLevel, batteryLevel <= 15 { return "LOW BAT" }
            if let diskFreeGB, diskFreeGB < 10 { return "LOW DISK" }
            if isCPUHigh { return "CPU HIGH" }
            if isMemoryHigh { return "RAM HIGH" }
            return "GOOD"
        }
    }

    func start() {
        guard timer == nil else { return }
        refresh(forceSlowMetrics: true)
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 0.25
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func refresh(forceSlowMetrics: Bool = false) {
        let now = Date()
        cpuHistory.record(readCPUUsage())
        memoryHistory.record(Self.readMemoryUsage())
        // Assigned only on change: every assignment lays the panel out again, and this runs every two seconds.
        update(\.isCPUHigh, to: cpuHistory.current >= 90)
        update(\.isMemoryHigh, to: memoryHistory.current >= 90)
        update(\.thermalState, to: ProcessInfo.processInfo.thermalState)

        if forceSlowMetrics
            || lastAuxiliaryRefresh.map({ now.timeIntervalSince($0) >= 30 }) != false {
            let battery = BatteryStatus.current()
            update(\.batteryLevel, to: battery?.level)
            update(\.isCharging, to: battery?.isCharging ?? false)
            update(\.ipAddress, to: Self.readLocalIPv4Address())
            lastAuxiliaryRefresh = now
        }

        if forceSlowMetrics
            || lastDiskRefresh.map({ now.timeIntervalSince($0) >= 5 * 60 }) != false {
            lastDiskRefresh = now
            refreshDiskFreeGB()
        }
    }

    /// The system answers from another process and can take tens of milliseconds.
    private func refreshDiskFreeGB() {
        Task { [weak self] in
            let freeGB = await Task.detached(priority: .utility) { Self.readDiskFreeGB() }.value
            self?.update(\.diskFreeGB, to: freeGB)
        }
    }

    private func update<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<SystemMetricsService, Value>, to value: Value) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }

    private func readCPUUsage() -> Int {
        guard let ticks = Self.readCPUTicks() else { return cpuHistory.current }
        defer { previousCPUTicks = ticks }
        guard let previousCPUTicks else { return 0 }

        let deltas = zip(ticks, previousCPUTicks).map { current, previous in
            current >= previous ? current - previous : 0
        }
        let total = deltas.reduce(0, +)
        guard total > 0 else { return cpuHistory.current }
        let idle = deltas[Int(CPU_STATE_IDLE)]
        return Int(((Double(total - idle) / Double(total)) * 100).rounded())
    }

    private static func readCPUTicks() -> [UInt64]? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { reboundPointer in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, reboundPointer, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3].map(UInt64.init)
    }

    private static func readMemoryUsage() -> Int {
        var statistics = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let result = withUnsafeMutablePointer(to: &statistics) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { reboundPointer in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, reboundPointer, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }

        let pageSize = UInt64(vm_kernel_page_size)
        let usedPages = UInt64(statistics.active_count)
            + UInt64(statistics.wire_count)
            + UInt64(statistics.compressor_page_count)
        let totalMemory = ProcessInfo.processInfo.physicalMemory
        guard totalMemory > 0 else { return 0 }
        return min(100, Int((Double(usedPages * pageSize) / Double(totalMemory) * 100).rounded()))
    }

    private nonisolated static func readDiskFreeGB() -> Int {
        let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let bytes = values?.volumeAvailableCapacityForImportantUsage else { return 0 }
        return max(0, Int(bytes / 1_000_000_000))
    }

    private static func readLocalIPv4Address() -> String? {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let firstInterface = interfaces else { return nil }
        defer { freeifaddrs(interfaces) }

        var candidates: [(priority: Int, address: String)] = []
        var interface = firstInterface
        while true {
            let value = interface.pointee
            if let address = value.ifa_addr,
               address.pointee.sa_family == UInt8(AF_INET),
               value.ifa_flags & UInt32(IFF_UP) != 0,
               value.ifa_flags & UInt32(IFF_LOOPBACK) == 0 {
                let name = String(cString: value.ifa_name)
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let result = getnameinfo(
                    address,
                    socklen_t(address.pointee.sa_len),
                    &host,
                    socklen_t(host.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
                if result == 0 {
                    let priority = name == "en0" ? 0 : (name.hasPrefix("en") ? 1 : 2)
                    candidates.append((priority, String(cString: host)))
                }
            }

            guard let next = value.ifa_next else { break }
            interface = next
        }
        return candidates.min { $0.priority < $1.priority }?.address
    }
}
