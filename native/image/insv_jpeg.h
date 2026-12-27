#pragma once
// An Insta360 .insp as the panorama it stands for: an ordinary JPEG, marked as one, for everything that shows pictures.
// Read a row at a time and written the same way; only the lens circles are whole in memory.
#include "../mpv/insv/insv_photo.h"
#include <cstdio>
#include <csetjmp>
#include <functional>
#include <memory>
#include <stdexcept>
#include <thread>
#include <jpeglib.h>

namespace thru::image {
struct InsvJpegError { jpeg_error_mgr base; jmp_buf back; };
inline jpeg_error_mgr* insv_jpeg_errors(InsvJpegError& to) {
    jpeg_std_error(&to.base);
    to.base.error_exit = [](j_common_ptr info) { longjmp(reinterpret_cast<InsvJpegError*>(info->err)->back, 1); };
    to.base.output_message = [](j_common_ptr) {};
    return &to.base;
}

struct InsvCircles { int width = 0, height = 0; std::vector<uint8_t> rgb, exif; };
/** Both circles, no smaller than `side` where the photo has that much and `memory` allows it. False for every other JPEG:
 * not twice as wide as high, or already a panorama. No C++ object is made between setjmp and a possible return to it. */
inline bool insv_circles(const uint8_t* data, size_t size, int side, uint64_t memory, InsvCircles& out) {
    jpeg_decompress_struct info{};
    InsvJpegError error{};
    info.err = insv_jpeg_errors(error);
    if (setjmp(error.back)) { jpeg_destroy_decompress(&info); return false; }
    jpeg_create_decompress(&info);
    jpeg_mem_src(&info, data, static_cast<unsigned long>(size));
    jpeg_save_markers(&info, JPEG_APP0 + 1, 0xffff);
    jpeg_read_header(&info, TRUE);
    bool wanted = info.image_width == info.image_height * 2 && info.image_height >= 512 && info.image_height <= 16384;
    for (auto* mark = info.marker_list; mark && wanted; mark = mark->next) {
        static const char kPano[] = "GPano:ProjectionType";
        if (std::search(mark->data, mark->data + mark->data_length, kPano, kPano + sizeof(kPano) - 1) != mark->data + mark->data_length) wanted = false;
        else if (out.exif.empty() && mark->data_length > 6 && !std::memcmp(mark->data, "Exif\0", 6)) out.exif.assign(mark->data, mark->data + mark->data_length);
    }
    if (wanted) {
        info.scale_denom = 8;
        for (info.scale_num = 1; info.scale_num < 8 && info.image_height * info.scale_num < static_cast<unsigned>(side) * 8; ++info.scale_num) {}
        auto bytes = [&] { return static_cast<uint64_t>(info.image_height) * info.scale_num / 8 * (info.image_height * info.scale_num / 8) * 6; };
        while (info.scale_num > 1 && bytes() > memory) --info.scale_num;
        wanted = bytes() <= memory;
    }
    if (wanted) {
        info.out_color_space = JCS_RGB;
        jpeg_start_decompress(&info);
        out.width = static_cast<int>(info.output_width); out.height = static_cast<int>(info.output_height);
        out.rgb.resize(static_cast<size_t>(out.width) * out.height * 3);
        while (info.output_scanline < info.output_height) {
            JSAMPROW row = &out.rgb[static_cast<size_t>(info.output_scanline) * out.width * 3];
            jpeg_read_scanlines(&info, &row, 1);
        }
        jpeg_finish_decompress(&info);
        wanted = std::abs(out.width - out.height * 2) <= 1; // rounded up apart when shrunk
    }
    jpeg_destroy_decompress(&info);
    return wanted;
}
/** Lens circles leave the corners of the picture and the four around its middle dark. */
inline bool insv_two_circles(const InsvCircles& from) {
    const int side = from.height, patch = std::max(4, side / 40);
    uint64_t sum = 0, count = 0;
    for (const int left : {0, side - patch, side, 2 * side - patch}) for (const int top : {0, side - patch})
        for (int y = top; y < top + patch; ++y) for (int x = left * 3; x < (left + patch) * 3; ++x) { sum += from.rgb[static_cast<size_t>(y) * from.width * 3 + x]; ++count; }
    return sum < count * 48;
}

/** `data`: the whole file. The panorama no wider than `edge`; empty when this is no such photo or its lenses cannot be read. */
inline std::vector<uint8_t> insv_panorama(const uint8_t* data, size_t size, int edge, uint64_t memory, const std::function<void()>& check) {
    quest::insv::Recording file;
    std::string why;
    auto read = [&](int64_t at, void* to, size_t bytes) {
        if (at < 0 || static_cast<uint64_t>(at) > size || bytes > size - static_cast<size_t>(at)) return false;
        std::memcpy(to, data + at, bytes);
        return true;
    };
    if (size < 1024 || edge < 256 || !quest::insv::parse(static_cast<int64_t>(size), read, &file, &why)) return {};
    InsvCircles circles;
    if (!insv_circles(data, size, edge / 2, memory / 2, circles) || !insv_two_circles(circles)) return {};
    if (check) check();
    const int wide = std::min(edge, circles.width) / 32 * 32, high = wide / 2;
    const quest::insv::PhotoStitcher stitcher(file, {circles.rgb.data(), static_cast<size_t>(circles.width) * 3, circles.height}, wide);
    if (check) check();

    struct Writer {
        jpeg_compress_struct info{};
        InsvJpegError error{};
        unsigned char* bytes = nullptr;
        unsigned long size = 0;
        ~Writer() { jpeg_destroy_compress(&info); std::free(bytes); }
        bool start(int width, int height, const std::vector<uint8_t>& exif) {
            static const char kXmp[] = "http://ns.adobe.com/xap/1.0/\0<x:xmpmeta xmlns:x=\"adobe:ns:meta/\"><rdf:RDF xmlns:rdf=\"http://www.w3.org/1999/02/22-rdf-syntax-ns#\">"
                "<rdf:Description xmlns:GPano=\"http://ns.google.com/photos/1.0/panorama/\" GPano:ProjectionType=\"equirectangular\"/></rdf:RDF></x:xmpmeta>";
            info.err = insv_jpeg_errors(error);
            if (setjmp(error.back)) return false;
            jpeg_create_compress(&info);
            jpeg_mem_dest(&info, &bytes, &size);
            info.image_width = static_cast<JDIMENSION>(width); info.image_height = static_cast<JDIMENSION>(height);
            info.input_components = 3; info.in_color_space = JCS_RGB;
            jpeg_set_defaults(&info);
            jpeg_set_quality(&info, 95, TRUE);
            info.comp_info[0].h_samp_factor = info.comp_info[0].v_samp_factor = 1;
            jpeg_start_compress(&info, TRUE);
            if (!exif.empty()) jpeg_write_marker(&info, JPEG_APP0 + 1, exif.data(), static_cast<unsigned>(exif.size()));
            jpeg_write_marker(&info, JPEG_APP0 + 1, reinterpret_cast<const JOCTET*>(kXmp), sizeof(kXmp) - 1);
            return true;
        }
        bool rows(uint8_t* from, int count) {
            if (setjmp(error.back)) return false;
            for (int y = 0; y < count; ++y) { JSAMPROW row = from + static_cast<size_t>(y) * info.image_width * 3; jpeg_write_scanlines(&info, &row, 1); }
            return true;
        }
        bool finish() { if (setjmp(error.back)) return false; jpeg_finish_compress(&info); return true; }
    };
    auto writer = std::make_unique<Writer>();
    if (!writer->start(wide, high, circles.exif)) throw std::runtime_error("PHOTO_DECODE_FAILED");
    // One band is drawn while the one before it is written.
    const int hands = std::clamp(static_cast<int>(std::thread::hardware_concurrency()) - 2, 2, 6), each = 32, band = hands * each;
    std::vector<uint8_t> drawing(static_cast<size_t>(band) * wide * 3), writing(drawing.size());
    int waiting = 0;
    for (int y = 0; y < high || waiting; y += band) {
        const int count = std::max(0, std::min(band, high - y));
        std::vector<std::thread> threads;
        for (int from = 0; from < count; from += each)
            threads.emplace_back([&, from] { stitcher.draw(y + from, y + std::min(from + each, count), &drawing[static_cast<size_t>(from) * wide * 3]); });
        const bool written = !waiting || writer->rows(writing.data(), waiting);
        for (auto& thread : threads) thread.join();
        if (!written) throw std::runtime_error("PHOTO_DECODE_FAILED");
        std::swap(drawing, writing);
        waiting = count;
        if (check) check();
    }
    if (!writer->finish()) throw std::runtime_error("PHOTO_DECODE_FAILED");
    return {writer->bytes, writer->bytes + writer->size};
}
}
