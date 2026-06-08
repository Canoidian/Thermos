import AppKit
import SwiftUI
import Combine
import ServiceManagement

class StatusBarController {
    private var statusItem: NSStatusItem
    private var popover: NSPopover
    private var daemon: ThermosDaemon
    private var cancellables = Set<AnyCancellable>()
    private var eventMonitor: Any?

    init(daemon: ThermosDaemon) {
        self.daemon = daemon

        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popover = NSPopover()
        self.popover.contentSize = NSSize(width: 310, height: 480)
        self.popover.behavior = .transient
        self.popover.contentViewController = NSHostingController(
            rootView: PopoverContentView(daemon: daemon))

        setupStatusBarButton()
        observeDaemon()
        setupEventMonitor()

        // Automatically request secure helper installation on startup if not yet authorized
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            PrivilegedFanControl.shared.requestPermission(for: "") { granted in
                if granted {
                    daemon.evaluateState()
                }
            }
        }
    }

    deinit {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    // MARK: - Status Bar Button

    private func setupStatusBarButton() {
        guard let button = statusItem.button else { return }
        // Left-click → popover. Right-click → context menu.
        button.action = #selector(handleClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.target = self

        if #available(macOS 11.0, *) {
            button.image = NSImage(systemSymbolName: "thermometer",
                                   accessibilityDescription: "Thermos")
            button.imagePosition = .imageLeft
        }
        updateStatusBarUI(temp: 0, speed: 0, protectActive: false)
    }

    @objc private func handleClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp {
            showContextMenu()
        } else {
            togglePopover(sender)
        }
    }

    // MARK: - Right-Click Context Menu

    private func showContextMenu() {
        let menu = NSMenu()

        // Launch at Login toggle
        let launchItem = NSMenuItem(
            title: "Launch at Login",
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: "")
        launchItem.target = self
        launchItem.state = isLaunchAtLoginEnabled() ? .on : .off
        menu.addItem(launchItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(
            title: "Quit Thermos",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q")
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil // Remove so left-click works normally next time
    }

    // MARK: - Launch at Login (SMAppService)

    private func isLaunchAtLoginEnabled() -> Bool {
        if #available(macOS 13.0, *) {
            return SMAppService.mainApp.status == .enabled
        }
        return false
    }

    @objc private func toggleLaunchAtLogin() {
        if #available(macOS 13.0, *) {
            do {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                } else {
                    try SMAppService.mainApp.register()
                }
            } catch {
                let alert = NSAlert()
                alert.messageText = "Could Not Update Login Item"
                alert.informativeText = error.localizedDescription
                alert.alertStyle = .warning
                alert.runModal()
            }
        }
    }

    // MARK: - Privacy & Security Prompt

    private func showPrivacyPromptIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "privacyPromptDismissedPermanently") else { return }

        let alert = NSAlert()
        alert.messageText = "Thermos Needs a Permission to Control Your Fans"
        alert.informativeText = """
            To override macOS's default fan speed, Thermos runs a small helper tool \
            with administrator privileges. 

            macOS may block this. If fan control does not work, go to:
            System Settings → Privacy & Security → App Management
            and enable the toggle for Thermos.

            Without this permission, temperature monitoring will still work but \
            fan speed control will be unavailable.
            """
        alert.alertStyle = .informational
        alert.icon = NSImage(systemSymbolName: "fan.fill",
                             accessibilityDescription: nil)

        alert.addButton(withTitle: "Open Privacy & Security")
        alert.addButton(withTitle: "OK")

        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
                NSWorkspace.shared.open(url)
            }
        }
        
        // We only show it once by default now since we removed "Never Ask Again"
        defaults.set(true, forKey: "privacyPromptDismissedPermanently")
    }

    // MARK: - Live Status Bar Updates

    private func observeDaemon() {
        Publishers.CombineLatest3(
            daemon.$currentBatteryTemp,
            daemon.$currentFanSpeed,
            daemon.$isProtectionActive
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] temp, speed, protectActive in
            self?.updateStatusBarUI(temp: temp, speed: speed, protectActive: protectActive)
        }
        .store(in: &cancellables)
    }

    private func updateStatusBarUI(temp: Float, speed: Float, protectActive: Bool) {
        guard let button = statusItem.button else { return }

        let tempText  = temp  > 0 ? String(format: "%.0f°C",  temp)  : "--°C"
        let speedText = speed > 0 ? String(format: "%.0f RPM", speed) : "-- RPM"

        let para = NSMutableParagraphStyle()
        para.alignment = .left
        para.lineSpacing = -2

        let font  = NSFont.systemFont(ofSize: 8, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .paragraphStyle: para,
            .foregroundColor: NSColor.labelColor
        ]

        button.attributedTitle = NSAttributedString(
            string: "\(tempText)\n\(speedText)", attributes: attrs)

        if #available(macOS 11.0, *) {
            let symbol: String
            if daemon.safetyAlertTriggered        { symbol = "exclamationmark.shield.fill" }
            else if protectActive                 { symbol = "shield.fill" }
            else                                  { symbol = "thermometer" }
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Thermos")
            button.imagePosition = .imageLeft
        }
    }

    // MARK: - Popover

    @objc func togglePopover(_ sender: AnyObject?) {
        if popover.isShown { closePopover(sender) } else { showPopover(sender) }
    }

    private func showPopover(_ sender: AnyObject?) {
        guard let button = statusItem.button else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func closePopover(_ sender: AnyObject?) {
        popover.performClose(sender)
    }

    private func setupEventMonitor() {
        eventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            guard let self else { return event }
            if self.popover.isShown {
                if let popoverWindow = self.popover.contentViewController?.view.window,
                   event.window != popoverWindow,
                   event.window != self.statusItem.button?.window {
                    self.closePopover(event)
                }
            }
            return event
        }
    }
}
