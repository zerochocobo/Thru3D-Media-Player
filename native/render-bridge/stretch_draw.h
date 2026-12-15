#pragma once
#include <cstdlib>
#include <cstring>
#include "../xr-layer/draw_strips.h"

enum class StretchPath { Unset, EyeBuffer, Pair, Pair650 };

inline StretchPath stretch_path(const char* renderer, bool allow650, char force_native) {
    if (force_native == '0') return StretchPath::EyeBuffer;
    const char* digits = renderer ? std::strpbrk(renderer, "0123456789") : nullptr;
    const int adreno = digits && std::strstr(renderer, "Adreno") ? std::atoi(digits) : 0;
    if (adreno == 650 && allow650) return StretchPath::Pair650;
    return adreno >= 700 || force_native == '1' ? StretchPath::Pair : StretchPath::EyeBuffer;
}

inline int draw_stretch_pair(StretchPath path, int eye_width, int height) {
    // The PICO/QUEST CPU path on 650 draws both eyes at once (5120x1440 by default for 4K).
    // Keep 1080p's single draw. Above that, split the work without changing either eye's samples.
    if (path != StretchPath::Pair650 || eye_width * height <= 1920 * 1080) {
        glDrawArrays(GL_TRIANGLES, 0, 3);
        return 1;
    }
    GLint box[4];
    glGetIntegerv(GL_SCISSOR_BOX, box);
    const int strips = draw_strips(eye_width * 2, height, 2);
    glScissor(box[0], box[1], box[2], box[3]); // Bridge State handles the enable bit only.
    return strips;
}
