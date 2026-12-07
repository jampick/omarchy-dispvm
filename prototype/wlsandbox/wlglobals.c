/* wlglobals: print the Wayland globals this client is offered, one per line. */
#include <stdio.h>
#include <wayland-client.h>
static void g(void *d, struct wl_registry *r, uint32_t n, const char *i, uint32_t v) { (void)d; (void)r; (void)n; (void)v; puts(i); }
static void gr(void *d, struct wl_registry *r, uint32_t n) { (void)d; (void)r; (void)n; }
static const struct wl_registry_listener l = { g, gr };
int main(void) {
    struct wl_display *dpy = wl_display_connect(NULL);
    if (!dpy) { perror("connect"); return 1; }
    wl_registry_add_listener(wl_display_get_registry(dpy), &l, NULL);
    wl_display_roundtrip(dpy);
    return 0;
}
