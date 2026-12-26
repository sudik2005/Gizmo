#include "CSensors.h"

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <libkern/OSByteOrder.h>
#include <math.h>
#include <stdbool.h>
#include <string.h>

// Reading only: nothing in this file can change anything.

// MARK: SMC

// Layout expected by the AppleSMC driver, as in CSMC.c.
typedef struct {
    uint32_t key;
    uint8_t version[8];
    uint8_t powerLimit[16];
    struct { uint32_t size, type; uint8_t attributes; } info;
    uint8_t result, status, command;
    uint32_t index;
    uint8_t bytes[32];
} SMCMessage;

_Static_assert(sizeof(SMCMessage) == 80, "SMC message must be 80 bytes");

enum { kSMCSelector = 2, kSMCReadKey = 5, kSMCKeyAtIndex = 8, kSMCReadKeyInfo = 9 };

static bool smc_call(io_connect_t connection, const SMCMessage *in, SMCMessage *out) {
    size_t size = sizeof(SMCMessage);
    return IOConnectCallStructMethod(connection, kSMCSelector, in, sizeof(SMCMessage), out, &size) == KERN_SUCCESS
        && out->result == 0;
}

static void write_code(uint32_t code, char text[5]) {
    for (int i = 0; i < 4; i++) text[i] = (char)(code >> (24 - 8 * i));
    text[4] = 0;
}

static bool read_key(io_connect_t connection, uint32_t key, SMCMessage *info, SMCMessage *reply) {
    SMCMessage request = {0};
    request.key = key;
    request.command = kSMCReadKeyInfo;
    if (!smc_call(connection, &request, info)) return false;
    request.info.size = info->info.size;
    request.command = kSMCReadKey;
    return smc_call(connection, &request, reply);
}

int sensors_scan_smc(char first, SensorReading *list, int capacity) {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (service == IO_OBJECT_NULL) {
        service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMCKeysEndpoint"));
    }
    if (service == IO_OBJECT_NULL) return 0;
    io_connect_t connection = IO_OBJECT_NULL;
    kern_return_t opened = IOServiceOpen(service, mach_task_self(), 0, &connection);
    IOObjectRelease(service);
    if (opened != KERN_SUCCESS) return 0;

    int found = 0;
    SMCMessage info = {0}, reply = {0};
    uint32_t count = 0;
    if (read_key(connection, '#KEY', &info, &reply)) count = OSReadBigInt32(reply.bytes, 0);
    for (uint32_t index = 0; index < count && found < capacity; index++) {
        SMCMessage request = {0}, entry = {0};
        request.command = kSMCKeyAtIndex;
        request.index = index;
        if (!smc_call(connection, &request, &entry) || (char)(entry.key >> 24) != first) continue;
        if (!read_key(connection, entry.key, &info, &reply)) continue;

        SensorReading *reading = &list[found++];
        memset(reading, 0, sizeof *reading);
        write_code(entry.key, reading->name);
        write_code(info.info.type, reading->type);
        reading->value = NAN;
        if (strcmp(reading->type, "flt ") == 0 && info.info.size == 4) {
            float value;
            memcpy(&value, reply.bytes, sizeof value);
            reading->value = value;
        } else if (strcmp(reading->type, "ui8 ") == 0 && info.info.size == 1) {
            reading->value = reply.bytes[0];
        }
    }
    IOServiceClose(connection);
    return found;
}

// MARK: Sensors outside the SMC

// Part of IOKit, but Apple doesn't publish the declarations.
typedef struct __IOHIDEvent *IOHIDEventRef;
typedef struct __IOHIDServiceClient *IOHIDServiceClientRef;
typedef struct __IOHIDEventSystemClient *IOHIDEventSystemClientRef;
extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef allocator);
extern int IOHIDEventSystemClientSetMatching(IOHIDEventSystemClientRef client, CFDictionaryRef matching);
extern CFArrayRef IOHIDEventSystemClientCopyServices(IOHIDEventSystemClientRef client);
extern IOHIDEventRef IOHIDServiceClientCopyEvent(IOHIDServiceClientRef service, int64_t type, int32_t options, int64_t timestamp);
extern CFTypeRef IOHIDServiceClientCopyProperty(IOHIDServiceClientRef service, CFStringRef key);
extern double IOHIDEventGetFloatValue(IOHIDEventRef event, int32_t field);

