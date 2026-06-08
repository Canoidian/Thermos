import SwiftUI

struct PopoverContentView: View {
    @ObservedObject var daemon: ThermosDaemon
    @State private var isHoveringQuit = false
    
    // Curated Harmonious Color Palette
    var statusColor: Color {
        if daemon.safetyAlertTriggered { return Color(red: 1.0, green: 0.31, blue: 0.31) } // Danger Red
        if daemon.isProtectionActive { return Color(red: 0.2, green: 0.84, blue: 0.56) } // Emerald Green
        if daemon.manualOverride { return Color(red: 1.0, green: 0.62, blue: 0.2) } // Coral Orange
        return Color(red: 0.28, green: 0.52, blue: 0.95) // Ice Blue
    }
    
    var body: some View {
        ZStack {
            VisualEffectView()
                .edgesIgnoringSafeArea(.all)
            
            VStack(spacing: 10) {
                // MARK: - Header
                HStack(alignment: .center) {
                    HStack(spacing: 8) {
                        Image(systemName: daemon.isProtectionActive ? "shield.fill" : "thermometer.medium")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(statusColor)
                            .shadow(color: statusColor.opacity(0.3), radius: 4)
                        
                        Text("Thermos")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundColor(.primary)
                    }
                    
                    Spacer()
                    
                    // Mode Badge
                    Text(daemon.currentMode.uppercased())
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(statusColor.opacity(0.15))
                        )
                        .overlay(
                            Capsule()
                                .stroke(statusColor.opacity(0.3), lineWidth: 1)
                        )
                        .foregroundColor(statusColor)
                }
                .padding(.top, 4)
                
                // MARK: - Readout Cards Grid
                HStack(spacing: 12) {
                    // Battery Temperature Card
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 10))
                                .foregroundColor(.yellow)
                            Text("BATTERY")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(.secondary)
                        }
                        
