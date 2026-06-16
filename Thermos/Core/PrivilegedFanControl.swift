import Foundation
import AppKit

/// Manages privileged fan control by invoking the embedded `smc_helper` binary
/// installed as a LaunchDaemon. The helper is installed once at first launch and
/// persists across reboots; subsequent launches probe the FIFO silently.
class PrivilegedFanControl {
    static let shared = PrivilegedFanControl()

    /// Path to the compiled helper embedded in the app bundle Resources folder
    private var helperPath: String? {
        Bundle.main.resourcePath.map { "\($0)/smc_helper" }
    }

    /// Whether the helper FIFO is currently connected and ready
    private(set) var isAuthorized = false

    private init() {}

    // MARK: - LaunchDaemon plist path

    private let launchDaemonPlistPath = "/Library/LaunchDaemons/com.thermos.helper.plist"

    /// Returns true if the LaunchDaemon plist has been installed on disk.
    var isHelperInstalled: Bool {
        FileManager.default.fileExists(atPath: launchDaemonPlistPath)
    }

    // MARK: - Silent FIFO Probe

    private let fifoPath = "/tmp/thermos_fifo"
    var fifoFileHandle: FileHandle?

    /// Tries to open the FIFO for writing without blocking. If `smc_helper` is already
    /// running and reading the other end, this succeeds immediately and we're ready to
    /// send commands. Returns `true` on success.
    @discardableResult
    func checkExistingConnection() -> Bool {
        // O_NONBLOCK on a write-only FIFO open returns ENXIO immediately if no reader exists,
        // rather than blocking the thread indefinitely.
        let fd = Darwin.open(fifoPath, O_WRONLY | O_NONBLOCK)
        guard fd >= 0 else { return false }
        fifoFileHandle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        isAuthorized = true
        return true
    }

    // MARK: - Authorization Dialog

    /// Shows the one-time setup explanation alert, then installs the LaunchDaemon.
    /// `purpose` is ignored; fixed alert text is used.
    func requestPermission(for purpose: String, completion: @escaping (Bool) -> Void) {
        if isAuthorized {
            completion(true)
            return
        }

        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = "Setup Secure Fan Control Helper"
            alert.informativeText = """
                To control your Mac's cooling fans, Thermos needs to initialize a small, secure helper utility on your system.

                This utility runs locally in the background to send target fan speed requests from the UI to the AppleSMC hardware driver.

                • No personal files or user data are read or modified.
                • No network connections are made.

                Click "Configure Helper" to proceed. You will be prompted by macOS for your administrator password or Touch ID to load the helper.
                """
            alert.alertStyle = .informational
            alert.icon = NSImage(systemSymbolName: "shield.fill", accessibilityDescription: nil)
            alert.addButton(withTitle: "Configure Helper")
            alert.addButton(withTitle: "Monitor Only (Cancel)")
            NSApp.activate(ignoringOtherApps: true)
            let response = alert.runModal()

            if response == .alertFirstButtonReturn {
                self.installAsLaunchDaemon(completion: completion)
            } else {
                completion(false)
            }
        }
    }

    // MARK: - LaunchDaemon Installation

    /// Copies `smc_helper` from the app bundle into `/Library/Application Support/Thermos/`,
    /// writes the LaunchDaemon plist, loads it with `launchctl`, waits ~1.5 s for the
    /// helper to start, then probes the FIFO. Calls `completion` on the main thread.
    func installAsLaunchDaemon(completion: @escaping (Bool) -> Void) {
        guard let bundleHelper = helperPath else {
            DispatchQueue.main.async { completion(false) }
            return
        }

        let installedHelper = "/Library/Application Support/Thermos/smc_helper"
        let plistPath = launchDaemonPlistPath

        let plistContent = """
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>com.thermos.helper</string>
    <key>ProgramArguments</key>
    <array><string>/Library/Application Support/Thermos/smc_helper</string></array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
</dict>
</plist>
"""

        // Build a single shell script executed with administrator privileges.
        // We attempt a bootout first in case a stale plist is already loaded,
        // then re-install and bootstrap the daemon.
        let shellScript = """
mkdir -p '/Library/Application Support/Thermos' && \
cp '\(bundleHelper)' '\(installedHelper)' && \
chmod 755 '\(installedHelper)' && \
printf '%s' '\(plistContent.replacingOccurrences(of: "'", with: "'\\''"))' > '\(plistPath)' && \
launchctl bootout system '\(plistPath)' 2>/dev/null; \
launchctl bootstrap system '\(plistPath)'
"""

        let osascript = "do shell script \"\(shellScript.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges with prompt \"Thermos needs authorization to install its secure fan control helper.\""

        DispatchQueue.global(qos: .userInitiated).async {
            let task = Process()
            task.launchPath = "/usr/bin/osascript"
            task.arguments = ["-e", osascript]

            do {
                try task.run()
                task.waitUntilExit()

                guard task.terminationStatus == 0 else {
                    DispatchQueue.main.async { completion(false) }
                    return
                }

                // Wait for smc_helper to start and create the FIFO
                Thread.sleep(forTimeInterval: 1.5)

                let connected = self.checkExistingConnection()
                DispatchQueue.main.async { completion(connected) }
            } catch {
                DispatchQueue.main.async { completion(false) }
            }
        }
    }

    // MARK: - Privileged Execution

    private func ensureFIFOConnection() -> Bool {
        if fifoFileHandle != nil { return true }
        return checkExistingConnection()
    }

    /// Runs a single SMC command by writing to the FIFO.
    @discardableResult
    func runPrivileged(verb: String, fanIndex: Int, value: Float) -> Bool {
        guard ensureFIFOConnection() else { return false }

        let command = "\(verb) \(fanIndex) \(value)\n"
        if let data = command.data(using: .utf8) {
            do {
                try fifoFileHandle?.write(contentsOf: data)
                return true
            } catch {
                print("Failed to write to FIFO: \(error)")
                try? fifoFileHandle?.close()
                fifoFileHandle = nil
                return false
            }
        }
        return false
    }

    // MARK: - Convenience helpers

    func setFanManualMode(fanIndex: Int, manual: Bool, completion: ((Bool) -> Void)? = nil) {
        let value: Float = manual ? 1.0 : 0.0
        let result = runPrivileged(verb: "setfanmode", fanIndex: fanIndex, value: value)
        completion?(result)
    }

    func setFanTargetSpeed(fanIndex: Int, rpm: Int, completion: ((Bool) -> Void)? = nil) {
        let result = runPrivileged(verb: "setfanspeed", fanIndex: fanIndex, value: Float(rpm))
        completion?(result)
    }
}
