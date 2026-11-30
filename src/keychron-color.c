// SPDX-License-Identifier: MIT
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/hid/IOHIDManager.h>
#include <stdio.h>
#include <stdlib.h>

static void input(void *context, IOReturn result, void *sender, IOHIDReportType type,
                  uint32_t id, uint8_t *report, CFIndex size) {
    int *confirmed = context;
    if (result != kIOReturnSuccess || size < 4 || report[0] != 0x07 || report[1] != 0x83) return;
    *confirmed = 1;
    CFRunLoopStop(CFRunLoopGetCurrent());
}

int main(int argc, char **argv) {
    if (argc != 3) {
        fprintf(stderr, "Usage: keychron-color HUE SATURATION (each 0–255)\n");
        return 2;
    }
    uint8_t query[32] = {0x07, 0x83}; // VIA v10 RGB color, without EEPROM save.
    for (int i = 1; i < argc; ++i) {
        char *end;
        long value = strtol(argv[i], &end, 10);
        if (end == argv[i] || *end || value < 0 || value > 255) return 2;
        query[i+1] = (uint8_t)value;
    }
    const void *keys[] = { CFSTR(kIOHIDVendorIDKey), CFSTR(kIOHIDProductIDKey),
                           CFSTR(kIOHIDPrimaryUsagePageKey), CFSTR(kIOHIDPrimaryUsageKey) };
    int ids[] = {0x3434, 0x0107, 0xff60, 0x61};
    const void *values[4];
    for (int i = 0; i < 4; ++i) values[i] = CFNumberCreate(NULL, kCFNumberIntType, &ids[i]);
    CFDictionaryRef match = CFDictionaryCreate(NULL, keys, values, 4,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    IOHIDManagerRef manager = IOHIDManagerCreate(NULL, 0);
    IOHIDManagerSetDeviceMatching(manager, match);
    CFSetRef devices = IOHIDManagerCopyDevices(manager);
    if (!devices || CFSetGetCount(devices) != 1) { puts("Expected one Q1 raw HID device."); return 1; }
    IOHIDDeviceRef device;
    CFSetGetValues(devices, (const void **)&device);
    IOReturn status = IOHIDDeviceOpen(device, 0);
    if (status) { printf("Open error: %x\n", status); return 1; }
    uint8_t buffer[32];
    int confirmed = 0;
    IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
    IOHIDDeviceRegisterInputReportCallback(device, buffer, sizeof buffer, input, &confirmed);
    status = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, query, sizeof query);
    if (status) { printf("Query error: %x\n", status); return 1; }
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1, false);
    return confirmed ? 0 : 1;
}