                        if daemon.hasBattery && daemon.currentBatteryTemp > 0 {
                            HStack(alignment: .firstTextBaseline, spacing: 2) {
                                Text(String(format: "%.1f", daemon.currentBatteryTemp))
                                    .font(.system(size: 24, weight: .bold, design: .rounded))
                                    .foregroundColor(tempColor(daemon.currentBatteryTemp))
                                Text("°C")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(.secondary)
                            }
                        } else {
                            Text("--°C")
                                .font(.system(size: 24, weight: .bold, design: .rounded))
                                .foregroundColor(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color.primary.opacity(0.03))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.primary.opacity(0.06), lineWidth: 1)
                    )
                    
                    // Fan Speed Card
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: "wind")
                                .font(.system(size: 10))
                                .foregroundColor(.cyan)
                            Text("FANS")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(.secondary)
                        }
                        
                        if daemon.hasFans && daemon.currentFanSpeed >= 0 {
                            HStack(alignment: .firstTextBaseline, spacing: 2) {
                                Text(String(format: "%.0f", daemon.currentFanSpeed))
                                    .font(.system(size: 24, weight: .bold, design: .rounded))
                                    .foregroundColor(.primary)
                                Text("RPM")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(.secondary)
                            }
                        } else {
                            Text("-- RPM")
                                .font(.system(size: 24, weight: .bold, design: .rounded))
                                .foregroundColor(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color.primary.opacity(0.03))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.primary.opacity(0.06), lineWidth: 1)
                    )
                }
                
                // CPU Info and Fan speed progress bar
                VStack(spacing: 8) {
                    if daemon.currentCPUTemp > 0 {
                        HStack {
                            Label {
                                Text("CPU Temperature")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(.secondary)
                            } icon: {
                                Image(systemName: "cpu")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary)
                            }
                            
                            Spacer()
                            
                            Text(String(format: "%.1f°C", daemon.currentCPUTemp))
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundColor(tempColor(daemon.currentCPUTemp))
                        }
                        .padding(.horizontal, 4)
                    }
                    
                    if daemon.hasFans && daemon.currentFanSpeed >= 0 {
                        // Progress bar visualising current speed relative to bounds
                        VStack(spacing: 3) {
                            HStack {
                                Text("Fan Output")
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundColor(.secondary)
                                Spacer()
                                let range = daemon.maxFanSpeed - daemon.minFanSpeed
                                let pct = range > 0 ? max(0, min(100, (daemon.currentFanSpeed - daemon.minFanSpeed) / range * 100)) : 0
                                Text(String(format: "%.0f%%", pct))
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(.secondary)
                            }
                            
                            GeometryReader { geo in
                                let range = daemon.maxFanSpeed - daemon.minFanSpeed
                                let fraction = range > 0 ? CGFloat(max(0, min(1.0, (daemon.currentFanSpeed - daemon.minFanSpeed) / range))) : 0
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.primary.opacity(0.06))
                                    Capsule()
                                        .fill(LinearGradient(gradient: Gradient(colors: [.cyan, Color(red: 0.28, green: 0.52, blue: 0.95)]), startPoint: .leading, endPoint: .trailing))
                                        .frame(width: geo.size.width * fraction)
                                }
                            }
                            .frame(height: 4)
                        }
                        .padding(.horizontal, 4)
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.015)))
                
                // Safety warning banner
                if daemon.safetyAlertTriggered {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundColor(.white)
                        Text("Critical temperature. Auto-control re-engaged.")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.white)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color(red: 1.0, green: 0.31, blue: 0.31).opacity(0.95))
                    .cornerRadius(8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
                
                Divider()
                    .opacity(0.5)
                
                // MARK: - Battery Protect Mode Card
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: $daemon.batteryProtectMode.animation(.spring(response: 0.3, dampingFraction: 0.7))) {
                        HStack(spacing: 8) {
                            Image(systemName: daemon.batteryProtectMode ? "shield.fill" : "shield")
                                .font(.system(size: 13))
                                .foregroundColor(daemon.batteryProtectMode
                                    ? Color(red: 0.2, green: 0.84, blue: 0.56)
                                    : .secondary)
                            
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Battery Protect Mode")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(.primary)
                                Text("Auto-cool to prevent degradation")
                                    .font(.system(size: 9))
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    .toggleStyle(SwitchToggleStyle())
                    
                    if daemon.batteryProtectMode {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Target Temperature")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(.secondary)
                                Spacer()
                                Text(String(format: "%.0f°C", daemon.targetTemperature))
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundColor(Color(red: 0.2, green: 0.84, blue: 0.56))
                            }
                            Slider(value: $daemon.targetTemperature, in: 30...45, step: 1)
                                .accentColor(Color(red: 0.2, green: 0.84, blue: 0.56))
                        }
                        .padding(.leading, 24)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(daemon.batteryProtectMode ? Color.primary.opacity(0.02) : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(daemon.batteryProtectMode ? Color.primary.opacity(0.06) : Color.clear, lineWidth: 1)
                )
                
                // MARK: - Manual Override Card
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: $daemon.manualOverride.animation(.spring(response: 0.3, dampingFraction: 0.7))) {
                        HStack(spacing: 8) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 13))
                                .foregroundColor(daemon.manualOverride ? Color(red: 1.0, green: 0.62, blue: 0.2) : .secondary)
                            
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Manual Override")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(daemon.isProtectionActive ? .secondary : .primary)
                                if daemon.isProtectionActive {
                                    Text("Disabled during protection cooling")
                                        .font(.system(size: 9))
                                        .foregroundColor(Color(red: 1.0, green: 0.62, blue: 0.2))
                                } else {
                                    Text("Set custom fan target speed")
                                        .font(.system(size: 9))
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                    .toggleStyle(SwitchToggleStyle())
                    .disabled(daemon.isProtectionActive)
                    
                    if daemon.manualOverride && !daemon.isProtectionActive {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Manual Fan Speed")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(.secondary)
                                Spacer()
                                let rpm = daemon.minFanSpeed + (daemon.maxFanSpeed - daemon.minFanSpeed) * daemon.manualFanSpeedPercent / 100.0
                                Text(String(format: "%.0f%% (%.0f RPM)", daemon.manualFanSpeedPercent, rpm))
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundColor(Color(red: 1.0, green: 0.62, blue: 0.2))
                            }
                            Slider(value: $daemon.manualFanSpeedPercent, in: 0...100, step: 5)
                                .accentColor(Color(red: 1.0, green: 0.62, blue: 0.2))
                        }
                        .padding(.leading, 24)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(daemon.manualOverride && !daemon.isProtectionActive ? Color.primary.opacity(0.02) : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(daemon.manualOverride && !daemon.isProtectionActive ? Color.primary.opacity(0.06) : Color.clear, lineWidth: 1)
                )

                // MARK: - General Settings Card
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: $daemon.launchAtLogin) {
                        HStack(spacing: 8) {
                            Image(systemName: daemon.launchAtLogin ? "app.badge.fill" : "app.badge")
                                .font(.system(size: 13))
                                .foregroundColor(daemon.launchAtLogin ? Color(red: 0.28, green: 0.52, blue: 0.95) : .secondary)

                            VStack(alignment: .leading, spacing: 1) {
                                Text("Launch at Login")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(.primary)
                                Text("Start Thermos automatically on startup")
                                    .font(.system(size: 9))
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    .toggleStyle(SwitchToggleStyle())
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(daemon.launchAtLogin ? Color.primary.opacity(0.02) : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(daemon.launchAtLogin ? Color.primary.opacity(0.06) : Color.clear, lineWidth: 1)
                )
                
                Spacer()
                Divider()
                    .opacity(0.5)
                
                // MARK: - Footer
                HStack {
                    Text("v1.0.0")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(Color.secondary.opacity(0.6))
                    
                    Spacer()
                    
                    Button(action: { NSApp.terminate(nil) }) {
                        Label("Quit", systemImage: "power")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(isHoveringQuit ? .red : .secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(isHoveringQuit ? Color.red.opacity(0.1) : Color.clear)
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        withAnimation(.easeOut(duration: 0.2)) {
                            isHoveringQuit = hovering
                        }
                    }
                }
                .padding(.bottom, 2)
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 14)
        }
        .frame(width: 310, height: 480)
    }
    
    private func tempColor(_ temp: Float) -> Color {
        if temp >= 50 { return Color(red: 1.0, green: 0.31, blue: 0.31) }
        if temp >= 40 { return Color(red: 1.0, green: 0.62, blue: 0.2) }
        return Color(red: 0.2, green: 0.84, blue: 0.56)
    }
}

// MARK: - macOS Visual Effect glassmorphic background wrapper
struct VisualEffectView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .active
        view.material = .popover
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
