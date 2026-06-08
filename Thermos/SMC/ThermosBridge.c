#include "ThermosBridge.h"

kern_return_t SMCOpen(io_connect_t *conn) {
    mach_port_t masterPort;
    
    // In macOS 12 Monterey and newer, kIOMasterPortDefault is deprecated in favor of kIOMainPortDefault.
    // However, to maintain compatibility with older OS versions, we can check or use kIOMasterPortDefault.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    kern_return_t result = IOMasterPort(MACH_PORT_NULL, &masterPort);
#pragma clang diagnostic pop
    
    if (result != KERN_SUCCESS) {
        return result;
    }
    
    io_service_t service = IOServiceGetMatchingService(masterPort, IOServiceMatching("AppleSMC"));
    if (service == 0) {
        return KERN_FAILURE;
    }
    
    result = IOServiceOpen(service, mach_task_self(), 0, conn);
    IOObjectRelease(service);
    
    return result;
}

kern_return_t SMCClose(io_connect_t conn) {
    return IOServiceClose(conn);
}

kern_return_t SMCCall(io_connect_t conn, uint32_t selector, SMCKeyData_t *inputStructure, SMCKeyData_t *outputStructure) {
    size_t structureInputSize = sizeof(SMCKeyData_t);
    size_t structureOutputSize = sizeof(SMCKeyData_t);
    
    return IOConnectCallStructMethod(
        conn,
        selector,
        inputStructure,
        structureInputSize,
        outputStructure,
        &structureOutputSize
    );
}
