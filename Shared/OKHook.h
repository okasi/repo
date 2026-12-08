// Hook a group only when every method it touches exists with the expected
// type encoding, so a changed iOS version disables that feature instead of
// crashing the process. `types` is the return type followed by the argument
// types (no self/_cmd), e.g. "v@" for -(void)foo:(id)x; NULL skips the check.
#pragma once
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <os/log.h>
#include <string.h>

static inline BOOL OKHasMethod(os_log_t log, NSString *cls, SEL sel, BOOL meta, const char *types) {
    Class c = NSClassFromString(cls);
    if (meta) c = object_getClass(c);
    Method m = c ? class_getInstanceMethod(c, sel) : NULL;
    if (!m) { os_log(log, "skip %{public}@ %{public}s: missing", cls, sel_getName(sel)); return NO; }
    if (!types) return YES;
    // Compare only the return and argument type characters, not the frame offsets.
    char ret[8] = {0};
    method_getReturnType(m, ret, sizeof(ret));
    if (ret[0] != types[0]) { os_log(log, "skip %{public}@ %{public}s: returns %{public}s", cls, sel_getName(sel), ret); return NO; }
    unsigned n = method_getNumberOfArguments(m);
    if (n != strlen(types) - 1 + 2) { os_log(log, "skip %{public}@ %{public}s: %u args", cls, sel_getName(sel), n); return NO; }
    for (unsigned i = 2; i < n; i++) {
        char a[8] = {0};
        method_getArgumentType(m, i, a, sizeof(a));
        char want = types[i - 1];
        if (a[0] != want && !(want == '@' && a[0] == '^')) { os_log(log, "skip %{public}@ %{public}s: arg %u is %{public}s", cls, sel_getName(sel), i, a); return NO; }
    }
    return YES;
}
