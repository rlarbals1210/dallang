// Part of Dallang (MIT), not of the original mediaremote-adapter.
//
// The adapter runs inside /usr/bin/perl. If Dallang crashes or is killed,
// nothing would tell that helper to stop, so it watches its parent.

#include <dispatch/dispatch.h>
#include <stdlib.h>
#include <unistd.h>

static void parent_gone(void *context) {
    (void)context;
    _exit(0);
}

__attribute__((constructor)) static void watch_parent(void) {
    if (getenv("DALLANG_WATCH_PARENT") == NULL)
        return;
    pid_t parent = getppid();
    dispatch_source_t source = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_PROC, (uintptr_t)parent, DISPATCH_PROC_EXIT,
        dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    if (source == NULL)
        return;
    dispatch_source_set_event_handler_f(source, parent_gone);
    dispatch_resume(source);
    // Gone before the watch started: launchd is the parent now.
    if (getppid() != parent)
        _exit(0);
}
