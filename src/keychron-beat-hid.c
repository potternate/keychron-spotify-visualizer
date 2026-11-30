// SPDX-License-Identifier: MIT
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/hid/IOHIDManager.h>
#include <libproc.h>
#include <string.h>

int is_spotify_process(int pid) {
    char path[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath(pid, path, sizeof path) <= 0) return 0;
    const char *prefix = "/Spotify.app/Contents/";
    return strstr(path, prefix) != NULL;
}

IOHIDDeviceRef open_keychron(uint16_t vendor, uint16_t product) {
    const void *keys[] = { CFSTR(kIOHIDVendorIDKey), CFSTR(kIOHIDProductIDKey),
                           CFSTR(kIOHIDPrimaryUsagePageKey), CFSTR(kIOHIDPrimaryUsageKey) };
    int ids[] = {vendor, product, 0xff60, 0x61};
    const void *values[4];
    for (int i = 0; i < 4; ++i) values[i] = CFNumberCreate(NULL, kCFNumberIntType, &ids[i]);
    CFDictionaryRef match = CFDictionaryCreate(NULL, keys, values, 4,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    for (int i = 0; i < 4; ++i) CFRelease(values[i]);
    IOHIDManagerRef manager = IOHIDManagerCreate(NULL, 0);
    IOHIDManagerSetDeviceMatching(manager, match);
    CFRelease(match);
    CFSetRef devices = IOHIDManagerCopyDevices(manager);
    IOHIDDeviceRef device = NULL;
    if (devices && CFSetGetCount(devices) == 1) {
        CFSetGetValues(devices, (const void **)&device);
        if (IOHIDDeviceOpen(device, 0) == kIOReturnSuccess) CFRetain(device);
        else device = NULL;
    }
    if (devices) CFRelease(devices);
    CFRelease(manager);
    return device;
}

int keychron_brightness(IOHIDDeviceRef device, unsigned char level) {
    uint8_t packet[32] = {0x07, 0x80, level};
    return IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, packet, sizeof packet) == kIOReturnSuccess;
}

int keychron_color(IOHIDDeviceRef device, unsigned char hue, unsigned char saturation) {
    uint8_t packet[32] = {0x07, 0x83, hue, saturation};
    return IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, packet, sizeof packet) == kIOReturnSuccess;
}
