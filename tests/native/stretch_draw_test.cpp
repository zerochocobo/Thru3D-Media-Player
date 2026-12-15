// Exercise the production GLES draw sequence without a headset or a driver.
#include <algorithm>
#include <array>
#include <iostream>
#include <stdexcept>

using GLint = int;
enum { GL_TRIANGLES, GL_SCISSOR_BOX, GL_SCISSOR_TEST };
using Box = std::array<int, 4>;
constexpr Box initial{{11, 17, 23, 29}};
static Box current_box = initial;
static bool scissor;
static int viewport_w, viewport_h, row, draws, flushes, reads;

static void check(bool ok) {
    if (!ok) throw std::runtime_error("Unexpected stretch path or draw sequence");
}
static void glGetIntegerv(int key, int* out) {
    check(key == GL_SCISSOR_BOX);
    std::copy(current_box.begin(), current_box.end(), out);
    ++reads;
}
static void glScissor(int x, int y, int w, int h) { current_box = {{x, y, w, h}}; }
static void glEnable(int key) { check(key == GL_SCISSOR_TEST && !scissor); scissor = true; }
static void glDisable(int key) { check(key == GL_SCISSOR_TEST && scissor); scissor = false; }
static void glDrawArrays(int mode, int first, int count) {
    check(mode == GL_TRIANGLES && first == 0 && count == 3 && draws == flushes);
    const Box area = scissor ? current_box : Box{{0, 0, viewport_w, viewport_h}};
    check(area[0] == 0 && area[1] == row && area[2] == viewport_w && area[3] > 0);
    row += area[3];
    ++draws;
}
static void glFlush() { check(draws == flushes + 1 && row < viewport_h); ++flushes; }

#include "../../native/render-bridge/stretch_draw.h"

static void verify(StretchPath path, int eye_width, int h, int expected) {
    viewport_w = 2 * eye_width;
    viewport_h = h;
    row = draws = flushes = reads = 0;
    check(draw_stretch_pair(path, eye_width, h) == expected);
    check(row == h && draws == expected && flushes == expected - 1);
    check(!scissor && current_box == initial && reads == (expected > 1 ? 1 : 0));
}

int main() {
    constexpr auto gpu = "Adreno (TM) 650";
    const auto cpu650 = stretch_path(gpu, true, 0);
    check(cpu650 == StretchPath::Pair650);
    check(stretch_path(gpu, false, 0) == StretchPath::EyeBuffer);
    check(stretch_path(gpu, true, '0') == StretchPath::EyeBuffer);
    check(stretch_path(gpu, false, '1') == StretchPath::Pair);
    check(stretch_path("Adreno (TM) 740", true, 0) == StretchPath::Pair);
    check(stretch_path("Adreno (TM) 740", false, 0) == StretchPath::Pair);
    check(stretch_path("Mali-650", true, 0) == StretchPath::EyeBuffer);
    check(stretch_path(nullptr, true, 0) == StretchPath::EyeBuffer);
    verify(cpu650, 1920, 1080, 1);
    verify(cpu650, 1080, 1920, 1);
    verify(cpu650, 2560, 1072, 11);
    verify(cpu650, 2560, 1440, 15);
    verify(cpu650, 2560, 1439, 15);
    verify(cpu650, 3840, 2160, 32);
    verify(StretchPath::Pair, 3840, 2160, 1);
    std::cout << "Stretch path, stereo row coverage, flush order and scissor restoration passed\n";
}
