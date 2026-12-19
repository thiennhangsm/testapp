#ifndef DeviceAfcFFI_h
#define DeviceAfcFFI_h

#include <stddef.h>
#include <stdint.h>

/* Declarations duplicated in Minimuxer/minimuxer.h — include one header only (via VToolBridging.h). */

#ifdef __cplusplus
extern "C" {
#endif

/// Stable C ABI for VBTool-style idevice AFC (port from `ffi/src/afc.rs`).
/// Link a static lib into the main app; `DeviceAfcBridge` resolves these at runtime.

int32_t vtool_device_afc_session_begin(void);
void vtool_device_afc_session_end(void);
int32_t vtool_device_afc_write_file(const char *path, const uint8_t *bytes, uint32_t len);
int32_t vtool_device_afc_remove_path(const char *path);

#ifdef __cplusplus
}
#endif

#endif /* DeviceAfcFFI_h */