#include "PlatformSerial.h"

#include <IOKit/IOKitLib.h>
#include <CoreFoundation/CoreFoundation.h>
#include <string.h>

static char g_serial[64];

const char *kratius_platform_serial_cstr(void) {
    g_serial[0] = '\0';
    io_service_t service =
        IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"));
    if (!service) {
        return g_serial;
    }

    CFTypeRef prop = IORegistryEntryCreateCFProperty(
        service, CFSTR("IOPlatformSerialNumber"), kCFAllocatorDefault, 0);
    IOObjectRelease(service);

    if (!prop) {
        return g_serial;
    }

    if (CFGetTypeID(prop) == CFStringGetTypeID()) {
        if (CFStringGetCString((CFStringRef)prop, g_serial, sizeof(g_serial), kCFStringEncodingUTF8)) {
            CFRelease(prop);
            return g_serial;
        }
    } else if (CFGetTypeID(prop) == CFDataGetTypeID()) {
        CFIndex len = CFDataGetLength((CFDataRef)prop);
        if (len > 0 && len < (CFIndex)sizeof(g_serial)) {
            CFDataGetBytes((CFDataRef)prop, CFRangeMake(0, len), (UInt8 *)g_serial);
            g_serial[len] = '\0';
        }
    }
    CFRelease(prop);
    return g_serial;
}