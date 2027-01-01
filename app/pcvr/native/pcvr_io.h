#pragma once
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <atomic>
#include <memory>
#include <mutex>
#include <vector>

class PcvrStorage : public godot::RefCounted {
    GDCLASS(PcvrStorage, godot::RefCounted);
    struct Fill;
    std::shared_ptr<Fill> fill;
    struct Capture;
    std::shared_ptr<Capture> capture;
    struct Canvas;
    std::shared_ptr<Canvas> canvas; // the capture thread's graphics device
    struct Page;
    std::shared_ptr<Page> page;
    struct Upload;
    std::shared_ptr<Upload> upload;
    struct Share;
    std::shared_ptr<Share> share; // the capture thread's way into another object's page
    bool sharing=false;
    struct Readback;
    std::shared_ptr<Readback> readback;
    struct Voice;
    std::shared_ptr<Voice> voice;
protected:
    static void _bind_methods();
public:
    godot::PackedByteArray browser_pixels(int64_t window,int64_t child,int w,int h,int64_t epoch);
    bool page_prepare(int w,int h);
    int page_stage(godot::PackedByteArray pixels,int w,int h);
    void page_drop(int slot);
    bool page_present(int64_t texture,int slot,int w,int h);
    bool page_join();
    void browser_share(const godot::Ref<PcvrStorage> &shown,bool now);
    bool page_show(int64_t texture,int64_t ticket,int w,int h);
    void page_collect();
    int page_held(); // textures shared with the browser
    godot::PackedByteArray page_pixels(int64_t texture,godot::Rect2i area);
    int photo_room();
    std::atomic<bool> upload_ended{false};
    bool photo_begin();
    void photo_stop();
    bool photo_fill(int64_t texture,int w,int h,int levels,godot::PackedByteArray data,int64_t from);
    bool read_begin(int64_t texture,godot::Rect2i area);
    godot::PackedByteArray read_take();
    godot::PackedFloat32Array match_eyes(godot::PackedByteArray pixels,int width,int height);
    godot::String recycle_file(godot::String path,godot::String expected);
    godot::String folder_stamp(godot::String path);
    godot::Dictionary folder_dates(godot::String path);
    godot::Dictionary folder_plan(godot::String path,godot::String expected,godot::String bin);
    godot::String delete_folder(godot::String path,godot::String expected,godot::String plan);
    godot::Array bitmap_file(godot::String path,int stream);
    godot::PackedByteArray style_bitmap(godot::PackedByteArray packed,int bytes,int color,int opacity);
    godot::Dictionary decode_photo(godot::PackedByteArray bytes);
    godot::Dictionary speaker(double requested_percent);
    godot::PackedByteArray limit_depth(godot::PackedByteArray raw, godot::Dictionary params);
    bool layered_pair(int64_t src, int64_t dest, godot::PackedByteArray raw, godot::Dictionary params);
    void release_pair();
    static void end_within(int ms);
    bool voice_open();
    godot::PackedByteArray voice_read();
    godot::PackedByteArray voice_opus(godot::PackedByteArray input,bool encode);
    godot::Dictionary power_status();
    static godot::String system_proxy(godot::String host);
    godot::PackedByteArray panorama(godot::String path, godot::Vector2i dimensions, godot::Rect2i area, int preview);
    godot::PackedByteArray protect(godot::PackedByteArray value, bool encrypt);
    int connect_share(godot::String root, godot::String user, godot::String password);
    godot::PackedStringArray shares(godot::String host);
    godot::PackedStringArray file_servers();
    godot::String file_stamp(godot::String path);
    godot::Dictionary read_identity(godot::String path);
    godot::String save_subtitle(godot::String path, godot::String stamp, godot::String language, godot::PackedByteArray data);
    godot::Dictionary add_subtitle(godot::String path, godot::String stamp, godot::String suffix, godot::PackedByteArray data);
    bool move_file(godot::String path, godot::String expected, godot::String directory, godot::String name);
    bool rename_file(godot::String path, godot::String expected, godot::String name);
    bool delete_share_file(godot::String path, godot::String expected);
    godot::Dictionary network_link();
    godot::Dictionary detect_encoding(godot::PackedByteArray sample);
    godot::Dictionary request(godot::String url, godot::String headers, godot::String method, godot::String body, godot::String proxy, int64_t limit);
};

class PcvrReader {
    struct Impl;
    std::unique_ptr<Impl> state;
    friend class PcvrStorage;
public:
    PcvrReader(godot::String url, godot::String headers, godot::String proxy);
    ~PcvrReader();
    int read(uint8_t *buffer, int count);
    int64_t seek(int64_t offset, int whence);
    // From another thread: end the request in flight, or every later one too.
    void interrupt(bool for_good);
    void resume();
    // A menu that is made while it is watched: it can wait, go on, and has no end of its own.
    bool live() const;
    bool waiting() const;
    void go_on();
    void settle(); // its headers were read
    int status() const; // of the last answer
    int fault() const; // WinHTTP's own error, or -1 for a web page in place of a film
    godot::String refusal() const;
    godot::String saying() const; // the drive's own words, percent-encoded
    bool cut() const; // closed without sending any of the film
};

// A file somewhere, read in any order from one worker: a disc's index files lie close together, so whole
// blocks are kept. close() may come from another thread.
class PcvrSource : public godot::RefCounted {
    GDCLASS(PcvrSource, godot::RefCounted);
    static constexpr int BLOCK = 512 * 1024, KEPT = 64;
    struct Block { int64_t at = -1; uint64_t used = 0; godot::PackedByteArray data; };
    std::unique_ptr<PcvrReader> reader;
    std::mutex gate; // of the two that close() touches
    bool closed = false;
    std::vector<Block> blocks;
    uint64_t turn = 0;
    int64_t length = 0;
    const Block *block(int64_t at);
protected:
    static void _bind_methods();
public:
    bool open(godot::String url, godot::String headers, godot::String proxy);
    int64_t size() const { return length; }
    godot::PackedByteArray read(int64_t offset, int64_t count); // empty: it could not be read
    godot::Dictionary failure() const;
    void close();
};
