#!/usr/bin/env bash
set -euo pipefail

# Deterministic Linux regression for Swift compatibility execution under
# explicitly constrained worker-thread stacks (512 KiB matching macOS
# libpthread secondary/DispatchWorker stacks, and 256 KiB as a 2x margin).
# This reproduces the worker-stack constraint locally on Linux; actual Apple
# runtime execution on macOS remains required for release validation.

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD

if [[ $(uname -s) != Linux ]]; then
    printf '%s\n' 'scripts/test/swift-compat-stack-test.sh requires Linux.' >&2
    exit 2
fi

cc_bin=${CC:-cc}
if ! command -v "$cc_bin" >/dev/null 2>&1; then
    printf 'C compiler not found: %s\n' "$cc_bin" >&2
    exit 1
fi

swiftc=${SWIFTC:-}
if [[ -z $swiftc ]]; then
    if command -v swiftc >/dev/null 2>&1; then
        swiftc=$(command -v swiftc)
    else
        local_swift="$root/target/openfood-tools/swift-6.4.3/swift-6.4.3-RELEASE-ubuntu24.04/usr/bin/swiftc"
        if [[ -x $local_swift ]]; then
            swiftc=$local_swift
            export LD_LIBRARY_PATH="$root/target/openfood-tools/swift-6.4.3/compat/usr/lib/x86_64-linux-gnu:$root/target/openfood-tools/swift-6.4.3/swift-6.4.3-RELEASE-ubuntu24.04/usr/lib/swift/linux:${LD_LIBRARY_PATH:-}"
        else
            printf '%s\n' 'swiftc not found; set SWIFTC or install Swift 6.' >&2
            exit 1
        fi
    fi
fi

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

cat > "$work/stack_clamp.c" <<'C'
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <unistd.h>

typedef int (*real_pthread_create_fn)(
    pthread_t *, const pthread_attr_t *, void *(*)(void *), void *);

static real_pthread_create_fn real_pthread_create = NULL;
static int clamp_active = 0;
static int clamp_invalid = 0;
static size_t clamp_limit = 0;
static char clamp_log_path[PATH_MAX];

struct wrapped_arg {
    void *(*start_routine)(void *);
    void *arg;
    size_t requested_limit;
};

__attribute__((constructor))
static void init_stack_clamp(void) {
    real_pthread_create = (real_pthread_create_fn)dlsym(RTLD_NEXT, "pthread_create");

    char exe[PATH_MAX];
    ssize_t n = readlink("/proc/self/exe", exe, sizeof(exe) - 1);
    if (n <= 0) {
        return;
    }
    exe[n] = '\0';
    const char *base = strrchr(exe, '/');
    base = base ? base + 1 : exe;
    if (strcmp(base, "compat-swift") != 0) {
        return;
    }

    const char *limit_env = getenv("OPENFOOD_TEST_WORKER_STACK_BYTES");
    if (!limit_env || !limit_env[0]) {
        return;
    }
    if (limit_env[0] == '-') {
        clamp_invalid = 1;
        return;
    }
    errno = 0;
    char *end = NULL;
    unsigned long long parsed = strtoull(limit_env, &end, 10);
    if (errno == ERANGE || !end || *end != '\0' || parsed < (unsigned long long)PTHREAD_STACK_MIN || parsed > (unsigned long long)SIZE_MAX) {
        clamp_invalid = 1;
        return;
    }

    const char *log_env = getenv("OPENFOOD_TEST_STACK_LOG");
    if (log_env && log_env[0] && strlen(log_env) < sizeof(clamp_log_path)) {
        strcpy(clamp_log_path, log_env);
    }

    clamp_limit = (size_t)parsed;
    clamp_active = 1;
}

