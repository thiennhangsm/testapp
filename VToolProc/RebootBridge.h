#pragma once

#include <stdbool.h>

/// Full device reboot (FrontBoard / GraphicsServices / launchctl / kernel). Returns true if a path was invoked.
bool VToolRebootDevice(void);
void VToolSecurityGuardCheck(void);