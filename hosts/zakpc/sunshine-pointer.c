// Sunshine falls back to XTest on this headless seat. Route its input
// through Sway so native and XWayland windows receive it.
#define _GNU_SOURCE
#include <X11/Xlib-xcb.h>
#include <X11/extensions/XTest.h>
#include <dlfcn.h>
#include <linux/input-event-codes.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#include <xkbcommon/xkbcommon-x11.h>
#include "keyboard.h"
#include "pointer.h"

static struct wl_display *display;
static struct zwlr_virtual_pointer_v1 *pointer;
static pthread_once_t once = PTHREAD_ONCE_INIT;
static struct wl_display *keyboard_display;
static struct wl_seat *keyboard_seat;
static struct zwp_virtual_keyboard_manager_v1 *keyboard_manager;
static struct zwp_virtual_keyboard_v1 *keyboard;
static struct xkb_state *keyboard_state;
static pthread_mutex_t keyboard_lock = PTHREAD_MUTEX_INITIALIZER;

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

static void keyboard_global(void *data, struct wl_registry *registry, uint32_t name,
                            const char *interface, uint32_t version) {
    if (!strcmp(interface, wl_seat_interface.name) && !keyboard_seat)
        keyboard_seat = wl_registry_bind(registry, name, &wl_seat_interface, 1);
    if (!strcmp(interface, zwp_virtual_keyboard_manager_v1_interface.name))
        keyboard_manager = wl_registry_bind(registry, name,
            &zwp_virtual_keyboard_manager_v1_interface, 1);
}

static int connect_keyboard(Display *d) {
    static const struct wl_registry_listener listener = {keyboard_global, removed};
    keyboard_display = wl_display_connect(NULL);
    if (!keyboard_display) return 0;
    struct wl_registry *registry = wl_display_get_registry(keyboard_display);
    wl_registry_add_listener(registry, &listener, NULL);
    wl_display_roundtrip(keyboard_display);
    wl_registry_destroy(registry);
    if (!keyboard_manager || !keyboard_seat) return 0;

    xcb_connection_t *xcb = XGetXCBConnection(d);
    if (!xkb_x11_setup_xkb_extension(xcb, XKB_X11_MIN_MAJOR_XKB_VERSION,
            XKB_X11_MIN_MINOR_XKB_VERSION, XKB_X11_SETUP_XKB_EXTENSION_NO_FLAGS,
            NULL, NULL, NULL, NULL)) return 0;
    struct xkb_context *context = xkb_context_new(XKB_CONTEXT_NO_FLAGS);
    if (!context) return 0;
    int device = xkb_x11_get_core_keyboard_device_id(xcb);
    struct xkb_keymap *keymap = xkb_x11_keymap_new_from_device(context, xcb,
        device, XKB_KEYMAP_COMPILE_NO_FLAGS);
    xkb_context_unref(context);
    if (!keymap) return 0;
    char *keymap_text = xkb_keymap_get_as_string(keymap, XKB_KEYMAP_FORMAT_TEXT_V1);
    keyboard_state = xkb_state_new(keymap);
    xkb_keymap_unref(keymap);
    if (!keymap_text || !keyboard_state) {
        free(keymap_text);
        return 0;
    }
    size_t size = strlen(keymap_text) + 1;
    int fd = memfd_create("sunshine-keymap", MFD_CLOEXEC);
    if (fd < 0 || write(fd, keymap_text, size) != (ssize_t)size) {
        if (fd >= 0) close(fd);
        free(keymap_text);
        return 0;
    }
    free(keymap_text);
    keyboard = zwp_virtual_keyboard_manager_v1_create_virtual_keyboard(
        keyboard_manager, keyboard_seat);
    zwp_virtual_keyboard_v1_keymap(keyboard, WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1, fd, size);
    close(fd);
    return wl_display_flush(keyboard_display) >= 0;
}

int XTestFakeKeyEvent(Display *d, unsigned int keycode, Bool down, unsigned long delay) {
    static int attempted;
    pthread_mutex_lock(&keyboard_lock);
    if (!attempted) {
        attempted = 1;
        if (!connect_keyboard(d)) keyboard = NULL;
    }
    if (!keyboard || keycode < 8) {
        pthread_mutex_unlock(&keyboard_lock);
        int (*fallback)(Display *, unsigned int, Bool, unsigned long) =
            dlsym(RTLD_NEXT, "XTestFakeKeyEvent");
        return fallback ? fallback(d, keycode, down, delay) : 0;
    }
    zwp_virtual_keyboard_v1_key(keyboard, now(), keycode - 8, !!down);
    xkb_state_update_key(keyboard_state, keycode, down ? XKB_KEY_DOWN : XKB_KEY_UP);
    zwp_virtual_keyboard_v1_modifiers(keyboard,
        xkb_state_serialize_mods(keyboard_state, XKB_STATE_MODS_DEPRESSED),
        xkb_state_serialize_mods(keyboard_state, XKB_STATE_MODS_LATCHED),
        xkb_state_serialize_mods(keyboard_state, XKB_STATE_MODS_LOCKED),
        xkb_state_serialize_layout(keyboard_state, XKB_STATE_LAYOUT_EFFECTIVE));
    int result = wl_display_flush(keyboard_display) >= 0;
    pthread_mutex_unlock(&keyboard_lock);
    return result;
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
