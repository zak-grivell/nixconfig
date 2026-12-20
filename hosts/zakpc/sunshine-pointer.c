// Sunshine falls back to XTest on this headless seat. Route its mouse
// through Sway so native windows and the screencast see the same cursor.
#include <X11/extensions/XTest.h>
#include <dlfcn.h>
#include <linux/input-event-codes.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "pointer.h"

static struct wl_display *display;
static struct zwlr_virtual_pointer_v1 *pointer;
static pthread_once_t once = PTHREAD_ONCE_INIT;

// Keep the preload in the Nix wrapper, but don't pass it on to games.
__attribute__((constructor)) static void init(void) {
    if (dlsym(RTLD_NEXT, "XTestFakeMotionEvent"))
        unsetenv("LD_PRELOAD");
}

static void global(void *data, struct wl_registry *registry, uint32_t name,
                   const char *interface, uint32_t version) {
    if (!strcmp(interface, zwlr_virtual_pointer_manager_v1_interface.name)) {
        struct zwlr_virtual_pointer_manager_v1 *manager = wl_registry_bind(
            registry, name, &zwlr_virtual_pointer_manager_v1_interface, 1);
        pointer = zwlr_virtual_pointer_manager_v1_create_virtual_pointer(manager, NULL);
        zwlr_virtual_pointer_manager_v1_destroy(manager);
    }
}

static void removed(void *data, struct wl_registry *registry, uint32_t name) {}

static void connect_pointer(void) {
    static const struct wl_registry_listener listener = {global, removed};
    display = wl_display_connect(NULL);
    if (!display) return;
    struct wl_registry *registry = wl_display_get_registry(display);
    wl_registry_add_listener(registry, &listener, NULL);
    wl_display_roundtrip(display);
    wl_registry_destroy(registry);
}

static uint32_t now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static int frame(void) {
    zwlr_virtual_pointer_v1_frame(pointer);
    return wl_display_flush(display) >= 0;
}

int XTestFakeMotionEvent(Display *d, int screen, int x, int y, unsigned long delay) {
    pthread_once(&once, connect_pointer);
    if (!pointer) return 0;
    XWindowAttributes root;
    if (!XGetWindowAttributes(d, DefaultRootWindow(d), &root)) return 0;
    zwlr_virtual_pointer_v1_motion_absolute(pointer, now(), x < 0 ? 0 : x,
                                            y < 0 ? 0 : y, root.width, root.height);
    return frame();
}

int XTestFakeRelativeMotionEvent(Display *d, int x, int y, unsigned long delay) {
    pthread_once(&once, connect_pointer);
    if (!pointer) return 0;
    zwlr_virtual_pointer_v1_motion(pointer, now(), wl_fixed_from_int(x), wl_fixed_from_int(y));
    return frame();
}

int XTestFakeButtonEvent(Display *d, unsigned int button, Bool down, unsigned long delay) {
    static const unsigned buttons[] = {0, BTN_LEFT, BTN_MIDDLE, BTN_RIGHT,
                                       0, 0, 0, 0, BTN_SIDE, BTN_EXTRA};
    pthread_once(&once, connect_pointer);
    if (!pointer || !button || button >= sizeof(buttons)/sizeof(*buttons)) return 0;
    if (buttons[button]) {
        zwlr_virtual_pointer_v1_button(pointer, now(), buttons[button], !!down);
    } else {
        if (!down) return 1;
        int step = button % 2 ? 1 : -1;
        zwlr_virtual_pointer_v1_axis_source(pointer, WL_POINTER_AXIS_SOURCE_WHEEL);
        zwlr_virtual_pointer_v1_axis_discrete(pointer, now(), button >= 6,
                                              wl_fixed_from_int(15 * step), step);
    }
    return frame();
}
