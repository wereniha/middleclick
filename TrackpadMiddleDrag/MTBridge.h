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
    int32_t identifier;   ///< stable id of the finger while it stays on the surface
    int32_t state;        ///< raw MultitouchSupport state (4 = touching)
    float x;              ///< normalized 0..1, left -> right
    float y;              ///< normalized 0..1, bottom -> top
} MTBTouch;

/// Called on a MultitouchSupport thread for every frame of every device.
/// `touches` contains only contacts that are physically on the surface
/// (states MakeTouch and Touching). count may be 0 (all fingers lifted).
typedef void (*MTBFrameCallback)(uintptr_t deviceID,
                                 const MTBTouch *touches,
                                 int32_t count,
                                 float surfaceWidthMM,
                                 float surfaceHeightMM);

/// Loads the framework and resolves symbols. Returns true on success.
bool MTBLoad(void);

/// Human readable reason if MTBLoad() failed.
const char *MTBLastError(void);

/// Enumerates all multitouch devices (built-in trackpad, Magic Trackpad),
/// registers the callback and starts them. Returns number of started devices.
/// Calling it again first stops the previously started devices.
int32_t MTBStart(MTBFrameCallback callback);

/// Unregisters the callback and stops all devices.
void MTBStop(void);

#ifdef __cplusplus
}
#endif

#endif