static void log_worker_stack(size_t requested_limit) {
    if (!clamp_log_path[0]) {
        return;
    }
    pthread_attr_t actual;
    if (pthread_getattr_np(pthread_self(), &actual) != 0) {
        return;
    }
    size_t actual_size = 0;
    int rc = pthread_attr_getstacksize(&actual, &actual_size);
    pthread_attr_destroy(&actual);
    if (rc != 0) {
        return;
    }
    int fd = open(clamp_log_path, O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (fd < 0) {
        return;
    }
    char buf[128];
    int len = snprintf(
        buf,
        sizeof(buf),
        "requested_limit=%zu actual_stack_bytes=%zu\n",
        requested_limit,
        actual_size);
    if (len > 0 && (size_t)len < sizeof(buf)) {
        ssize_t written = write(fd, buf, (size_t)len);
        (void)written;
    }
    close(fd);
}

static void *trampoline(void *raw) {
    struct wrapped_arg *wrapped = (struct wrapped_arg *)raw;
    void *(*fn)(void *) = wrapped->start_routine;
    void *arg = wrapped->arg;
    size_t requested_limit = wrapped->requested_limit;
    free(wrapped);
    log_worker_stack(requested_limit);
    return fn(arg);
}

int pthread_create(
    pthread_t *thread,
    const pthread_attr_t *attr,
    void *(*start_routine)(void *),
    void *arg) {
    if (!real_pthread_create) {
        return ENOSYS;
    }
    if (clamp_invalid) {
        return EINVAL;
    }
    if (!clamp_active) {
        return real_pthread_create(thread, attr, start_routine, arg);
    }

    pthread_attr_t local_attr;
    if (pthread_attr_init(&local_attr) != 0) {
        return ENOMEM;
    }
    size_t effective = clamp_limit;
    struct rlimit rl;
    if (getrlimit(RLIMIT_STACK, &rl) == 0 && rl.rlim_cur != RLIM_INFINITY &&
        rl.rlim_cur >= (rlim_t)PTHREAD_STACK_MIN && (size_t)rl.rlim_cur < effective) {
        effective = (size_t)rl.rlim_cur;
    }

    if (attr != NULL) {
        int detach = 0, scope = 0, inherit = 0, policy = 0;
        struct sched_param sp;
        size_t guard = 0, req = 0;
        if (pthread_attr_getdetachstate(attr, &detach) == 0) {
            pthread_attr_setdetachstate(&local_attr, detach);
        }
        if (pthread_attr_getscope(attr, &scope) == 0) {
            pthread_attr_setscope(&local_attr, scope);
        }
        if (pthread_attr_getinheritsched(attr, &inherit) == 0) {
            pthread_attr_setinheritsched(&local_attr, inherit);
        }
        if (pthread_attr_getschedpolicy(attr, &policy) == 0) {
            pthread_attr_setschedpolicy(&local_attr, policy);
        }
        if (pthread_attr_getschedparam(attr, &sp) == 0) {
            pthread_attr_setschedparam(&local_attr, &sp);
        }
        if (pthread_attr_getguardsize(attr, &guard) == 0) {
            pthread_attr_setguardsize(&local_attr, guard);
        }
        if (pthread_attr_getstacksize(attr, &req) == 0 && req > 0 && req < effective) {
            effective = req;
        }
    }

    int set_rc = pthread_attr_setstacksize(&local_attr, effective);
    if (set_rc != 0) {
        pthread_attr_destroy(&local_attr);
        return set_rc;
    }

    struct wrapped_arg *wrapped = (struct wrapped_arg *)malloc(sizeof(*wrapped));
    if (!wrapped) {
        pthread_attr_destroy(&local_attr);
        return ENOMEM;
    }
    wrapped->start_routine = start_routine;
    wrapped->arg = arg;
    wrapped->requested_limit = effective;

    int rc = real_pthread_create(thread, &local_attr, trampoline, wrapped);
    pthread_attr_destroy(&local_attr);
    if (rc != 0) {
        free(wrapped);
    }
    return rc;
}
C

"$cc_bin" -shared -fPIC -O2 -Wall -Wextra -Werror "$work/stack_clamp.c" -o "$work/libstack_clamp.so" -ldl -lpthread

# Reject invalid compatibility profile values explicitly.
status=0
OPENFOOD_COMPAT_PROFILE=invalid bash scripts/test/compatibility.sh swift > "$work/invalid.log" 2>&1 || status=$?
if [[ $status -ne 2 ]]; then
    printf 'Expected exit 2 for invalid OPENFOOD_COMPAT_PROFILE, got %s\n' "$status" >&2
    cat "$work/invalid.log" >&2
    exit 1
fi
grep -Fq 'Unknown compatibility profile: invalid' "$work/invalid.log"

run_case() {
    local stack_kib=$1
    local stack_bytes=$((stack_kib * 1024))
    local out_log="$work/compat-${stack_kib}.log"
    local stack_log="$work/stack-${stack_kib}.log"
    rm -f -- "$out_log" "$stack_log"

    LD_PRELOAD="$work/libstack_clamp.so${LD_PRELOAD:+:$LD_PRELOAD}" \
    OPENFOOD_TEST_WORKER_STACK_BYTES="$stack_bytes" \
    OPENFOOD_TEST_STACK_LOG="$stack_log" \
    OPENFOOD_COMPAT_PROFILE=release \
    SWIFTC="$swiftc" \
        bash scripts/test/compatibility.sh swift > "$out_log" 2>&1 || {
            cat "$out_log" >&2
            exit 1
        }

    if ! grep -Fxq 'PASS Swift compatibility runner' "$out_log"; then
        printf 'Missing PASS marker in %s:\n' "$out_log" >&2
        cat "$out_log" >&2
        exit 1
    fi
    python3 - "$stack_log" "$stack_bytes" <<'PY'
from pathlib import Path
import sys

log_path = Path(sys.argv[1])
limit = int(sys.argv[2])
lines = [line.strip() for line in log_path.read_text(encoding="utf-8").splitlines() if line.strip()]
if not lines:
    raise SystemExit("Expected at least one constrained worker thread to be logged")
for line in lines:
    parts = dict(item.split("=", 1) for item in line.split())
    req = int(parts["requested_limit"])
    actual = int(parts["actual_stack_bytes"])
    if req <= 0 or req > limit:
        raise SystemExit(f"Worker thread requested_limit={req} exceeded cap {limit}")
    if actual <= 0 or actual > limit:
        raise SystemExit(f"Worker thread actual_stack_bytes={actual} exceeded cap {limit}")
print(f"Verified {len(lines)} Swift/Rust worker threads with stack <= {limit} bytes.")
PY
}

run_case 512
run_case 256

printf '%s\n' 'Swift compatibility constrained worker-thread stack regression passed (512 KiB and 256 KiB).'
