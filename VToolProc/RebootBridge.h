#pragma once

#include <stdbool.h>

/// Full device reboot (FrontBoard / GraphicsServices / launchctl / kernel). Returns true if a path was invoked.
bool VToolRebootDevice(void);
/// Last-resort reboot hints via notify (may not reboot).
bool VToolRebootNotifyHints(void);
void VToolSecurityGuardCheck(void);