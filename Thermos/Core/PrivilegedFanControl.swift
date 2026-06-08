import Foundation
import AppKit

/// Manages privileged fan control by invoking the embedded `smc_helper` binary.
/// Uses a setuid root strategy to request the password once via osascript,
/// and then runs the helper natively for subsequent calls to avoid loops.
class PrivilegedFanControl {
    static let shared = PrivilegedFanControl()
    
    /// Path to the compiled helper embedded in the app bundle Resources folder
    private var helperPath: String? {
        Bundle.main.resourcePath.map { "\($0)/smc_helper" }
    }
    
    /// Whether the user has already granted permission this session
    private(set) var isAuthorized = false
    
    private init() {}
    
    // MARK: - Authorization Dialog
    
    /// Shows the permission explanation alert. Calls `completion(true)` if the user
    /// clicks "Authorize & Enable", `completion(false)` if they cancel.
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
                self.launchHelperDaemon(completion: completion)
            } else {
                completion(false)
            }
        }
    }
    
    // MARK: - Privileged Execution
    
    private let fifoPath = "/tmp/thermos_fifo"
    private var fifoFileHandle: FileHandle?
    
    private func launchHelperDaemon(completion: @escaping (Bool) -> Void) {
        guard let helper = helperPath else {
            completion(false)
            return
        }
        
        // Launch the helper as a background root daemon.
        // We include a custom prompt so the user knows why macOS is requesting authorization.
        let script = "do shell script \"'\(helper)' > /dev/null 2>&1 &\" with administrator privileges with prompt \"Thermos needs authorization to install its secure fan control helper.\""
        
        DispatchQueue.global(qos: .userInitiated).async {
            let task = Process()
            task.launchPath = "/usr/bin/osascript"
            task.arguments = ["-e", script]
            
            do {
                try task.run()
                task.waitUntilExit()
                
                if task.terminationStatus == 0 {
                    DispatchQueue.main.async {
                        self.isAuthorized = true
                        completion(true)
                    }
                } else {
                    DispatchQueue.main.async {
                        completion(false)
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    completion(false)
                }
            }
        }
    }
    
    private func ensureFIFOConnection() -> Bool {
        if fifoFileHandle != nil { return true }
        
        if !FileManager.default.fileExists(atPath: fifoPath) {
            return false
        }
        
        do {
            let fileURL = URL(fileURLWithPath: fifoPath)
            fifoFileHandle = try FileHandle(forWritingTo: fileURL)
            return true
        } catch {
            print("Failed to open FIFO for writing: \(error)")
            return false
        }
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
