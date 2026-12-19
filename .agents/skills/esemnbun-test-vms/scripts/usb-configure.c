// usb-configure <vendor hex> <product hex> [probe]
// With "probe" it only opens and closes the device: exit 0 when the device is there and can be opened.
// Re-enumerates a USB device and sets its first configuration, so that a program that sees it arrive afterwards
// finds it configured. For devices macOS leaves unconfigured (a USB Bluetooth adapter): QEMU's usb-host never
// configures a device that has one configuration, and without this the guest's driver cannot start it.
// Build: cc -o ~/VMs/bin/usb-configure usb-configure.c -I/opt/homebrew/include/libusb-1.0 -L/opt/homebrew/lib -lusb-1.0
#include <libusb.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
static libusb_device_handle *open_wait(libusb_context *ctx, int vid, int pid, int tries) {
    for (int i = 0; i < tries; i++) {
        libusb_device_handle *h = libusb_open_device_with_vid_pid(ctx, (uint16_t)vid, (uint16_t)pid);
        if (h) return h;
        usleep(100000);
    }
    return NULL;
}
int main(int argc, char **argv) {
    if (argc < 3) { fprintf(stderr, "usage: usb-configure <vendor hex> <product hex> [probe]\n"); return 2; }
    int vid = (int)strtol(argv[1], NULL, 16), pid = (int)strtol(argv[2], NULL, 16);
    libusb_context *ctx; if (libusb_init(&ctx)) return 2;
    libusb_set_option(ctx, LIBUSB_OPTION_LOG_LEVEL, LIBUSB_LOG_LEVEL_WARNING);
    if (argc > 3) { libusb_device_handle *p = open_wait(ctx, vid, pid, 1); if (p) libusb_close(p); _exit(p ? 0 : 1); }
    libusb_device_handle *h = open_wait(ctx, vid, pid, 30);
    if (!h) { fprintf(stderr, "device %04x:%04x not found\n", vid, pid); return 1; }
    libusb_reset_device(h);            // the device leaves and comes back unconfigured
    libusb_close(h);
    usleep(300000);
    h = open_wait(ctx, vid, pid, 50);
    if (!h) { fprintf(stderr, "device did not come back\n"); return 1; }
    int rc = libusb_set_configuration(h, 1);
    if (rc) fprintf(stderr, "set_configuration: %s\n", libusb_error_name(rc));
    libusb_close(h);
    // No libusb_exit: on macOS it can wait for ever when the device has just re-enumerated.
    _exit(rc ? 1 : 0);
}
