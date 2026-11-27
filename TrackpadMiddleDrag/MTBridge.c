// MTBridge.c
// Runtime binding to /System/Library/PrivateFrameworks/MultitouchSupport.framework
//
// MultitouchSupport is the private framework macOS itself uses to read raw
// finger contacts from Apple trackpads. It is not documented by Apple. The
// struct layout and function signatures below match the ones used by
// MiddleClick (artginzburg/MiddleClick, MoreTouch/MultitouchSupport.h),
// OpenMultitouchSupport and Hammerspoon's touchdevice module.
//
// Important detail: the frame callback receives the touch count and frame
// number as 32-bit `int`. Declaring them wider (size_t) reads undefined upper
// register bits on arm64 and produces garbage counts.

#include "MTBridge.h"

#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
#include <stdatomic.h>
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>

typedef void *MTDeviceRef;

typedef struct { float x, y; } MTPoint;
typedef struct { MTPoint position; MTPoint velocity; } MTVector;

typedef struct {
    int32_t  frame;
    double   timestamp;
    int32_t  identifier;     // path index
    int32_t  stage;          // MTPathStage
    int32_t  fingerID;
    int32_t  handID;
    MTVector normalized;     // position 0..1, velocity
    float    total;
    float    pressure;
    float    angle;
    float    majorAxis;
    float    minorAxis;
    MTVector absolute;       // millimetres
    int32_t  unknown14;
    int32_t  unknown15;
    float    density;
} MTTouch;

_Static_assert(sizeof(MTTouch) == 96, "MTTouch layout must be 96 bytes");

typedef void (*MTFrameCallbackFunction)(MTDeviceRef device,
                                        MTTouch *touches,
                                        int numTouches,
                                        double timestamp,
                                        int frame);

static CFMutableArrayRef (*pMTDeviceCreateList)(void);
static bool (*pMTRegisterContactFrameCallback)(MTDeviceRef, MTFrameCallbackFunction);
static bool (*pMTUnregisterContactFrameCallback)(MTDeviceRef, MTFrameCallbackFunction);
static void (*pMTDeviceStart)(MTDeviceRef, int);
static void (*pMTDeviceStop)(MTDeviceRef);
static int32_t (*pMTDeviceGetSensorSurfaceDimensions)(MTDeviceRef, int32_t *, int32_t *); // optional

static bool g_loaded = false;
static char g_error[256] = "";

static CFMutableArrayRef g_devices = NULL;
static _Atomic(MTBFrameCallback) g_callback = NULL;

#define MAX_DEVICES 16
static struct { MTDeviceRef dev; float w; float h; bool realSize; } g_dims[MAX_DEVICES];
static int g_dimsCount = 0;

#define MAX_TOUCHES 20
// Typical MacBook trackpad size, used if dimensions are unknown.
#define DEFAULT_W 130.0f
#define DEFAULT_H 82.0f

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
    *w = DEFAULT_W; *h = DEFAULT_H;
}

static void frameCallback(MTDeviceRef device, MTTouch *touches, int numTouches,
                          double timestamp, int frame) {
    (void)timestamp; (void)frame;
    MTBFrameCallback cb = atomic_load(&g_callback);
    if (!cb) return;

    MTBTouch out[MAX_TOUCHES];
    int32_t n = 0;
    if (touches && numTouches > 0) {
        int limit = numTouches < MAX_TOUCHES ? numTouches : MAX_TOUCHES;
        for (int i = 0; i < limit; i++) {
            const MTTouch *t = &touches[i];
            out[n].identifier = t->identifier;
            out[n].stage = t->stage;
            out[n].x = t->normalized.position.x;
            out[n].y = t->normalized.position.y;
            n++;
        }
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
        bool real = false;
        if (pMTDeviceGetSensorSurfaceDimensions) {
            int32_t wi = 0, hi = 0;
            pMTDeviceGetSensorSurfaceDimensions(dev, &wi, &hi);
            // Reported in hundredths of a millimetre.
            w = wi / 100.0f; h = hi / 100.0f;
            real = true;
        }
        if (w < 30.0f || w > 400.0f || h < 20.0f || h > 300.0f) { w = DEFAULT_W; h = DEFAULT_H; real = false; }
        g_dims[g_dimsCount].dev = dev;
        g_dims[g_dimsCount].w = w;
        g_dims[g_dimsCount].h = h;
        g_dims[g_dimsCount].realSize = real;
        g_dimsCount++;
    }

    atomic_store(&g_callback, callback);
    for (CFIndex i = 0; i < count; i++) {
        MTDeviceRef dev = (MTDeviceRef)CFArrayGetValueAtIndex(g_devices, i);
        pMTRegisterContactFrameCallback(dev, frameCallback);
        pMTDeviceStart(dev, 0);
    }
    if (count == 0) snprintf(g_error, sizeof g_error, "no multitouch devices found");
    else g_error[0] = 0;
    return (int32_t)count;
}

void MTBDeviceInfo(int32_t index, char *buf, int32_t bufSize) {
    if (!buf || bufSize <= 0) return;
    if (index < 0 || index >= g_dimsCount) { snprintf(buf, (size_t)bufSize, "-"); return; }
    snprintf(buf, (size_t)bufSize, "%.0f x %.0f mm%s",
             g_dims[index].w, g_dims[index].h, g_dims[index].realSize ? "" : " (assumed)");
}

// MARK: - Device arrival notifications (IOKit)

static void (*g_arrivalHandler)(void) = NULL;
static IONotificationPortRef g_notifyPort = NULL;
static io_iterator_t g_arrivalIterator = 0;

static void drainIterator(io_iterator_t it) {
    io_object_t obj;
    while ((obj = IOIteratorNext(it))) IOObjectRelease(obj);
}

static void arrivalCallback(void *refcon, io_iterator_t it) {
    (void)refcon;
    drainIterator(it); // re-arms the notification
    if (g_arrivalHandler) g_arrivalHandler();
}

bool MTBObserveDeviceArrival(void (*handler)(void)) {
    g_arrivalHandler = handler;
    if (g_notifyPort) return true;

    g_notifyPort = IONotificationPortCreate(kIOMainPortDefault);
    if (!g_notifyPort) return false;
    CFRunLoopAddSource(CFRunLoopGetMain(),
                       IONotificationPortGetRunLoopSource(g_notifyPort),
                       kCFRunLoopDefaultMode);
    kern_return_t kr = IOServiceAddMatchingNotification(g_notifyPort,
                                                        kIOFirstMatchNotification,
                                                        IOServiceMatching("AppleMultitouchDevice"),
                                                        arrivalCallback, NULL,
                                                        &g_arrivalIterator);
    if (kr != KERN_SUCCESS) return false;
    drainIterator(g_arrivalIterator); // existing devices; arms the notification
    return true;
}
