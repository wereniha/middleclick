// Smoke test: the private MultitouchSupport symbols we use still exist on this
// macOS version. CI machines have no trackpad, so 0 devices is expected there.
#include <stdio.h>
#include "../TrackpadMiddleDrag/MTBridge.h"

static void cb(uintptr_t d, const MTBTouch *t, int32_t n, float w, float h) {
    (void)d; (void)t; (void)n; (void)w; (void)h;
}

int main(void) {
    if (!MTBLoad()) {
        printf("MTBLoad failed: %s\n", MTBLastError());
        return 1;
    }
    printf("MultitouchSupport loaded, all required symbols resolved\n");
    int n = MTBStart(cb);
    printf("multitouch devices: %d %s\n", n, n ? "" : MTBLastError());
    MTBStop();
    return 0;
}
