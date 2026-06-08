# Thermos: macOS Fan & Battery Protect Menu Bar App Specification

This document defines the comprehensive product and technical specification for **Thermos**, a utility application for macOS that runs in the menu bar. Thermos enables manual fan speed control, battery temperature targeting, and an automated battery protect mode to prevent thermal degradation of the battery.

---

## 1. Product & UI/UX Requirements

### 1.1 App Stance & Interface Mode
- **Menu Bar Utility:** The app must run as an agent (`LSUIElement = true`), meaning it has no Dock icon and no main window. All interactions occur via the macOS menu bar and a dropdown popover.
- **Visual Design:** A clean, modern popover layout utilizing macOS design standards, featuring HSL-derived status indicator rings, smooth transitions, and high readability.

### 1.2 Menu Bar Icon & Status Indicator
- **Static/Dynamic Text:** Displays the current battery temperature and fan speed directly in the menu bar: `[Battery Temp]°C | [Fan Speed] RPM` (e.g., `35°C | 2100 RPM`).
- **Dynamic Color Indicator:** A small circular dot next to the readouts reflecting state:
  - **Green:** System operating within normal temperature ranges (< 38°C).
  - **Orange:** Temperature elevated (38°C - 44°C).
  - **Red:** Temperature critical (≥ 45°C) or Battery Protect Mode actively overriding manual control to cool the battery.

### 1.3 Popover Layout & Controls
When the menu bar item is clicked, a SwiftUI Popover is shown:
1. **Header Section:**
   - App Name ("Thermos") and settings gear icon.
   - Status badge (e.g., "Status: Protected", "Status: Manual", "Status: Auto").
2. **Readouts Grid:**
   - **Battery Temp:** Large numeric display (Celsius) with a subtle micro-sparkline of the last 15 minutes.
   - **Fan Speed:** Numeric display (RPM) and percentage of max speed.
3. **Battery Protect Mode Section:**
   - Toggle switch to enable/disable "Battery Protect Mode".
   - Target Battery Temperature input/slider (Range: 30°C to 45°C, default 35°C).
   - *Behavioral explanation text:* "Ensures fans spin up automatically if battery temperature exceeds target."
4. **Manual Fan Control Section:**
   - Toggle switch for "Manual Override".
   - Slider control for Fan Speed (Range: Min RPM to Max RPM, disabled unless Manual Override is active or Battery Protect is triggered).
5. **Footer Section:**
   - "Quit Thermos" button.

---

## 2. Architecture & Data Flow

### 2.1 Component Interaction
The system is divided into five main components:
- **UI (SwiftUI):** Displays current metrics and collects user settings.
- **StatusBarController:** Manages menu bar icon/text, popover presentation, and updates.
- **ThermosDaemon:** The background loop that polls SMC, implements PID/threshold feedback logic, and triggers safety overrides.
- **SMCController:** High-level Swift API that decodes/encodes SMC values.
- **ThermosBridge (C/IOKit):** Low-level interface interacting directly with the `AppleSMC` IOService.

### 2.2 Architecture Diagram

```
+--------------------------------------------------------+
|                      User Interface                    |
|             (SwiftUI Popover / Menu Bar)               |
+--------------------------+-----------------------------+
                           |
                           v
+--------------------------------------------------------+
|                   StatusBarController                  |
|          (Manages NSStatusItem & NSPopover)            |
+--------------------------+-----------------------------+
                           |
                           v
+--------------------------------------------------------+
|                     ThermosDaemon                      |
|  - Controls Feedback Loop (PID / Overheat Protection)  |
|  - Manages State (Target Temp, Battery Protect Active) |
+--------------------------+-----------------------------+
                           |
                           v
+--------------------------------------------------------+
|                     SMCController                      |
|      (Swift Wrapper for SMC Type Conversions)         |
+--------------------------+-----------------------------+
                           |
                           v
+--------------------------------------------------------+
|                     ThermosBridge                      |
|      (C / IOKit Wrapper for IOConnectCallMethod)       |
+--------------------------+-----------------------------+
                           |
                           v
+--------------------------------------------------------+
|                     AppleSMC Driver                    |
|                   (macOS Kernel Space)                 |
+--------------------------------------------------------+
```

