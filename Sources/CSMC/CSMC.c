#include "CSMC.h"

#include <IOKit/IOKitLib.h>
#include <string.h>

// Layout expected by the AppleSMC driver (80 bytes in total).
typedef struct { uint8_t major, minor, build, reserved; uint16_t release; } SMCVersion;
typedef struct { uint16_t version, length; uint32_t cpu, gpu, mem; } SMCPowerLimit;
typedef struct { uint32_t size, type; uint8_t attributes; } SMCKeyInfo;
typedef struct {
    uint32_t key;
    SMCVersion version;
    SMCPowerLimit powerLimit;
    SMCKeyInfo info;
    uint8_t result, status, command;
    uint32_t index;
    uint8_t bytes[32];
} SMCMessage;

_Static_assert(sizeof(SMCMessage) == 80, "SMC message must be 80 bytes");

enum { kSMCSelector = 2, kSMCReadKey = 5, kSMCWriteKey = 6, kSMCReadKeyInfo = 9 };

static io_connect_t connection = IO_OBJECT_NULL;

static uint32_t four_cc(const char *s) {
    return ((uint32_t)(uint8_t)s[0] << 24) | ((uint32_t)(uint8_t)s[1] << 16) |
           ((uint32_t)(uint8_t)s[2] << 8) | (uint32_t)(uint8_t)s[3];
}

static int32_t smc_call_code(const SMCMessage *in, SMCMessage *out) {
    size_t size = sizeof(SMCMessage);
    kern_return_t kr = IOConnectCallStructMethod(connection, kSMCSelector, in, sizeof(SMCMessage), out, &size);
    return kr != KERN_SUCCESS ? kr : out->result;
}

static bool smc_call(const SMCMessage *in, SMCMessage *out) { return smc_call_code(in, out) == 0; }

bool smc_open(void) {
    if (connection != IO_OBJECT_NULL) return true;

    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (service == IO_OBJECT_NULL) {
        service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMCKeysEndpoint"));
    }
    if (service == IO_OBJECT_NULL) return false;

    kern_return_t kr = IOServiceOpen(service, mach_task_self(), 0, &connection);
    IOObjectRelease(service);
    if (kr != KERN_SUCCESS) connection = IO_OBJECT_NULL;
    return kr == KERN_SUCCESS;
}

bool smc_read(const char *key, double *value) {
    if (key == NULL || strlen(key) != 4 || !smc_open()) return false;

    SMCMessage request = {0}, info = {0}, reply = {0};
    request.key = four_cc(key);
    request.command = kSMCReadKeyInfo;
    if (!smc_call(&request, &info)) return false;

    request.info.size = info.info.size;
    request.command = kSMCReadKey;
    if (!smc_call(&request, &reply)) return false;

    if (info.info.type == four_cc("flt ") && info.info.size == 4) {
        float f;
        memcpy(&f, reply.bytes, sizeof f);
        *value = f;
        return true;
    }
    if (info.info.type == four_cc("ui8 ") && info.info.size == 1) {
        *value = reply.bytes[0];
        return true;
    }
    return false;
}

int32_t smc_write(const char *key, double value) {
    if (key == NULL || strlen(key) != 4) return kIOReturnBadArgument;
    if (!smc_open()) return kIOReturnNotOpen;

    SMCMessage request = {0}, info = {0}, reply = {0};
    request.key = four_cc(key);
    request.command = kSMCReadKeyInfo;
    int32_t code = smc_call_code(&request, &info);
    if (code != 0) return code;

    if (info.info.type == four_cc("flt ") && info.info.size == 4) {
        float f = (float)value;
        memcpy(request.bytes, &f, sizeof f);
    } else if (info.info.type == four_cc("ui8 ") && info.info.size == 1) {
        request.bytes[0] = (uint8_t)value;
    } else {
        return kIOReturnUnsupported;
    }
    request.info.size = info.info.size;
    request.command = kSMCWriteKey;
    return smc_call_code(&request, &reply);
}
