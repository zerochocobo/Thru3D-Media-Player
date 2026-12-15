#pragma once

// Include after GLES. Shorter submissions give the runtime compositor a chance to run between
// strips. PICO 4 showed black lines across the whole view during a single 4K denoise draw or
// 1080p -> 4K enlargement (2026-12-06). Weight by pass cost: sharpen 1, denoise/stretch 2, EASU 3.
constexpr double kStripPixels = 1024.0 * 1024.0;
constexpr int kMostStrips = 32;
inline int strip_count(double width, double height, int weight) {
    const double pixels = width * height * weight;
    if (!(pixels > kStripPixels)) return 1;
    const int strips = static_cast<int>((pixels + kStripPixels - 1.0) / kStripPixels);
    return strips > kMostStrips ? kMostStrips : strips;
}

// A full-viewport triangle. Leave the viewport and fragment coordinates intact. The caller
// enters with scissoring off, restores the box afterwards and submits the final draw.
inline int draw_strips(int width, int height, int weight) {
    const int strips = strip_count(width, height, weight);
    if (strips <= 1) { glDrawArrays(GL_TRIANGLES, 0, 3); return 1; }
    glEnable(GL_SCISSOR_TEST);
    for (int index = 0; index < strips; ++index) {
        const int y0 = height * index / strips, y1 = height * (index + 1) / strips;
        glScissor(0, y0, width, y1 - y0);
        glDrawArrays(GL_TRIANGLES, 0, 3);
        if (index + 1 < strips) glFlush();
    }
    glDisable(GL_SCISSOR_TEST);
    return strips;
}
