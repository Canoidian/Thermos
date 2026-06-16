import SwiftUI
import AppKit

@main
struct ThermosApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    
    var body: some Scene {
        // Since Thermos runs entirely in the menu bar, we omit WindowGroup
        // and only provide an empty Settings scene to satisfy SwiftUI requirements.
        Settings {
            EmptyView()
        }
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    private var smcController: SMCController!
    private var daemon: ThermosDaemon!
    private var statusBarController: StatusBarController!
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Configure app to run as an agent (no Dock icon, menu bar only)
        NSApp.setActivationPolicy(.accessory)
        
        // Initialize Core components
        smcController = SMCController()
        daemon = ThermosDaemon(smc: smcController)
        daemon.start()

        // First-launch helper setup, or reconnect to existing daemon
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "helperInstalled") {
            PrivilegedFanControl.shared.requestPermission(for: "") { granted in
                if granted {
                    UserDefaults.standard.set(true, forKey: "helperInstalled")
                    self.daemon.evaluateState()
                }
            }
        } else {
            // Daemon was already installed — reconnect silently
            if !PrivilegedFanControl.shared.checkExistingConnection() {
                // Helper not responding (e.g. after kernel restart) — reinstall
                PrivilegedFanControl.shared.requestPermission(for: "") { granted in
                    if granted { self.daemon.evaluateState() }
                }
            } else {
                self.daemon.evaluateState()
            }
        }

        // Initialize UI components
        statusBarController = StatusBarController(daemon: daemon)
    }
    
    func applicationWillTerminate(_ notification: Notification) {
        // Revert fans back to system control and close SMC driver connection
        daemon.stop()
    }
}
