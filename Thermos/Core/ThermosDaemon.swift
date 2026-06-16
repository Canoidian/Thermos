import Foundation
import Combine
import ServiceManagement

public class ThermosDaemon: ObservableObject {
    private let smc: SMCProtocol
    private let queue = DispatchQueue(label: "com.thermos.daemon", qos: .userInteractive)
    private var authorized = false

    // Published states for UI binding
    @Published public var currentBatteryTemp: Float = 0.0
    @Published public var currentCPUTemp: Float = 0.0
    @Published public var currentFanSpeed: Float = 0.0
    @Published public var minFanSpeed: Float = 1000.0
    @Published public var maxFanSpeed: Float = 6500.0
    @Published public var hasBattery: Bool = true
    @Published public var hasFans: Bool = true
    @Published public var currentMode: String = "Auto"
    @Published public var launchAtLogin: Bool = false {
        didSet {
            if #available(macOS 13.0, *) {
                do {
                    let status = SMAppService.mainApp.status
                    if launchAtLogin && status != .enabled {
                        try SMAppService.mainApp.register()
                    } else if !launchAtLogin && status == .enabled {
                        try SMAppService.mainApp.unregister()
                    }
                } catch {
                    print("Failed to update launch item: \(error)")
                }
            }
        }
    }

    /// Battery Protect Mode — mutually exclusive with manualOverride
    @Published public var batteryProtectMode: Bool = false {
        didSet {
            if settingBatteryProtectMode { return }
            if batteryProtectMode && manualOverride {
                // Turn off manual so only one mode is active at a time
                settingManualOverride = true
                manualOverride = false
                settingManualOverride = false
            }
            evaluateState()
        }
    }
    @Published public var targetTemperature: Float = UserDefaults.standard.float(forKey: "targetTemperature") == 0
        ? 35.0
        : UserDefaults.standard.float(forKey: "targetTemperature") {
        didSet {
            UserDefaults.standard.set(targetTemperature, forKey: "targetTemperature")
            evaluateState()
        }
    }

    // PD controller state for Battery Protect Mode
    private var previousBatteryTemp: Float = 0.0
    private var lastPollTime: Date = Date()

    // Guard flags to prevent recursive didSet cycles during mutual exclusion
    private var settingBatteryProtectMode = false
    private var settingManualOverride = false

    /// Manual Override — mutually exclusive with batteryProtectMode
    @Published public var manualOverride: Bool = false {
        didSet {
            if settingManualOverride { return }
            if manualOverride == oldValue { return }
            if manualOverride && batteryProtectMode {
                // Turn off protect so only one mode is active at a time
                settingBatteryProtectMode = true
                batteryProtectMode = false
                settingBatteryProtectMode = false
            }
            if manualOverride {
                // Request permission on first activation
                requestPrivilegesIfNeeded { [weak self] granted, supported in
                    guard let self else { return }
                    if !granted {
                        DispatchQueue.main.async {
                            // Roll back the toggle if user cancelled
                            self.settingManualOverride = true
                            self.manualOverride = false
                            self.settingManualOverride = false
                        }
                    } else {
                        self.evaluateState()
                    }
                }
            } else {
                evaluateState()
            }
        }
    }

    @Published public var manualFanSpeedPercent: Float = 50.0 {
        didSet { evaluateState() }
    }
    @Published public var isProtectionActive: Bool = false
    @Published public var safetyAlertTriggered: Bool = false

    public init(smc: SMCProtocol) {
        self.smc = smc
    }

    public func start() {
        _ = smc.open()

        if #available(macOS 13.0, *) {
            let isEnabled = SMAppService.mainApp.status == .enabled
            DispatchQueue.main.async {
                self.launchAtLogin = isEnabled
            }
        }

        let fanCount = smc.getNumFans()
        DispatchQueue.main.async {
            self.hasFans = fanCount > 0
        }
        if let minSpd = smc.getFanMinSpeed(fanIndex: 0) {
            DispatchQueue.main.async { self.minFanSpeed = minSpd }
        }
        if let maxSpd = smc.getFanMaxSpeed(fanIndex: 0) {
            DispatchQueue.main.async { self.maxFanSpeed = maxSpd }
        }

        // Background polling every 3 s
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let t = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
                self?.pollSensors()
            }
            t.fire() // immediate first read
            RunLoop.current.run()
        }
    }

    public func stop() {
        releaseControl()
        smc.close()
    }

    // MARK: - Polling

    private func pollSensors() {
        let bTemp = smc.getBatteryTemperature() ?? 0.0
        let cTemp = smc.getCPUTemperature() ?? 0.0
        let speed = smc.getFanActualSpeed(fanIndex: 0) ?? 0.0

        DispatchQueue.main.async {
            self.previousBatteryTemp = self.currentBatteryTemp  // capture before overwrite
            self.lastPollTime = Date()
            self.currentBatteryTemp = bTemp
            self.currentCPUTemp     = cTemp
            self.currentFanSpeed    = speed
            self.hasBattery         = bTemp > 0
            self.evaluateState()
        }
    }

    // MARK: - State machine

    public func evaluateState() {
        // Safety override
        if (currentCPUTemp > 95 && currentCPUTemp < 120) ||
           (currentBatteryTemp > 60 && currentBatteryTemp < 120) {
            safetyAlertTriggered = true
            releaseControl()
            isProtectionActive = false
            currentMode = "⚠️ Overheat"
            return
        }
        safetyAlertTriggered = false

        // Battery Protect Mode
        if batteryProtectMode {
            let activationThreshold    = targetTemperature + 0.5
            let deactivationThreshold  = targetTemperature - 1.5

            if currentBatteryTemp >= activationThreshold   { isProtectionActive = true }
            else if currentBatteryTemp <= deactivationThreshold { isProtectionActive = false }

            if isProtectionActive {
                let now = Date()
                let dt = Float(now.timeIntervalSince(lastPollTime))
                let safeDt = dt > 0 ? dt : 3.0

                let error = currentBatteryTemp - targetTemperature
                let dTempDt = (currentBatteryTemp - previousBatteryTemp) / safeDt

                let pTerm = max(0, min(1, error / 5.0))
                let dTerm = max(-0.3, min(0.3, dTempDt / 0.5))

                // CPU temp influence: pre-emptively boost when CPU is hot
                let cpuBoost: Float = currentCPUTemp > 75 ? 0.15 : 0.0

                let speedFactor = max(0.3, min(1.0, 0.5 + 0.5 * (pTerm + dTerm) + cpuBoost))
                let rpm         = Int(minFanSpeed + (maxFanSpeed - minFanSpeed) * speedFactor)
                setHardwareFanSpeed(rpm)
                currentMode = "🛡 Protected"
                return
            }
            currentMode = "🛡 Protect On"
            releaseControl()
            return
        }

        isProtectionActive = false

        // Manual Override
        if manualOverride {
            let factor = manualFanSpeedPercent / 100.0
            let rpm    = Int(minFanSpeed + (maxFanSpeed - minFanSpeed) * factor)
            setHardwareFanSpeed(rpm)
            currentMode = "⚙️ Manual"
            return
        }

        // Auto
        currentMode = "Auto"
        releaseControl()
    }

    // MARK: - Hardware control (uses privileged helper)

    private func setHardwareFanSpeed(_ rpm: Int) {
        queue.async {
            PrivilegedFanControl.shared.setFanManualMode(fanIndex: 0, manual: true)
            PrivilegedFanControl.shared.setFanTargetSpeed(fanIndex: 0, rpm: rpm)
        }
    }

    private func releaseControl() {
        queue.async {
            PrivilegedFanControl.shared.setFanManualMode(fanIndex: 0, manual: false)
        }
    }

    // MARK: - Permission request

    private func requestPrivilegesIfNeeded(completion: @escaping (Bool, Bool) -> Void) {
        if PrivilegedFanControl.shared.isAuthorized {
            completion(true, true)
            return
        }
        PrivilegedFanControl.shared.requestPermission(
            for: "Enabling Manual Fan Override will set a fixed target fan speed."
        ) { granted in
            if granted {
                // Warm up the authorization and test if hardware actually supports it
                // Run on a background thread so the password prompt doesn't block the UI
                DispatchQueue.global(qos: .userInitiated).async {
                    PrivilegedFanControl.shared.setFanManualMode(fanIndex: 0, manual: false) { success in
                        completion(granted, success)
                    }
                }
            } else {
                completion(false, false)
            }
        }
    }
}
