import Foundation
import IOKit
import IOKit.ps

// MARK: - Protocol

public protocol SMCProtocol {
    func open() -> Bool
    func close()
    func getNumFans() -> Int
    func getFanActualSpeed(fanIndex: Int) -> Float?
    func getFanTargetSpeed(fanIndex: Int) -> Float?
    func getFanMinSpeed(fanIndex: Int) -> Float?
    func getFanMaxSpeed(fanIndex: Int) -> Float?
    func setFanTargetSpeed(fanIndex: Int, speed: Float) -> Bool
    func setFanManualMode(fanIndex: Int, manual: Bool) -> Bool
    func getBatteryTemperature() -> Float?
    func getCPUTemperature() -> Float?
}

// MARK: - SMC Data Types

public enum SMCDataType: String {
    case sp78 = "sp78"
    case fpe2 = "fpe2"
    case ui8  = "ui8 "
    case ui16 = "ui16"
    case ui32 = "ui32"
    case flt  = "flt "
}

// MARK: - SMCController

public class SMCController: SMCProtocol {
    var connection: io_connect_t = 0
    private var isOpen = false
    private var isAppleSilicon: Bool
    
    public init() {
        // Detect Apple Silicon: arm64 cpusubtype
        var sysInfo = utsname()
        uname(&sysInfo)
        let machine = withUnsafeBytes(of: &sysInfo.machine) { bytes in
            bytes.filter { $0 != 0 }.map { Character(UnicodeScalar($0)) }
        }
        let machineStr = String(machine)
        isAppleSilicon = machineStr.hasPrefix("arm64")
    }
    
    deinit { close() }
    
    public func open() -> Bool {
        guard !isOpen else { return true }
        let result = SMCOpen(&connection)
        if result == KERN_SUCCESS {
            isOpen = true
        }
        // On Apple Silicon, open still succeeds but reads/writes fail silently.
        // We mark as open regardless so our fallback paths run.
        isOpen = true
        return true
    }
    
    public func close() {
        guard isOpen else { return }
        if connection != 0 {
            _ = SMCClose(connection)
        }
        isOpen = false
    }
    
    // MARK: - Key Helpers
    
    private func fourCharCode(_ string: String) -> UInt32 {
        var result: UInt32 = 0
        let bytes = Array(string.utf8)
        for i in 0..<min(bytes.count, 4) {
            result = (result << 8) + UInt32(bytes[i])
        }
        return result
    }
    
    func readKey(_ key: String) -> SMCKeyData_t? {
        guard isOpen, connection != 0 else { return nil }
        
        var infoInput = SMCKeyData_t()
        infoInput.key = fourCharCode(key)
        infoInput.data8 = UInt8(SMC_CMD_READ_KEYINFO)
        var infoOutput = SMCKeyData_t()
        
        let infoResult = SMCCall(connection, UInt32(KERNEL_INDEX_SMC), &infoInput, &infoOutput)
        guard infoResult == KERN_SUCCESS else { return nil }
        
        var input = SMCKeyData_t()
        input.key = infoInput.key
        input.data8 = UInt8(SMC_CMD_READ_BYTES)
        input.keyInfo.dataSize = infoOutput.keyInfo.dataSize
        var output = SMCKeyData_t()
        
        let result = SMCCall(connection, UInt32(KERNEL_INDEX_SMC), &input, &output)
        guard result == KERN_SUCCESS else { return nil }
        return output
    }
    
    func writeKey(_ key: String, bytes: [UInt8]) -> Bool {
        guard isOpen, connection != 0 else { return false }
        
        var infoInput = SMCKeyData_t()
        infoInput.key = fourCharCode(key)
        infoInput.data8 = UInt8(SMC_CMD_READ_KEYINFO)
        var infoOutput = SMCKeyData_t()
        
        guard SMCCall(connection, UInt32(KERNEL_INDEX_SMC), &infoInput, &infoOutput) == KERN_SUCCESS else { return false }
        
        var input = SMCKeyData_t()
        input.key = infoInput.key
        input.data8 = UInt8(SMC_CMD_WRITE_BYTES)
        input.keyInfo.dataSize = infoOutput.keyInfo.dataSize
        
        for (i, byte) in bytes.prefix(32).enumerated() {
            withUnsafeMutableBytes(of: &input.bytes) { $0[i] = byte }
        }
        
        var output = SMCKeyData_t()
        return SMCCall(connection, UInt32(KERNEL_INDEX_SMC), &input, &output) == KERN_SUCCESS
    }
    
