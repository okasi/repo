#include <dispatch/dispatch.h>
// Waits that long. iOS stretches a daemon's usleep, 2 ms into up to 66, as it does every wait that isn't a strict timer.
static inline void OKPause(double seconds) {
    if (seconds <= 0) return;
    dispatch_semaphore_t over = dispatch_semaphore_create(0);
    dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, DISPATCH_TIMER_STRICT, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0));
    dispatch_source_set_event_handler(t, ^{ dispatch_semaphore_signal(over); });
    dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), DISPATCH_TIME_FOREVER, 0);
    dispatch_resume(t);
    dispatch_semaphore_wait(over, DISPATCH_TIME_FOREVER);
    dispatch_source_cancel(t);
}
