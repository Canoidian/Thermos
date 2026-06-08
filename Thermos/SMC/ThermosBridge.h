#ifndef ThermosBridge_h
#define ThermosBridge_h

#include <IOKit/IOKitLib.h>
#include <stdint.h>

#define KERNEL_INDEX_SMC      2

#define SMC_CMD_READ_BYTES    5
#define SMC_CMD_WRITE_BYTES   6
#define SMC_CMD_READ_INDEX    8
#define SMC_CMD_READ_KEYINFO  9

typedef struct {
    char                  major;
    char                  minor;
    char                  build;
    char                  reserved;
    unsigned short        release;
} SMCVersion;

typedef struct {
    uint16_t              version;
    uint16_t              length;
    uint32_t              cpuEEPROM;
    uint8_t               reserved[8];
} SMCPLimitData;

typedef struct {
    uint32_t              dataSize;
    uint32_t              dataType;
    uint8_t               dataAttributes;
} SMCKeyInfoData;

typedef struct {
    uint32_t              key;
    SMCVersion            vers;
    SMCPLimitData         pLimitData;
    SMCKeyInfoData        keyInfo;
    uint8_t               result;
    uint8_t               status;
    uint8_t               data8;
    uint32_t              data32;
    uint8_t               bytes[32];
} SMCKeyData_t;

// Bridge functions
kern_return_t SMCOpen(io_connect_t *conn);
kern_return_t SMCClose(io_connect_t conn);
kern_return_t SMCCall(io_connect_t conn, uint32_t selector, SMCKeyData_t *inputStructure, SMCKeyData_t *outputStructure);

#endif /* ThermosBridge_h */