    // MARK: - Decode Helpers
    
    private func decodeSP78(_ b0: UInt8, _ b1: UInt8) -> Float {
        let sign = (b0 & 0x80) != 0
        let intPart = b0 & 0x7F
        let fracPart = Float(b1) / 256.0
        let value = Float(intPart) + fracPart
        return sign ? -value : value
    }
    
    private func decodeFPE2(_ b0: UInt8, _ b1: UInt8) -> Float {
        let raw = (UInt16(b0) << 8) | UInt16(b1)
        return Float(raw) / 4.0
    }
    
    private func encodeFPE2(_ value: Float) -> [UInt8] {
        let raw = UInt16(max(0, value) * 4.0)
        return [UInt8((raw >> 8) & 0xFF), UInt8(raw & 0xFF)]
    }
    
    private func decodeFlt(_ data: SMCKeyData_t) -> Float {
        let b0 = withUnsafeBytes(of: data.bytes) { $0[0] }
        let b1 = withUnsafeBytes(of: data.bytes) { $0[1] }
        let b2 = withUnsafeBytes(of: data.bytes) { $0[2] }
        let b3 = withUnsafeBytes(of: data.bytes) { $0[3] }
        let bits = UInt32(b0) | (UInt32(b1) << 8) | (UInt32(b2) << 16) | (UInt32(b3) << 24)
        return Float(bitPattern: bits)
    }
    
    // MARK: - Fan Info (SMC on both Intel and AS)
    
    public func getNumFans() -> Int {
        if let data = readKey("FNum") {
            return Int(withUnsafeBytes(of: data.bytes) { $0[0] })
        }
        // Apple Silicon fallback: assume 1 fan if IOKit read failed
        return isAppleSilicon ? 1 : 0
    }
    
    public func getFanActualSpeed(fanIndex: Int) -> Float? {
        if let data = readKey("F\(fanIndex)Ac") {
            if isAppleSilicon { return decodeFlt(data) }
            return decodeFPE2(
                withUnsafeBytes(of: data.bytes) { $0[0] },
                withUnsafeBytes(of: data.bytes) { $0[1] }
            )
        }
        return nil
    }
    
    public func getFanTargetSpeed(fanIndex: Int) -> Float? {
        if let data = readKey("F\(fanIndex)Tg") {
            if isAppleSilicon { return decodeFlt(data) }
            return decodeFPE2(
                withUnsafeBytes(of: data.bytes) { $0[0] },
                withUnsafeBytes(of: data.bytes) { $0[1] }
            )
        }
        return nil
    }
    
    public func getFanMinSpeed(fanIndex: Int) -> Float? {
        if let data = readKey("F\(fanIndex)Mn") {
            if isAppleSilicon { return decodeFlt(data) }
            return decodeFPE2(
                withUnsafeBytes(of: data.bytes) { $0[0] },
                withUnsafeBytes(of: data.bytes) { $0[1] }
            )
        }
        return isAppleSilicon ? 1000.0 : nil
    }
    
    public func getFanMaxSpeed(fanIndex: Int) -> Float? {
        if let data = readKey("F\(fanIndex)Mx") {
            if isAppleSilicon { return decodeFlt(data) }
            return decodeFPE2(
                withUnsafeBytes(of: data.bytes) { $0[0] },
                withUnsafeBytes(of: data.bytes) { $0[1] }
            )
        }
        return isAppleSilicon ? 6500.0 : nil
    }
    
    public func setFanTargetSpeed(fanIndex: Int, speed: Float) -> Bool {
        let bytes = encodeFPE2(speed)
        return writeKey("F\(fanIndex)Tg", bytes: bytes)
    }
    
    public func setFanManualMode(fanIndex: Int, manual: Bool) -> Bool {
        guard let data = readKey("FS! ") else { return false }
        let b0 = withUnsafeBytes(of: data.bytes) { $0[0] }
        let b1 = withUnsafeBytes(of: data.bytes) { $0[1] }
        var mask = (UInt16(b0) << 8) | UInt16(b1)
        let bit = UInt16(1 << fanIndex)
        if manual { mask |= bit } else { mask &= ~bit }
        return writeKey("FS! ", bytes: [UInt8((mask >> 8) & 0xFF), UInt8(mask & 0xFF)])
    }
    
