#pragma once
#include <cstdint>
#include <string>

namespace quest {
/** The latched SurfaceTexture picture [page], dot for dot into the sRGB swapchain image [target], its top row
 * first; [transform] is the SurfaceTexture's own. On Godot's render thread; the GL state touched is restored. */
bool copy_browser_page(uint32_t page, uint32_t target, int width, int height, const float* transform);
void browser_copy_warning(const std::string& text);
}