enum { kAppleVendorPage = 0xff00, kTemperatureUsage = 5, kTemperatureEvent = 15 };

static IOHIDEventSystemClientRef copy_client(void) {
    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
    if (!client) return NULL;
    int page = kAppleVendorPage, usage = kTemperatureUsage;
    CFStringRef keys[] = { CFSTR("PrimaryUsagePage"), CFSTR("PrimaryUsage") };
    CFNumberRef values[] = { CFNumberCreate(NULL, kCFNumberIntType, &page), CFNumberCreate(NULL, kCFNumberIntType, &usage) };
    CFDictionaryRef matching = CFDictionaryCreate(NULL, (const void **)keys, (const void **)values, 2,
                                                  &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    IOHIDEventSystemClientSetMatching(client, matching);
    CFRelease(matching);
    CFRelease(values[0]);
    CFRelease(values[1]);
    return client;
}

static void copy_name(IOHIDServiceClientRef service, char *name, CFIndex size) {
    name[0] = 0;
    CFTypeRef product = IOHIDServiceClientCopyProperty(service, CFSTR("Product"));
    if (!product) return;
    if (CFGetTypeID(product) == CFStringGetTypeID()) CFStringGetCString(product, name, size, kCFStringEncodingUTF8);
    CFRelease(product);
}

static double temperature(IOHIDServiceClientRef service) {
    IOHIDEventRef event = IOHIDServiceClientCopyEvent(service, kTemperatureEvent, 0, 0);
    if (!event) return NAN;
    double value = IOHIDEventGetFloatValue(event, kTemperatureEvent << 16);
    CFRelease(event);
    return value;
}

int sensors_scan_hid(SensorReading *list, int capacity) {
    IOHIDEventSystemClientRef client = copy_client();
    if (!client) return 0;
    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    int found = 0;
    for (CFIndex i = 0; services && i < CFArrayGetCount(services) && found < capacity; i++) {
        IOHIDServiceClientRef service = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(services, i);
        SensorReading *reading = &list[found++];
        memset(reading, 0, sizeof *reading);
        copy_name(service, reading->name, sizeof reading->name);
        reading->value = temperature(service);
    }
    if (services) CFRelease(services);
    CFRelease(client);
    return found;
}

double sensors_hottest_hid(const char *prefix) {
    static IOHIDEventSystemClientRef client = NULL;
    static CFMutableArrayRef matches = NULL;
    static char matched[64];

    if (!matches || strcmp(matched, prefix) != 0) {
        if (matches) CFRelease(matches);
        if (client) CFRelease(client);
        matches = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
        strlcpy(matched, prefix, sizeof matched);
        client = copy_client();
        CFArrayRef services = client ? IOHIDEventSystemClientCopyServices(client) : NULL;
        for (CFIndex i = 0; services && i < CFArrayGetCount(services); i++) {
            const void *service = CFArrayGetValueAtIndex(services, i);
            char name[64];
            copy_name((IOHIDServiceClientRef)service, name, sizeof name);
            if (strncmp(name, prefix, strlen(prefix)) == 0) CFArrayAppendValue(matches, service);
        }
        if (services) CFRelease(services);
    }

    double hottest = NAN;
    for (CFIndex i = 0; i < CFArrayGetCount(matches); i++) {
        double value = temperature((IOHIDServiceClientRef)CFArrayGetValueAtIndex(matches, i));
        if (value > 10 && value < 130 && !(value <= hottest)) hottest = value;
    }
    if (isnan(hottest)) { // look again next time; the list can be out of date after sleep
        CFRelease(matches);
        matches = NULL;
    }
    return hottest;
}
