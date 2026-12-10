#define _GNU_SOURCE
#include <dlfcn.h>
#include <netdb.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int getaddrinfo(const char *node, const char *service, const struct addrinfo *hints,
                struct addrinfo **result) {
    if (node != NULL && strcmp(node, "openfood-blocked-resolver.invalid") == 0) {
        const char *ready_fd = getenv("OPENFOOD_RESOLVER_READY");
        const char *release_fd = getenv("OPENFOOD_RESOLVER_RELEASE");
        char byte = 'R';
        if (ready_fd == NULL || release_fd == NULL || write(atoi(ready_fd), &byte, 1) != 1) {
            return EAI_FAIL;
        }
        if (read(atoi(release_fd), &byte, 1) < 0) {
            return EAI_FAIL;
        }
        return EAI_NONAME;
    }
    int (*resolve)(const char *, const char *, const struct addrinfo *, struct addrinfo **);
    resolve = dlsym(RTLD_NEXT, "getaddrinfo");
    return resolve(node, service, hints, result);
}
