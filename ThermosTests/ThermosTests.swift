import XCTest
@testable import Thermos

class MockSMC: SMCProtocol {
    var connectionOpened = false
    var numFans = 1
    var actualSpeed: Float = 2000.0
    var targetSpeed: Float = 2000.0
    var minSpeed: Float = 1200.0
    var maxSpeed: Float = 6000.0
    var batteryTemp: Float = 32.0
    var cpuTemp: Float = 45.0
    
    var manualModeActive = false
    
    func open() -> Bool {
        connectionOpened = true
        return true
    }
    
    func close() {
        connectionOpened = false
    }
    
    func getNumFans() -> Int {
        return numFans
    }
    
    func getFanActualSpeed(fanIndex: Int) -> Float? {
        return actualSpeed
    }
    
    func getFanTargetSpeed(fanIndex: Int) -> Float? {
        return targetSpeed
    }
    
    func getFanMinSpeed(fanIndex: Int) -> Float? {
        return minSpeed
    }
    
    func getFanMaxSpeed(fanIndex: Int) -> Float? {
        return maxSpeed
    }
    
    func setFanTargetSpeed(fanIndex: Int, speed: Float) -> Bool {
        targetSpeed = speed
        return true
    }
    
    func setFanManualMode(fanIndex: Int, manual: Bool) -> Bool {
        manualModeActive = manual
        return true
    }
    
    func getBatteryTemperature() -> Float? {
        return batteryTemp
    }
    
    func getCPUTemperature() -> Float? {
        return cpuTemp
    }
}

final class ThermosTests: XCTestCase {
    var mockSMC: MockSMC!
    var daemon: ThermosDaemon!
    
    override func setUp() {
        super.setUp()
        mockSMC = MockSMC()
        daemon = ThermosDaemon(smc: mockSMC)
        daemon.start()
    }
    
    override func tearDown() {
        daemon.stop()
        super.tearDown()
    }
    
    func testInitialState() {
        XCTAssertEqual(daemon.minFanSpeed, 1200.0)
        XCTAssertEqual(daemon.maxFanSpeed, 6000.0)
        XCTAssertFalse(daemon.batteryProtectMode)
        XCTAssertFalse(daemon.manualOverride)
    }
    
    func testBatteryProtectModeRampsFans() {
        // Enable battery protect mode with target 35°C
        daemon.batteryProtectMode = true
        daemon.targetTemperature = 35.0
        
        // Simulating elevated battery temperature (38°C)
        daemon.currentBatteryTemp = 38.0
        daemon.evaluateState()
        
        // Assert protection is active and fan target was increased
        XCTAssertTrue(daemon.isProtectionActive)
        XCTAssertTrue(mockSMC.manualModeActive)
        // At 38°C (error = 3.0°C over 35°C target), speed factor is 0.5 + 0.5 * (3/5) = 0.8 (80% of speed range)
        // Min speed is 1200, Max speed is 6000. Range is 4800. 1200 + 4800 * 0.8 = 5040 RPM
        XCTAssertEqual(mockSMC.targetSpeed, 5040.0)
    }
    
    func testHysteresisDeactivation() {
        daemon.batteryProtectMode = true
        daemon.targetTemperature = 35.0
        
        // Exceed target to trigger protection
        daemon.currentBatteryTemp = 36.0
        daemon.evaluateState()
        XCTAssertTrue(daemon.isProtectionActive)
        
        // Temp drops to target - 1.0 (34.0°C). Should still be active (deactivation threshold is 33.5°C)
        daemon.currentBatteryTemp = 34.0
        daemon.evaluateState()
        XCTAssertTrue(daemon.isProtectionActive)
        
        // Temp drops below threshold (33.0°C). Should deactivate and release control
        daemon.currentBatteryTemp = 33.0
        daemon.evaluateState()
        XCTAssertFalse(daemon.isProtectionActive)
        XCTAssertFalse(mockSMC.manualModeActive)
    }
    
    func testManualOverride() {
        daemon.manualOverride = true
        daemon.manualFanSpeedPercent = 50.0 // 50% target
        daemon.evaluateState()
        
        XCTAssertTrue(mockSMC.manualModeActive)
        // 50% of range (1200 to 6000) is 1200 + 2400 = 3600 RPM
        XCTAssertEqual(mockSMC.targetSpeed, 3600.0)
    }
    
    func testSafetyOverrideTolerances() {
        // Set manual override
        daemon.manualOverride = true
        daemon.manualFanSpeedPercent = 20.0
        daemon.evaluateState()
        XCTAssertTrue(mockSMC.manualModeActive)
        
        // Simulate high CPU temp (95°C)
        daemon.currentCPUTemp = 95.0
        daemon.evaluateState()
        
        // Should release manual control back to system (auto mode) immediately
        XCTAssertFalse(mockSMC.manualModeActive)
        XCTAssertTrue(daemon.safetyAlertTriggered)
    }
}