---

## 3. Integration Points & SMC Sensing Strategy

### 3.1 SMC Connection
Interaction with the SMC relies on opening a connection to the `AppleSMC` service in IOKit:
- Service name: `AppleSMC`
- Connection Type: `0`
- Commands executed via `IOConnectCallStructMethod` using selector index `2` (Kernel Index).

### 3.2 Temperature Sensing Strategy
To read the battery temperature, Thermos uses both public and private APIs:
- **Public API:** `IOPowerSources` (CoreFoundation). While safe and App Store compliant, it updates slowly (often only on 1% battery charge change or every few minutes).
- **Private API (SMC):** Direct polling of SMC keys. Polled every **2.0 seconds** for instantaneous values:
  - `TB0T`, `TB1T`, `TB2T` (Battery Temperature sensors, varying by Mac model).
  - `TC0D`, `TC0P` (CPU Die / Proximity temperatures) as safety fallbacks.
  - `TG0D`, `TG0P` (GPU Die / Proximity temperatures) as safety fallbacks.

### 3.3 Fan Control Approach
To control fans, the app interacts with the following SMC keys:
- `FNum` (Read-only, `ui8`): The number of fans present in the system.
- `F0Ac` (Read-only, `fpe2`): Fan 0 Actual Speed (RPM).
- `F0Min` (Read-only, `fpe2`): Fan 0 Minimum Speed (RPM).
- `F0Max` (Read-only, `fpe2`): Fan 0 Maximum Speed (RPM).
- `F0Tg` (Read/Write, `fpe2`): Fan 0 Target Speed (RPM).
- `FS! ` or `F0Md` (Read/Write, `ui16` / `ui8`): Fan Control Mode.
  - On Intel Macs, writing to key `FS! ` (Fan Status) with a bitmask controls manual override (e.g., bit 0 for Fan 0 manual, bit 1 for Fan 1 manual).

#### SMC Data Types & Decoding Rules
- **`sp78` (Signed 7.8 Fixed Point):** Temp values. 2 bytes.
  $$\text{Value} = \text{Byte}[0] + \frac{\text{Byte}[1]}{256.0}$$
  If $\text{Byte}[0] \ \& \ 0x80$ is set, the value is negative (sign extension required).
- **`fpe2` (Unsigned 14.2 Fixed Point):** Fan speeds. 2 bytes.
  $$\text{Value} = \frac{(\text{Byte}[0] \ll 8) | \text{Byte}[1]}{4.0}$$
- **`flt ` (Float):** 4 bytes. Standard IEEE 754 float.

---

## 4. Permissions, Security & Sandboxing

### 4.1 Sandbox Disabling
Because direct `IOKit` access to the `AppleSMC` service requires unrestricted device-matching permissions, the app **cannot be sandboxed**.
- The Xcode target must have **App Sandboxing disabled** (`com.apple.security.app-sandbox = false`).
- Hardened Runtime must be enabled for Developer ID signing, with exceptions allowed for IOKit access if necessary.

### 4.2 Privileged Helper Tool (Apple Silicon Architecture)
- **Problem:** On Apple Silicon Macs, the kernel blocks user-space processes from writing to SMC fan control registers.
- **Solution:** A Privileged Helper Tool (installed via `SMJobBless` and communicating via XPC) is required to perform writing tasks.
- **Design:** The helper tool runs as `root`, accepts XPC requests from the menu bar app, validates that requested fan speeds are within hardware limits, and writes them to the SMC.

---

## 5. Risks, Safety & Hardware Considerations

