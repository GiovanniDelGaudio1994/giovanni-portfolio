#include "FanSensors.h"
#include <IOKit/IOKitLib.h>
#include <math.h>
#include <stdint.h>
#include <string.h>

// AppleSMC read protocol. No fan configuration or write commands are issued.
typedef struct {
    uint32_t key;
    uint8_t version_and_limits[24];
    struct { uint32_t size, type; uint8_t attributes; } info;
    uint8_t result, status, command;
    uint32_t parameter;
    uint8_t bytes[32];
} SensorRequest;

_Static_assert(sizeof(SensorRequest) == 80, "Unexpected sensor ABI");

static int query(io_connect_t port, SensorRequest *request, SensorRequest *reply) {
    size_t size = sizeof(*reply);
    memset(reply, 0, size);
    return IOConnectCallStructMethod(port, 2, request, sizeof(*request), reply, &size)
        == KERN_SUCCESS && size == sizeof(*reply) && reply->result == 0;
}

double notch_fan_rpm(unsigned index) {
    if (index > 9) return -1;
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!service) return -1;
    io_connect_t port = IO_OBJECT_NULL;
    kern_return_t opened = IOServiceOpen(service, mach_task_self(), 0, &port);
    IOObjectRelease(service);
    if (opened != KERN_SUCCESS) return -1;
    SensorRequest request = {0}, reply;
    request.key = ((uint32_t)'F' << 24) | ((uint32_t)('0' + index) << 16) | 0x4163;
    request.command = 9; // Metadata.
    double rpm = -1;
    if (query(port, &request, &reply)) {
        request.info = reply.info;
        request.command = 5; // Read.
        if (request.info.size <= sizeof(reply.bytes) && query(port, &request, &reply)) {
            if (request.info.type == 0x66706532 && request.info.size == 2)
                rpm = ((reply.bytes[0] << 8) | reply.bytes[1]) / 4.0;
            if (request.info.type == 0x666c7420 && request.info.size == 4) {
                float value;
                memcpy(&value, reply.bytes, sizeof(value));
                rpm = value;
            }
        }
    }
    IOServiceClose(port);
    return isfinite(rpm) && rpm >= 0 && rpm <= 30000 ? rpm : -1;
}
