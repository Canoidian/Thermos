<div align="center">

<img src="Thermos/Resources/Thermos.icns" width="128" alt="Thermos icon" />

# Thermos

**A lightweight, native macOS menu bar app for real-time thermal monitoring and fan control.**  
Built for Apple Silicon. Designed to keep your Mac cool and your battery healthy.

[![macOS](https://img.shields.io/badge/macOS-13.0%2B-black?style=flat-square&logo=apple)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-5.9-orange?style=flat-square&logo=swift)](https://swift.org)
[![License](https://img.shields.io/badge/License-MIT-blue?style=flat-square)](LICENSE)
[![Architecture](https://img.shields.io/badge/arch-arm64-purple?style=flat-square)]()

</div>

---

## What is Thermos?

Thermos lives in your macOS menu bar and gives you instant visibility into your Mac's thermal state — and lets you take control of it.

It reads battery and CPU temperatures directly from the hardware, shows live fan RPM, and lets you either protect your battery with automatic cooling or override the fans manually to a specific speed. All from a single, clean popover — no cluttered windows, no background bloat.

---

## Features

| Feature | Description |
|---|---|
| 🌡️ **Live Temperature Readout** | Battery temp via `IOKit / ioreg AppleSmartBattery` and CPU die temp via `powermetrics`. Updates every 3 seconds. |
| 💨 **Real-time Fan Speed** | Current fan RPM displayed with a visual percentage gauge. |
| 🛡️ **Battery Protect Mode** | Automatically spins up fans when battery temperature exceeds your chosen target (30–45 °C). Uses a proportional controller to ramp speed smoothly. |
| ⚙️ **Manual Override** | Lock the fans to a specific speed (0–100%) using a slider. Requires a one-time admin authorization. |
| 🔒 **Mutual Exclusion** | Battery Protect Mode and Manual Override are mutually exclusive — enabling one automatically disables the other. |
| ⚠️ **Safety Cutoff** | If CPU temp exceeds 95 °C or battery temp exceeds 60 °C, Thermos immediately releases fan control and lets macOS take over. |
| 🚀 **Launch at Login** | Register as a macOS login item using the native `ServiceManagement` framework — no LaunchAgents or plist hacks. |
| 🎨 **Glassmorphic UI** | Dark-mode popover with system `NSVisualEffectView`, spring animations, color-coded badges, and hover effects. |

---

## Screenshots

> **Menu bar popover** showing live battery temp, fan RPM gauge, Battery Protect Mode active, and the Launch at Login toggle.

*(Screenshot coming soon — install and try it!)*

---

## How It Works

### Architecture Overview

```
┌─────────────────────────────────────────────────────────┐
│                   ThermosApp (SwiftUI)                  │
│                                                         │
│   StatusBarController ──► PopoverContentView            │
│          │                       │                      │
│          │               ThermosDaemon (ObservableObject)│
│          │               ├─ pollSensors()  [3s timer]   │
│          │               ├─ evaluateState()             │
│          │               └─ setHardwareFanSpeed()        │
│          │                       │                      │
│          │               PrivilegedFanControl            │
│          │               └─ osascript → smc_helper       │
│          │                                              │
│          └──── SMCController (IOKit)                    │
│                ├─ readKey() / writeKey()                 │
│                ├─ getBatteryTemperature()                │
│                └─ getFanActualSpeed()                    │
└─────────────────────────────────────────────────────────┘
                          │
                    AppleSMC kernel driver
```

### Apple Silicon SMC Communication

Apple Silicon Macs use a revised SMC protocol compared to Intel Macs. Thermos handles both:

| Concern | Intel | Apple Silicon |
|---|---|---|
| Fan mode key | `FS! ` (bitmask) | `F0Md` / `F0md` (uint8) |
| Fan speed encoding | `fpe2` (2-byte fixed-point) | `flt ` (4-byte IEEE 754 float) |
| Fan speed write | Direct SMC write | `smc_helper` binary via `osascript` with admin rights |
| CPU temperature | SMC key `TC0D` | `powermetrics --samplers smc` |
| Battery temperature | SMC key `TB0T` | `ioreg -r -n AppleSmartBattery` → `AverageTemperature` |

> **Why a privileged helper?**  
> Writing to the AppleSMC fan keys on Apple Silicon requires root privileges — the kernel will silently reject writes from unprivileged processes. Thermos bundles a tiny compiled C binary (`smc_helper`) inside the app bundle and invokes it via `osascript do shell script ... with administrator privileges`, triggering macOS's native Touch ID / password dialog. This is a one-time setup; the helper runs as a background daemon for the session.

### Battery Protect Mode — Control Logic

When Battery Protect Mode is active and the battery exceeds the target temperature, Thermos uses a simple proportional controller to determine fan speed:

```
error       = currentBatteryTemp − targetTemperature
rawFactor   = clamp(error / 5.0,  0.0, 1.0)
speedFactor = 0.5 + (0.5 × rawFactor)        // range: 50%–100%
rpm         = minFanSpeed + (maxFanSpeed − minFanSpeed) × speedFactor
```

This means: at exactly the target temp, fans run at 50% of their range. At 5°C above the target, fans run at 100%. The mode deactivates with 1.5°C of hysteresis below the target to prevent oscillation.

---

## Project Structure

```
Thermos/
├── Core/
│   ├── ThermosDaemon.swift       # Central state machine + ObservableObject
│   └── PrivilegedFanControl.swift # osascript-based admin helper launcher
├── SMC/
│   ├── SMCController.swift       # IOKit SMC reads (temperature, fan RPM)
│   ├── ThermosBridge.{h,c}       # C bridge for SMCKeyData_t struct
│   └── smc_helper.c              # Privileged fan control binary (compiled separately)
└── UI/
    ├── ThermosApp.swift           # App entry point, NSApp delegate
    ├── StatusBarController.swift  # NSStatusItem + NSPopover management
    └── PopoverContentView.swift   # SwiftUI popover with all controls
```

---

## Building from Source

### Requirements

- macOS 13.0 (Ventura) or later
- Xcode Command Line Tools (`xcode-select --install`)
- Apple Silicon Mac (arm64) — fan control writes require the privileged helper

### Build & Run

```bash
git clone https://github.com/Canoidian/Thermos.git
cd Thermos

# 1. Compile the privileged SMC helper binary
clang Thermos/SMC/smc_helper.c \
  -o Thermos.app/Contents/Resources/smc_helper \
  -framework IOKit -framework Foundation -Os -arch arm64
chmod +x Thermos.app/Contents/Resources/smc_helper

# 2. Compile the C bridge object
clang -c Thermos/SMC/ThermosBridge.c -o ThermosBridge.o -I Thermos/SMC

# 3. Compile the Swift app
swiftc \
  -import-objc-header Thermos/SMC/ThermosBridge.h \
  Thermos/SMC/SMCController.swift \
  Thermos/Core/ThermosDaemon.swift \
  Thermos/Core/PrivilegedFanControl.swift \
  Thermos/UI/ThermosApp.swift \
  Thermos/UI/StatusBarController.swift \
  Thermos/UI/PopoverContentView.swift \
  ThermosBridge.o \
  -framework IOKit -framework AppKit -framework SwiftUI \
  -framework Foundation -framework ServiceManagement \
  -o Thermos.app/Contents/MacOS/Thermos

# 4. Launch
open Thermos.app
```

### Package as DMG

Requires [`create-dmg`](https://github.com/create-dmg/create-dmg) (`brew install create-dmg`):

```bash
# Generate the installer background
swift make_dmg_bg.swift

# Build HiDPI TIFF background
sips -s format png -z 400 600 -s dpiWidth 72  -s dpiHeight 72  dmg_bg_programmatic.png --out bg_1x.png
sips -s format png -z 800 1200 -s dpiWidth 144 -s dpiHeight 144 dmg_bg_programmatic.png --out bg_2x.png
tiffutil -cathidpicheck bg_1x.png bg_2x.png -out dmg_background_hidpi.tiff

# Create the DMG
create-dmg \
  --volname "Thermos" \
  --volicon "Thermos.app/Contents/Resources/Thermos.icns" \
  --background "./dmg_background_hidpi.tiff" \
  --window-pos 200 120 --window-size 600 400 \
  --icon-size 100 --text-size 12 \
  --icon "Thermos.app" 150 200 \
  --icon "Applications" 450 200 \
  --hide-extension "Thermos.app" \
  Thermos.dmg dmg_source/
```

---

## Privacy & Security

Thermos is designed to be completely transparent:

- ✅ **No network requests** — ever. There is no telemetry, analytics, or update pinging.
- ✅ **No personal data** read or stored. The app only reads hardware sensor values.
- ✅ **No LaunchDaemons** installed persistently. The privileged helper runs only during the app session.
- ✅ **Open source** — every line of code is here for you to audit.
- ⚠️ **Admin password required once** — to launch the `smc_helper` binary that writes to the SMC fan control registers. macOS displays its native Touch ID / password sheet; Thermos never sees your password.

---

## Known Limitations

- **Apple Silicon only** for fan control writes (the privileged helper is compiled as `arm64`). Temperature monitoring works on both Intel and Apple Silicon.
- **Fan count** is detected at startup. Macs with multiple fans (e.g. Mac Pro) use index `0` by default in the current release.
- **`thermalmonitord`** — Apple's thermal management daemon runs at higher priority than user-space processes and may override fan settings under extreme thermal load. Thermos's safety cutoff deliberately yields to this.

---

## Contributing

Pull requests are welcome! If you're adding support for a new feature or fixing a bug:

1. Fork the repo and create a branch: `git checkout -b feature/my-change`
2. Make your changes, keeping the no-external-dependencies philosophy
3. Open a PR with a clear description of what changed and why

---

## License

MIT License — see [LICENSE](LICENSE) for details.

---

<div align="center">
  Made with ☕ and a slightly too-warm M1 Pro.
</div>
