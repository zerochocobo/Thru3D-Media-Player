#pragma once
#include "gdextension_interface.h"

// Android shares the player's OpenXR extension. Host tests and desktop builds
// use the standalone entry point in gd_binding.cpp.
namespace thru::gs {
void register_model(GDExtensionInterfaceGetProcAddress get, GDExtensionClassLibraryPtr library);
void unregister_model();
}
