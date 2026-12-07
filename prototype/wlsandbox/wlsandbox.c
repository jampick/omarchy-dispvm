/* wlsandbox: give a command a RESTRICTED Wayland socket.
 *
 *   wlsandbox APP_ID INSTANCE_ID SOCKET_PATH COMMAND [ARGS...]
 *
 * Asks the compositor (wp_security_context_v1) to listen on SOCKET_PATH and to
 * treat every client that connects there as sandboxed. Hyprland then withholds
 * its privileged protocols (screen capture, clipboard managers, virtual
 * keyboard and so on) from those clients. COMMAND runs with WAYLAND_DISPLAY set
 * to SOCKET_PATH; when it exits the socket stops accepting connections.
 */
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>
#include <wayland-client.h>
#include "security-context-v1-client-protocol.h"

static struct wp_security_context_manager_v1 *manager;

static void global(void *data, struct wl_registry *reg, uint32_t name, const char *iface, uint32_t ver) {
    (void)data; (void)ver;
    if (strcmp(iface, wp_security_context_manager_v1_interface.name) == 0)
        manager = wl_registry_bind(reg, name, &wp_security_context_manager_v1_interface, 1);
}
static void global_remove(void *d, struct wl_registry *r, uint32_t n) { (void)d; (void)r; (void)n; }
static const struct wl_registry_listener reg_listener = { global, global_remove };

int main(int argc, char **argv) {
    if (argc < 5) { fprintf(stderr, "usage: wlsandbox APP_ID INSTANCE_ID SOCKET_PATH COMMAND [ARGS...]\n"); return 2; }
    const char *app_id = argv[1], *instance = argv[2], *path = argv[3];

    struct wl_display *dpy = wl_display_connect(NULL);
    if (!dpy) { perror("wlsandbox: cannot connect to the compositor"); return 1; }
    struct wl_registry *reg = wl_display_get_registry(dpy);
    wl_registry_add_listener(reg, &reg_listener, NULL);
    wl_display_roundtrip(dpy);
    if (!manager) { fprintf(stderr, "wlsandbox: compositor has no wp_security_context_manager_v1, refusing to run unsandboxed\n"); return 1; }

    struct sockaddr_un addr = { .sun_family = AF_UNIX };
    if (strlen(path) >= sizeof addr.sun_path) { fprintf(stderr, "wlsandbox: socket path too long\n"); return 1; }
    strcpy(addr.sun_path, path);
    unlink(path);
    int lfd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (lfd < 0 || bind(lfd, (struct sockaddr *)&addr, sizeof addr) < 0 || listen(lfd, 8) < 0) { perror("wlsandbox: socket"); return 1; }

    int closefd[2];
    if (pipe(closefd) < 0) { perror("wlsandbox: pipe"); return 1; }

    struct wp_security_context_v1 *ctx = wp_security_context_manager_v1_create_listener(manager, lfd, closefd[0]);
    wp_security_context_v1_set_sandbox_engine(ctx, "agentvm");
    wp_security_context_v1_set_app_id(ctx, app_id);
    wp_security_context_v1_set_instance_id(ctx, instance);
    wp_security_context_v1_commit(ctx);
    wp_security_context_v1_destroy(ctx);
    if (wl_display_roundtrip(dpy) < 0) { fprintf(stderr, "wlsandbox: compositor rejected the security context\n"); return 1; }
    close(lfd); close(closefd[0]);

    pid_t pid = fork();
    if (pid < 0) { perror("wlsandbox: fork"); return 1; }
    if (pid == 0) {
        close(closefd[1]);
        close(wl_display_get_fd(dpy));
        setenv("WAYLAND_DISPLAY", path, 1);
        execvp(argv[4], argv + 4);
        perror("wlsandbox: exec");
        _exit(127);
    }
    int status = 0;
    while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
    close(closefd[1]);          /* compositor stops listening */
    unlink(path);
    wl_display_disconnect(dpy);
    return WIFEXITED(status) ? WEXITSTATUS(status) : 1;
}
