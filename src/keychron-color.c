// SPDX-License-Identifier: MIT
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/hid/IOHIDManager.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

IOHIDDeviceRef open_keychron(uint16_t vendor, uint16_t product);

struct Response {
    const uint8_t *request;
    int confirmed;
};

static void input(void *context, IOReturn result, void *sender, IOHIDReportType type,
                  uint32_t id, uint8_t *report, CFIndex size) {
    struct Response *response = context;
    if (result != kIOReturnSuccess || size < 4 || memcmp(report, response->request, 4) != 0) return;
    response->confirmed = 1;
    CFRunLoopStop(CFRunLoopGetCurrent());
}

int main(int argc, char **argv) {
    if (argc != 3 && argc != 5) {
        fprintf(stderr, "Usage: keychron-color HUE SATURATION [VENDOR_ID PRODUCT_ID]\n");
        return 2;
    }
    uint8_t query[32] = {0x07, 0x83}; // VIA v10 RGB color, without EEPROM save.
    for (int i = 1; i <= 2; ++i) {
        char *end;
        long value = strtol(argv[i], &end, 10);
        if (end == argv[i] || *end || value < 0 || value > 255) return 2;
        query[i+1] = (uint8_t)value;
    }
    uint16_t ids[] = {0x3434, 0x0107};
    if (argc == 5) {
        for (int i = 0; i < 2; ++i) {
            char *end;
            long id = strtol(argv[i + 3], &end, 0);
            if (end == argv[i + 3] || *end || id < 0 || id > UINT16_MAX) return 2;
            ids[i] = (uint16_t)id;
        }
    }
    IOHIDDeviceRef device = open_keychron(ids[0], ids[1]);
    if (!device) { puts("Could not open a matching VIA keyboard."); return 1; }
    uint8_t buffer[32];
    struct Response response = {query, 0};
    IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
    IOHIDDeviceRegisterInputReportCallback(device, buffer, sizeof buffer, input, &response);
    IOReturn status = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, query, sizeof query);
    if (status) { printf("Query error: %x\n", status); return 1; }
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1, false);
    return response.confirmed ? 0 : 1;
}
