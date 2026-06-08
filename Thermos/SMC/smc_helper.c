/*
 * smc_helper.c
 * Compiled as a standalone binary and embedded in Thermos.app/Contents/Resources/.
 * Called via `osascript do shell script ... with administrator privileges`
 *
 * Usage:
 *   smc_helper setfanmode  <fan_index> <0|1>    — 0=auto, 1=manual
 *   smc_helper setfanspeed <fan_index> <rpm>     — target RPM (float)
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <IOKit/IOKitLib.h>

#define KERNEL_INDEX_SMC      2
#define SMC_CMD_READ_BYTES    5
#define SMC_CMD_WRITE_BYTES   6
#define SMC_CMD_READ_KEYINFO  9

FILE *logFile = NULL;

#define LOG(...) do { if(logFile) { fprintf(logFile, __VA_ARGS__); fflush(logFile); } } while(0)

typedef struct {
    char major, minor, build, reserved;
    unsigned short release;
} SMCVersion;

typedef struct {
    uint16_t version, length;
    uint32_t cpuEEPROM;
    uint8_t reserved[8];
} SMCPLimitData;

typedef struct {
    uint32_t dataSize, dataType;
    uint8_t dataAttributes;
} SMCKeyInfoData;

typedef struct {
    uint32_t key;
    SMCVersion vers;
    SMCPLimitData pLimitData;
    SMCKeyInfoData keyInfo;
    uint8_t result, status, data8;
    uint32_t data32;
    uint8_t bytes[32];
} SMCKeyData_t;

static io_connect_t conn = 0;

static kern_return_t smcOpen(void) {
    mach_port_t masterPort;
    kern_return_t r = IOMasterPort(MACH_PORT_NULL, &masterPort);
    if (r != KERN_SUCCESS) { LOG("IOMasterPort failed\n"); return r; }
    io_service_t svc = IOServiceGetMatchingService(masterPort, IOServiceMatching("AppleSMC"));
    if (!svc) { LOG("IOServiceMatching failed\n"); return KERN_FAILURE; }
    r = IOServiceOpen(svc, mach_task_self(), 0, &conn);
    IOObjectRelease(svc);
    LOG("IOServiceOpen returned %d\n", r);
    return r;
}

static kern_return_t smcCall(SMCKeyData_t *in, SMCKeyData_t *out) {
    size_t inSz = sizeof(SMCKeyData_t), outSz = sizeof(SMCKeyData_t);
    return IOConnectCallStructMethod(conn, KERNEL_INDEX_SMC, in, inSz, out, &outSz);
}

static uint32_t fourCC(const char *s) {
    return ((uint32_t)s[0]<<24)|((uint32_t)s[1]<<16)|((uint32_t)s[2]<<8)|s[3];
}

static kern_return_t smcWriteKey(const char *key, uint8_t *bytes, int len) {
    LOG("smcWriteKey: %s\n", key);
    SMCKeyData_t infoIn = {0}, infoOut = {0};
    infoIn.key = fourCC(key);
    infoIn.data8 = SMC_CMD_READ_KEYINFO;
    kern_return_t r = smcCall(&infoIn, &infoOut);
    if (r != KERN_SUCCESS) { LOG("  Read KeyInfo failed: %x\n", r); return r; }

    SMCKeyData_t writeIn = {0}, writeOut = {0};
    writeIn.key = infoIn.key;
    writeIn.data8 = SMC_CMD_WRITE_BYTES;
    writeIn.keyInfo.dataSize = infoOut.keyInfo.dataSize;
    memcpy(writeIn.bytes, bytes, len > 32 ? 32 : len);
    r = smcCall(&writeIn, &writeOut);
    if (r != KERN_SUCCESS) { LOG("  Write Bytes failed: %x (SMC result: %x)\n", r, writeOut.result); }
    else { LOG("  Write success.\n"); }
    return r;
}

static kern_return_t setAppleSiliconFanMode(int fanIndex, int manual) {
    char keyUpper[5], keyLower[5];
    snprintf(keyUpper, sizeof(keyUpper), "F%dMd", fanIndex);
    snprintf(keyLower, sizeof(keyLower), "F%dmd", fanIndex);
    
    uint8_t modeVal = manual ? 1 : 0;
    uint8_t ftstVal = manual ? 1 : 0;
    
    if (manual) {
        LOG("Writing Ftst=1 to unlock Apple Silicon fan control...\n");
        smcWriteKey("Ftst", &ftstVal, 1);
        usleep(50000); // Wait 50ms for SMC to transition state
        
        LOG("Writing mode to %s / %s...\n", keyLower, keyUpper);
        kern_return_t r1 = smcWriteKey(keyLower, &modeVal, 1);
        kern_return_t r2 = smcWriteKey(keyUpper, &modeVal, 1);
        
        if (r1 == KERN_SUCCESS || r2 == KERN_SUCCESS) return KERN_SUCCESS;
    } else {
        LOG("Writing mode to %s / %s...\n", keyLower, keyUpper);
        kern_return_t r1 = smcWriteKey(keyLower, &modeVal, 1);
        kern_return_t r2 = smcWriteKey(keyUpper, &modeVal, 1);
        
        LOG("Writing Ftst=0 to return control to thermalmonitord...\n");
        smcWriteKey("Ftst", &ftstVal, 1);
        
        if (r1 == KERN_SUCCESS || r2 == KERN_SUCCESS) return KERN_SUCCESS;
    }
    
    LOG("Trying Intel fallback (FS! )...\n");
    SMCKeyData_t infoIn = {0}, infoOut = {0}, rdIn = {0}, rdOut = {0};
    char fsModeKey[5] = "FS! ";
    infoIn.key = fourCC(fsModeKey);
    infoIn.data8 = SMC_CMD_READ_KEYINFO;
    if (smcCall(&infoIn, &infoOut) == KERN_SUCCESS) {
        rdIn.key = infoIn.key;
        rdIn.data8 = SMC_CMD_READ_BYTES;
        rdIn.keyInfo.dataSize = infoOut.keyInfo.dataSize;
        if (smcCall(&rdIn, &rdOut) == KERN_SUCCESS) {
            uint16_t mask = ((uint16_t)rdOut.bytes[0] << 8) | rdOut.bytes[1];
            uint16_t bit  = (uint16_t)(1 << fanIndex);
            if (manual) mask |= bit; else mask &= ~bit;
            uint8_t buf[2] = {(uint8_t)((mask >> 8) & 0xFF), (uint8_t)(mask & 0xFF)};
            return smcWriteKey(fsModeKey, buf, 2);
        }
    }

    LOG("All mode set attempts failed.\n");
    return KERN_FAILURE;
}

#include <sys/types.h>
#include <sys/stat.h>
#include <fcntl.h>

int main(int argc, char *argv[]) {
    logFile = fopen("/tmp/smc_helper.log", "a");
    if (logFile) {
        LOG("--- smc_helper started in FIFO mode ---\n");
    }

    if (smcOpen() != KERN_SUCCESS) {
        LOG("Failed to open AppleSMC\n");
        return 2;
    }

    const char *fifoPath = "/tmp/thermos_fifo";
    mkfifo(fifoPath, 0666);
    chmod(fifoPath, 0666); // Ensure everyone can write to it

    LOG("Waiting for commands on %s...\n", fifoPath);

    char line[256];
    // Open FIFO for reading. This blocks until a writer opens it.
    FILE *fifo = fopen(fifoPath, "r");
    if (!fifo) {
        LOG("Failed to open FIFO\n");
        return 3;
    }

    // Keep reading indefinitely. If writer closes, fopen again.
    while (1) {
        if (fgets(line, sizeof(line), fifo)) {
            char verb[32];
            int fanIndex = 0;
            float value = 0;
            
            if (sscanf(line, "%31s %d %f", verb, &fanIndex, &value) == 3) {
                LOG("Command: %s, Fan: %d, Value: %f\n", verb, fanIndex, value);
                
                if (strcmp(verb, "setfanmode") == 0) {
                    setAppleSiliconFanMode(fanIndex, (int)value);
                } else if (strcmp(verb, "setfanspeed") == 0) {
                    char key[5];
                    snprintf(key, sizeof(key), "F%dTg", fanIndex);
                    
                    uint8_t floatBuf[4];
                    memcpy(floatBuf, &value, 4);
                    
                    LOG("Writing float speed to %s...\n", key);
                    kern_return_t r = smcWriteKey(key, floatBuf, 4);
                    
                    if (r != KERN_SUCCESS) {
                        LOG("Float write failed. Trying FPE2...\n");
                        uint16_t raw = (uint16_t)(value * 4);
                        uint8_t fpe2Buf[2] = {(uint8_t)((raw >> 8) & 0xFF), (uint8_t)(raw & 0xFF)};
                        smcWriteKey(key, fpe2Buf, 2);
                    }
                }
            }
        } else {
            // EOF reached (Swift app closed the pipe or crashed).
            // Re-open to wait for the next connection so we stay alive!
            clearerr(fifo);
            fclose(fifo);
            fifo = fopen(fifoPath, "r");
            if (!fifo) break;
            usleep(100000);
        }
    }

    IOServiceClose(conn);
    LOG("smc_helper exiting normally.\n");
    if (logFile) fclose(logFile);
    return 0;
}
