// MTBridge.c
// Runtime binding to /System/Library/PrivateFrameworks/MultitouchSupport.framework
//
// MultitouchSupport is the private framework macOS itself uses to read raw
// finger contacts from Apple trackpads. It is not documented by Apple. The
// struct layout and function signatures below are the ones established by
// long-lived open-source projects (MiddleClick, OpenMultitouchSupport,
// Jitouch). They have been stable across macOS releases, including Apple
// Silicon, but Apple may change them at any time. The size check below and the
// range checks in Swift exist to fail loudly instead of producing garbage.

#include "MTBridge.h"

#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
#include <stdatomic.h>
#include <CoreFoundation/CoreFoundation.h>

typedef void *MTDeviceRef;

typedef struct { float x, y; } MTPoint;
typedef struct { MTPoint position; MTPoint velocity; } MTVector;

typedef struct {
    int32_t  frame;
    double   timestamp;
    int32_t  pathIndex;
    int32_t  state;
    int32_t  fingerID;
    int32_t  handID;
    MTVector normalized;     // position in 0..1, velocity
    float    zTotal;
    int32_t  field9;
    float    angle;
    float    majorAxis;
    float    minorAxis;
    MTVector absolute;       // millimetres
    int32_t  field14;
    int32_t  field15;
    float    zDensity;
} MTTouch;

_Static_assert(sizeof(MTTouch) == 96, "MTTouch layout must be 96 bytes");

enum {
    MTTouchStateMakeTouch = 3,
    MTTouchStateTouching  = 4,
};

typedef void (*MTFrameCallbackFunction)(MTDeviceRef device,
                                        MTTouch *touches,
                                        size_t numTouches,
                                        double timestamp,
                                        size_t frame);

static CFMutableArrayRef (*pMTDeviceCreateList)(void);
static void (*pMTRegisterContactFrameCallback)(MTDeviceRef, MTFrameCallbackFunction);
static void (*pMTUnregisterContactFrameCallback)(MTDeviceRef, MTFrameCallbackFunction);
static void (*pMTDeviceStart)(MTDeviceRef, int);
static void (*pMTDeviceStop)(MTDeviceRef);
static int32_t (*pMTDeviceGetSensorSurfaceDimensions)(MTDeviceRef, int32_t *, int32_t *); // optional

static bool g_loaded = false;
static char g_error[256] = "";

static CFMutableArrayRef g_devices = NULL;
static _Atomic(MTBFrameCallback) g_callback = NULL;

#define MAX_DEVICES 16
static struct { MTDeviceRef dev; float w; float h; } g_dims[MAX_DEVICES];
static int g_dimsCount = 0;

#define MAX_TOUCHES 20

const char *MTBLastError(void) { return g_error; }

bool MTBLoad(void) {
    if (g_loaded) return true;

    void *h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport",
                     RTLD_NOW | RTLD_LOCAL);
    if (!h) {
        snprintf(g_error, sizeof g_error, "dlopen failed: %s", dlerror());
        return false;
    }

#define LOAD(sym) do {                                                      \
        *(void **)(&p##sym) = dlsym(h, #sym);                               \
        if (!p##sym) {                                                      \
            snprintf(g_error, sizeof g_error, "missing symbol %s", #sym);   \
            return false;                                                   \
        }                                                                   \
    } while (0)

    LOAD(MTDeviceCreateList);
    LOAD(MTRegisterContactFrameCallback);
    LOAD(MTUnregisterContactFrameCallback);
    LOAD(MTDeviceStart);
    LOAD(MTDeviceStop);
#undef LOAD

    *(void **)(&pMTDeviceGetSensorSurfaceDimensions) = dlsym(h, "MTDeviceGetSensorSurfaceDimensions");

    g_loaded = true;
    g_error[0] = 0;
    return true;
}

static void lookupDims(MTDeviceRef dev, float *w, float *h) {
    for (int i = 0; i < g_dimsCount; i++) {
        if (g_dims[i].dev == dev) { *w = g_dims[i].w; *h = g_dims[i].h; return; }
    }
    // Typical MacBook trackpad size, used if dimensions are unknown.
    *w = 130.0f; *h = 82.0f;
}

static void frameCallback(MTDeviceRef device, MTTouch *touches, size_t numTouches,
                          double timestamp, size_t frame) {
    (void)timestamp; (void)frame;
    MTBFrameCallback cb = atomic_load(&g_callback);
    if (!cb) return;

    MTBTouch out[MAX_TOUCHES];
    int32_t n = 0;
    for (size_t i = 0; i < numTouches && n < MAX_TOUCHES; i++) {
        const MTTouch *t = &touches[i];
        if (t->state != MTTouchStateMakeTouch && t->state != MTTouchStateTouching) continue;
        out[n].identifier = t->pathIndex;
        out[n].state = t->state;
        out[n].x = t->normalized.position.x;
        out[n].y = t->normalized.position.y;
        n++;
    }

    float w, h;
    lookupDims(device, &w, &h);
    cb((uintptr_t)device, out, n, w, h);
}

void MTBStop(void) {
    atomic_store(&g_callback, NULL);
    if (!g_devices) return;
    CFIndex count = CFArrayGetCount(g_devices);
    for (CFIndex i = 0; i < count; i++) {
        MTDeviceRef dev = (MTDeviceRef)CFArrayGetValueAtIndex(g_devices, i);
        pMTUnregisterContactFrameCallback(dev, frameCallback);
        pMTDeviceStop(dev);
    }
    CFRelease(g_devices);
    g_devices = NULL;
    g_dimsCount = 0;
}

int32_t MTBStart(MTBFrameCallback callback) {
    if (!g_loaded && !MTBLoad()) return 0;
    MTBStop();

    g_devices = pMTDeviceCreateList();
    if (!g_devices) {
        snprintf(g_error, sizeof g_error, "MTDeviceCreateList returned NULL");
        return 0;
    }

    CFIndex count = CFArrayGetCount(g_devices);
    g_dimsCount = 0;
    for (CFIndex i = 0; i < count && g_dimsCount < MAX_DEVICES; i++) {
        MTDeviceRef dev = (MTDeviceRef)CFArrayGetValueAtIndex(g_devices, i);
        float w = 0, h = 0;
        if (pMTDeviceGetSensorSurfaceDimensions) {
            int32_t wi = 0, hi = 0;
            pMTDeviceGetSensorSurfaceDimensions(dev, &wi, &hi);
            // Reported in hundredths of a millimetre.
            w = wi / 100.0f; h = hi / 100.0f;
        }
        if (w < 30.0f || w > 400.0f || h < 20.0f || h > 300.0f) { w = 130.0f; h = 82.0f; }
        g_dims[g_dimsCount].dev = dev;
        g_dims[g_dimsCount].w = w;
        g_dims[g_dimsCount].h = h;
        g_dimsCount++;
    }

    atomic_store(&g_callback, callback);
    for (CFIndex i = 0; i < count; i++) {
        MTDeviceRef dev = (MTDeviceRef)CFArrayGetValueAtIndex(g_devices, i);
        pMTRegisterContactFrameCallback(dev, frameCallback);
        pMTDeviceStart(dev, 0);
    }
    if (count == 0) snprintf(g_error, sizeof g_error, "no multitouch devices found");
    return (int32_t)count;
}
