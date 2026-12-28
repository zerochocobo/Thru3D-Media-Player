// Large photos row by row, for pictures no headset can hold decoded (16384x8192 is 512 MB).
// PngRows reads a PNG once from top to bottom: Android's region decoder starts every region of one from the
// first byte, so the last of 14x7 tiles costs as much as the whole picture. Shrinker reduces rows to any
// smaller size and FisheyeMap turns the lens circles of a photo into equirect eyes, both holding only the
// rows they need. No Android or Godot here: tests/native/photo_rows_test.cpp runs it as it is.
#pragma once
#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>
namespace thru::image {

class PngRows {
public:
    // Null for anything that is not a plain PNG: palettes, interlacing, colour keys, fewer than eight bits
    // and colours other than sRGB stay with Android's decoder.
    static std::unique_ptr<PngRows> open(const std::string& path);
    ~PngRows();
    int width() const;
    int height() const;
    bool alpha() const;
    // The embedded colour profile, for the caller to judge; empty when there is none.
    const std::vector<uint8_t>& profile() const;
    // The next `rows` rows as RGBA8 with straight alpha. False when the file is damaged or has no more.
    bool read(uint8_t* rgba, size_t stride, int rows);
private:
    struct State;
    explicit PngRows(std::unique_ptr<State> state);
    std::unique_ptr<State> state_;
};

// The average of the source pixels each smaller pixel covers.
class Shrinker {
public:
    Shrinker(int source_width, int source_height, int width, int height, bool alpha);
    // Takes the next rows and writes every row that became complete, tightly packed; their number.
    int feed(const uint8_t* rgba, size_t stride, int rows, uint8_t* out, size_t out_size);
private:
    struct Tap { int from, count, first; };
    void across(const uint8_t* rgba);
    const int sw_, sh_, w_, h_;
    const bool alpha_;
    std::vector<Tap> taps_;
    std::vector<uint16_t> weights_, row_;
    std::vector<uint32_t> sum_;
    int source_ = 0, made_ = 0;
};

// Eyes side by side (`across` 2) or above each other (`down` 2), each an equidistant lens circle centred in
// its half. Output keeps that packing: every eye `width` x `height`, equirect, `fov` degrees across and at
// most 180 high (video_layer.gd fisheye_span, the same lens as shaders/video_coordinates.gdshaderinc).
class FisheyeMap {
public:
    FisheyeMap(int source_width, int source_height, int across, int down, float fov, int width, int height);
    // Source rows that must have been fed before output rows up to `row` (exclusive) can be made.
    int need(int row) const;
    // Rows to keep room for when rows are made `step` at a time and fed at most `chunk` at a time.
    int window(int step, int chunk) const;
    void hold(int rows);
    bool feed(const uint8_t* rgba, size_t stride, int rows);
    // Output rows [row, row + rows) of the joint picture, all eyes across.
    bool make(int row, int rows, uint8_t* out, size_t stride, int threads);
    int fed() const { return fed_; }
private:
    void line(int row, uint8_t* out) const;
    const int sw_, sh_, across_, down_, eye_w_, eye_h_, w_, h_;
    float scale_ = 0; // source pixels for one radian
    std::vector<float> sine_, cosine_;   // of every column's longitude
    std::vector<int> low_, high_;        // source rows [low, high) output rows from here on / up to here use
    std::vector<uint8_t> ring_;
    int held_ = 0, fed_ = 0;
};
}
