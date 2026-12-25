import SwiftUI
import Network
import UIKit
import Observation

/// Watches battery level/charging and whether we're on Wi-Fi, cellular or offline.
@MainActor
@Observable
final class DeviceStatus {
    static let shared = DeviceStatus()

    enum Connection { case wifi, cellular, wired, offline }

    var batteryLevel: Float = -1          // 0...1, or -1 if unknown (simulator)
    var charging = false
    var connection: Connection = .wifi

    @ObservationIgnored private let monitor = NWPathMonitor()

    private init() {
        let device = UIDevice.current
        device.isBatteryMonitoringEnabled = true
        updateBattery()
        NotificationCenter.default.addObserver(forName: UIDevice.batteryLevelDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { DeviceStatus.shared.updateBattery() }
        }
        NotificationCenter.default.addObserver(forName: UIDevice.batteryStateDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { DeviceStatus.shared.updateBattery() }
        }
        monitor.pathUpdateHandler = { path in
            let c: Connection
            if path.status != .satisfied { c = .offline }
            else if path.usesInterfaceType(.wifi) { c = .wifi }
            else if path.usesInterfaceType(.cellular) { c = .cellular }
            else { c = .wired }
            Task { @MainActor in DeviceStatus.shared.connection = c }
        }
        monitor.start(queue: DispatchQueue(label: "expedition.network"))
    }

    private func updateBattery() {
        let device = UIDevice.current
        batteryLevel = device.batteryLevel
        charging = device.batteryState == .charging || device.batteryState == .full
    }
}

/// Compact clock + battery + connection, shown in the pill when the system status bar is hidden.
struct PillStatus: View {
    @Environment(BrowserModel.self) private var browser
    private let status = DeviceStatus.shared

    var body: some View {
        Button {
            browser.revealStatusBar(for: 3)   // peek at the real status bar
        } label: {
            VStack(spacing: 1) {
                TimelineView(.everyMinute) { context in
                    Text(context.date, format: .dateTime.hour().minute())
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .lineLimit(1)
                        .fixedSize()
                }
                HStack(spacing: 3) {
                    if let icon = connectionIcon {
                        Image(systemName: icon)
                            .font(.system(size: 8, weight: .semibold))
                    }
                    Image(systemName: batteryIcon)
                        .font(.system(size: 10, weight: .regular))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(batteryColor)
                }
            }
            .foregroundStyle(.primary)
            .frame(minWidth: 40, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityText)
    }

    private var connectionIcon: String? {
        switch status.connection {
        case .wifi: "wifi"
        case .cellular: "antenna.radiowaves.left.and.right"
        case .wired: "network"
        case .offline: "wifi.slash"
        }
    }

    private var batteryIcon: String {
        if status.charging { return "battery.100percent.bolt" }
        let l = status.batteryLevel
        guard l >= 0 else { return "battery.100percent" }
        switch l {
        case ..<0.13: return "battery.0percent"
        case ..<0.38: return "battery.25percent"
        case ..<0.63: return "battery.50percent"
        case ..<0.88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    private var batteryColor: Color {
        if status.charging { return .green }
        let l = status.batteryLevel
        return (l >= 0 && l < 0.2) ? .red : .primary
    }

    private var accessibilityText: String {
        let level = status.batteryLevel >= 0 ? "\(Int(status.batteryLevel * 100)) percent battery" : ""
        return "Time and status. \(level). Tap to show the status bar."
    }
}