    // MARK: - Temperature (SMC + Fallbacks)
    
    public func getBatteryTemperature() -> Float? {
        // 1. Try SMC keys (works on Intel & some AS models)
        let battKeys = ["TB0T", "TB1T", "TB2T", "TBan", "Tb0T"]
        for key in battKeys {
            if let data = readKey(key) {
                let val = isAppleSilicon ? decodeFlt(data) : decodeSP78(
                    withUnsafeBytes(of: data.bytes) { $0[0] },
                    withUnsafeBytes(of: data.bytes) { $0[1] }
                )
                if val > 0 && val < 120 { return val }
            }
        }
        // 2. Apple Silicon: read from ioreg AppleSmartBattery (no root needed)
        if isAppleSilicon {
            return getIORegBatteryTemperature()
        }
        return nil
    }
    
    public func getCPUTemperature() -> Float? {
        if isAppleSilicon {
            return getPowerMetricsCPUTemp()
        }
        
        let cpuKeys = ["TC0D", "TC0P", "TC0F", "TC0f", "Tp09"]
        for key in cpuKeys {
            if let data = readKey(key) {
                let val = decodeSP78(
                    withUnsafeBytes(of: data.bytes) { $0[0] },
                    withUnsafeBytes(of: data.bytes) { $0[1] }
                )
                if val > 0 && val < 120 { return val }
            }
        }
        return nil
    }
    
    // MARK: - Apple Silicon Fallbacks
    
    // MARK: - Apple Silicon sensor fallbacks

    /// Reads battery temperature from `ioreg -r -n AppleSmartBattery`.
    /// On M1/M2/M3 Macs the top-level `Temperature` key is absent; the value is
    /// inside the `BatteryData` dictionary as `AverageTemperature` in units of 0.1°C.
    private func getIORegBatteryTemperature() -> Float? {
        let task = Process()
        task.launchPath = "/bin/sh"
        // Dump the full AppleSmartBattery node so we can grep BatteryData
        task.arguments = ["-c",
            "ioreg -r -n AppleSmartBattery 2>/dev/null"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        do {
            try task.run()
            task.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            guard let output = String(data: data, encoding: .utf8) else { return nil }

            // 1. Try top-level "Temperature" key (some models, unit: 0.01 °C)
            //    Line:  "Temperature" = 2935
            if let tempLine = output.components(separatedBy: "\n")
                .first(where: { $0.contains("\"Temperature\"") && !$0.contains("BatteryData") && !$0.contains("Average") }) {
                let pat = #"=\s*(\d+)"#
                if let regex = try? NSRegularExpression(pattern: pat),
                   let m = regex.firstMatch(in: tempLine, range: NSRange(tempLine.startIndex..., in: tempLine)),
                   let r = Range(m.range(at: 1), in: tempLine),
                   let raw = Int(tempLine[r]), raw > 0 {
                    return Float(raw) / 100.0
                }
            }

            // 2. BatteryData → AverageTemperature (unit: 0.1 °C) — present on M1/M2/M3
            //    Inside BatteryData dict: "AverageTemperature"=258
            let avgPat = #"\"AverageTemperature\"=(\d+)"#
            if let regex = try? NSRegularExpression(pattern: avgPat),
               let m = regex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
               let r = Range(m.range(at: 1), in: output),
               let raw = Int(output[r]), raw > 0 {
                // unit is 0.1 °C
                return Float(raw) / 10.0
            }
        } catch {}
        return nil
    }

    /// Reads CPU die temperature using `powermetrics --samplers smc`.
    /// Requires sudo — caller should invoke via PrivilegedFanControl when possible.
    private func getPowerMetricsCPUTemp() -> Float? {
        let task = Process()
        task.launchPath = "/bin/sh"
        task.arguments = ["-c",
            "powermetrics -n 1 -i 200 --samplers smc 2>/dev/null | grep -i 'CPU die' | head -1"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        do {
            try task.run()
            task.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            if let output = String(data: data, encoding: .utf8) {
                // "CPU die temperature: 45.20 C"
                let pattern = #"(\d+\.?\d*)\s*C"#
                if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                   let match = regex.firstMatch(in: output,
                       range: NSRange(output.startIndex..., in: output)),
                   let range = Range(match.range(at: 1), in: output),
                   let val = Float(output[range]) {
                    return val
                }
            }
        } catch {}
        return nil
    }


}