### 5.1 Thermal Runaway Protection
To prevent damage, the background loop (`ThermosDaemon`) must respect safety guidelines:
1. **Never go below Minimum:** The daemon must never set target speeds below the read value of `F0Min`.
2. **Thermal Override Thresholds:**
   - If CPU temperature exceeds **90°C**, or
   - If Battery temperature exceeds **48°C** (absolute limit),
   - The app must immediately **release manual control** (set mode back to Auto) or **force fans to 100% (Max)**.
3. **Heartbeat / Watchdog:** If the menu bar app crashes while in manual override, the system could overheat. A watchdog thread in the helper tool should automatically revert the fans to system control if it doesn't receive a keep-alive ping from the main app every 10 seconds.

### 5.2 Battery Lifespan vs. Fan Lifespan
- Cooling the battery reduces chemical degradation. However, spinning the fans at high RPMs increases dust accumulation and mechanical wear.
- **Default Hysteresis:** The daemon uses a **2°C hysteresis** window to prevent "hunting" (fans constantly ramping up and down). If target is 35°C, fans ramp up when temp reaches 35.5°C, and do not ramp down until temp drops below 33.5°C.

### 5.3 Hardware Compatibility Matrix

| Mac Family | Temp Sensors | Fan Mode Key | Control Feasibility |
| :--- | :--- | :--- | :--- |
| **Intel MacBook** | `TB0T`, `TB1T`, `TB2T` | `FS! ` (Bitmask) | Fully supported in user-space. |
| **Apple Silicon (M1/M2)** | `TB0T` (some models) or HID sensors | Restricted | Requires Privileged Helper + root privileges. |
| **Apple Silicon (Mac Mini/Studio)** | No battery | N/A | Ignored / Warn user ("No battery detected"). |

---

## 6. Accessibility & Localization
- **VoiceOver:** The status item must present a readable string (e.g., "Thermos: Battery temperature thirty-five degrees, fan speed two-thousand RPM").
- **Contrast:** Status colors (Green/Orange/Red) must include distinct icons or patterns in high-contrast mode.
- **Localization:** Temperature units support Celsius (°C) and Fahrenheit (°F).

---

## 7. Testing & Validation Plan

### 7.1 Unit Testing Strategy
- Create a `MockSMCController` that simulates fluctuating temperatures.
- Assert that the `ThermosDaemon` reacts to simulated battery temperatures:
  - If temp < target: fans run at minimum speed or system default.
  - If temp > target: fans ramp up proportionally.
  - If temp exceeds critical threshold (48°C): fans ramp to 100% immediately.

### 7.2 Manual Validation Matrix
1. **SMC Hook Verification:** Run app, check logs to see if connection to `AppleSMC` succeeds and retrieves non-zero fan and temperature values.
2. **Target Response Verification:** Run a CPU stress test to heat up the machine. Set target temperature to 32°C. Check if fans ramp up before the battery reaches the target.
3. **Safety Override Verification:** Manually force fan speed to minimum, then apply load. Verify that fans spin up automatically once safety thresholds (e.g., CPU > 90°C) are hit.

---

## 8. Implementation Milestones

### Milestone 1: SMC Bridge & Read Operations (Duration: 2 days)
- Set up C-bridge for `IOKit`.
- Read temperature keys (`TB0T`) and fan parameters (`F0Ac`, `FNum`).
- Validate data parser algorithms (`sp78`, `fpe2`).

### Milestone 2: Core Daemon Logic & Safety Controller (Duration: 3 days)
- Implement temperature polling loop.
- Implement PID feedback loop for fan target adjustment.
- Implement safety override rules (CPU/GPU overheat, app crash watchdog).

### Milestone 3: Popover UI & Status Bar Integration (Duration: 2 days)
- Construct SwiftUI Popover.
- Link sliders and toggles to the daemon.
- Integrate dynamic title text and state color dots in the NSStatusItem.

### Milestone 4: Privileged Helper (Apple Silicon Support) (Duration: 3 days)
- Implement helper tool scaffolding.
- Configure XPC communication interface.
- Implement code-signing and packaging setup.
