#pragma once
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <memory>

class PcvrStorage : public godot::RefCounted {
    GDCLASS(PcvrStorage, godot::RefCounted);
    struct Fill;
    std::shared_ptr<Fill> fill;
    struct Capture;
    std::shared_ptr<Capture> capture;
    struct Page;
    std::shared_ptr<Page> page;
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
    godot::String recycle_file(godot::String path,godot::String expected);
    godot::Array bitmap_file(godot::String path);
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
    godot::PackedByteArray panorama(godot::String path, godot::Vector2i dimensions, godot::Rect2i area, int preview);
    godot::PackedByteArray protect(godot::PackedByteArray value, bool encrypt);
    int connect_share(godot::String root, godot::String user, godot::String password);
    godot::PackedStringArray shares(godot::String host);
    godot::PackedStringArray file_servers();
    godot::String file_stamp(godot::String path);
    godot::String save_subtitle(godot::String path, godot::String stamp, godot::String language, godot::PackedByteArray data);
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
    int status() const; // of the last answer
    int fault() const; // WinHTTP's own error, or -1 for a web page in place of a film
    godot::String refusal() const;
};
