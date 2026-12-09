import IslandCore
import IslandPlatform
import SwiftUI

/// Connected accessories and their charge, under the system stats in the open island. Draws nothing when no
/// accessory reports a level; reading only runs while this view is on screen.
struct DeviceBatteryStrip: View {
    let service: DeviceBatteryService
    var maxDevices = 3

    var body: some View {
        let devices = Array(service.devices.prefix(maxDevices))
        ZStack {
            if !devices.isEmpty {
                HStack(spacing: 0) {
                    ForEach(Array(devices.enumerated()), id: \.element.id) { index, device in
                        if index > 0 { Spacer(minLength: 10) }
                        DeviceBatteryChip(device: device)
                    }
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: devices.count == 1 ? .leading : .center)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.06)))
                .padding(.top, 2)
                .transition(.opacity)
            }
        }
        .onAppear { service.addViewer() }
        .onDisappear { service.removeViewer() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Devices")
    }
}

struct DeviceBatteryChip: View {
    let device: DeviceBattery

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: device.symbol)
                .font(.system(size: 13, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 18)
            HStack(spacing: 6) {
                ForEach(device.parts, id: \.label) { part in
                    HStack(spacing: 2) {
                        if !part.label.isEmpty {
                            Text(part.label).foregroundStyle(.white.opacity(0.5))
                        }
                        Text("\(part.level)%")
                            .foregroundStyle(part.level <= 20 ? Color.red : .white)
                    }
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                }
            }
            .fixedSize()
        }
        .help(DeviceBatteryRules.shortName(device.name))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(device.accessibilityText)
    }
}
