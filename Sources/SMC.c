// Minimal AppleSMC reader (works without root for reading keys).
#include "SensorBridge.h"
#include <IOKit/IOKitLib.h>
#include <string.h>

typedef struct { char major, minor, build, reserved[1]; uint16_t release; } SMCVers;
typedef struct { uint16_t version, length; uint32_t cpuPLimit, gpuPLimit, memPLimit; } SMCPLimit;
typedef struct { uint32_t dataSize, dataType; char dataAttributes; } SMCKeyInfo;
typedef struct {
    uint32_t key; SMCVers vers; SMCPLimit pLimitData; SMCKeyInfo keyInfo;
    char result, status, data8; uint32_t data32; unsigned char bytes[32];
} SMCParam;

enum { kSMCUserClient = 2, kSMCReadKey = 5, kSMCGetKeyInfo = 9, kSMCGetKeyFromIndex = 8 };

static io_connect_t gConn = 0;

static int smc_open(void) {
    if (gConn) return 1;
    io_service_t svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!svc) return 0;
    kern_return_t kr = IOServiceOpen(svc, mach_task_self(), 0, &gConn);
    IOObjectRelease(svc);
    return kr == KERN_SUCCESS;
}

static int smc_call(SMCParam *in, SMCParam *out) {
    size_t outSize = sizeof(SMCParam);
    return IOConnectCallStructMethod(gConn, kSMCUserClient, in, sizeof(SMCParam), out, &outSize) == KERN_SUCCESS
        && out->result == 0;
}

static uint32_t fourcc(const char *s) { return ((uint32_t)s[0]<<24)|((uint32_t)s[1]<<16)|((uint32_t)s[2]<<8)|(uint32_t)s[3]; }

static int smc_read(uint32_t key, double *value) {
    SMCParam in = {0}, out = {0};
    in.key = key; in.data8 = kSMCGetKeyInfo;
    if (!smc_call(&in, &out)) return 0;
    SMCKeyInfo info = out.keyInfo;
    memset(&in, 0, sizeof in); memset(&out, 0, sizeof out);
    in.key = key; in.keyInfo.dataSize = info.dataSize; in.data8 = kSMCReadKey;
    if (!smc_call(&in, &out)) return 0;
    if (info.dataType == fourcc("flt ") && info.dataSize == 4) {
        float f; memcpy(&f, out.bytes, 4); *value = f; return 1;
    }
    if (info.dataType == fourcc("sp78") && info.dataSize == 2) {
        *value = (int16_t)((out.bytes[0] << 8) | out.bytes[1]) / 256.0; return 1;
    }
    if (info.dataType == fourcc("fpe2") && info.dataSize == 2) {
        *value = ((out.bytes[0] << 8) | out.bytes[1]) / 4.0; return 1;
    }
    return 0;
}

int sb_smc_read(const char *key, double *value) {
    if (!smc_open() || strlen(key) != 4) return 0;
    return smc_read(fourcc(key), value);
}

int sb_smc_list(const char prefix, char *keys, double *values, int max) {
    if (!smc_open()) return 0;
    double count = 0;
    if (!smc_read(fourcc("#KEY"), &count)) {
        // #KEY is ui32
        SMCParam in = {0}, out = {0};
        in.key = fourcc("#KEY"); in.keyInfo.dataSize = 4; in.data8 = kSMCReadKey;
        if (!smc_call(&in, &out)) return 0;
        count = (out.bytes[0]<<24)|(out.bytes[1]<<16)|(out.bytes[2]<<8)|out.bytes[3];
    }
    int n = 0;
    for (uint32_t i = 0; i < (uint32_t)count && n < max; i++) {
        SMCParam in = {0}, out = {0};
        in.data8 = kSMCGetKeyFromIndex; in.data32 = i;
        if (!smc_call(&in, &out)) continue;
        uint32_t k = out.key;
        char name[5] = { (char)(k>>24), (char)(k>>16), (char)(k>>8), (char)k, 0 };
        if (name[0] != prefix) continue;
        double v;
        if (smc_read(k, &v)) { memcpy(keys + n*5, name, 5); values[n++] = v; }
    }
    return n;
}
