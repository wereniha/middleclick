// MTBridge.h
// Thin C wrapper around the private MultitouchSupport.framework.
//
// Why C: the framework has no headers and no .tbd stub in the SDK, so it is
// loaded at runtime with dlopen/dlsym. Doing that in C keeps the
// reverse-engineered struct layout in one place and lets us check its size at
// compile time.

#ifndef MTBRIDGE_H
#define MTBRIDGE_H

#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

/// One finger contact, simplified for Swift.
typedef struct {
    int32_t identifier;   ///< stable id of the contact while it stays on the surface
    int32_t stage;        ///< raw MultitouchSupport path stage (3 make touch, 4 touching, 5 break touch...)
    float x;              ///< normalized 0..1, left -> right
    float y;              ///< normalized 0..1, bottom -> top
} MTBTouch;

/// Called on a MultitouchSupport thread for every frame of every device.
/// `touches` contains every contact the driver reports for the frame (the
/// same count MiddleClick uses). count == 0 means all fingers lifted.
typedef void (*MTBFrameCallback)(uintptr_t deviceID,
                                 const MTBTouch *touches,
                                 int32_t count,
                                 float surfaceWidthMM,
                                 float surfaceHeightMM);

/// Loads the framework and resolves symbols. Returns true on success.
bool MTBLoad(void);

/// Human readable reason if MTBLoad()/MTBStart() failed.
const char *MTBLastError(void);

/// Enumerates all multitouch devices (built-in trackpad, Magic Trackpad),
/// registers the callback and starts them. Returns number of started devices.
/// Calling it again first stops the previously started devices.
/// Must be called on the main thread.
int32_t MTBStart(MTBFrameCallback callback);

/// Unregisters the callback and stops all devices. Main thread.
void MTBStop(void);

/// Writes a one-line description of device `index` (size in mm) into buf.
void MTBDeviceInfo(int32_t index, char *buf, int32_t bufSize);

/// Calls `handler` on the main run loop whenever an AppleMultitouchDevice
/// appears in IOKit (Magic Trackpad connected, trackpad re-enumerated after
/// sleep). Returns false if the notification could not be installed.
bool MTBObserveDeviceArrival(void (*handler)(void));

#ifdef __cplusplus
}
#endif

#endif
