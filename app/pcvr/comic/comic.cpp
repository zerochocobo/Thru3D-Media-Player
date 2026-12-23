// Windows transport for native/narration/comic_ocr.cpp. One page per request:
// width, height and whether the reader is still on another page, then RGB rows. The answer is a length and the headset's JSON.
// Three zeros instead give up every page sent so far. They have no answer of their own; each page keeps its one.
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <condition_variable>
#include <cstdint>
#include <cstring>
#include <deque>
#include <filesystem>
#include <mutex>
#include <thread>
#include <vector>
#include "../inference/pipe.h"
#include "comic_ocr.h"

namespace {
struct Page { uint32_t size[3]; std::vector<uint8_t> rgb; int64_t token; };
// Kept outside main. The receiving thread may still wait for the pipe when a missing model ends the program.
std::mutex lock;
std::condition_variable arrived;
std::deque<Page> pages;
int64_t engine = 0, taken = 0, given_up = 0;
bool ended = false;
int code = 0;

// A page turned over while it is being read is not worth finishing. All pages received so far go.
void give_up() {
    given_up = taken;
    if (engine) comic_cancel(engine, 0);
}

void receive(HANDLE in) {
    int wrong = 0;
    Page page{};
    while (transfer(in, page.size, sizeof(page.size), false)) {
        auto [width, height, ahead] = page.size;
        if (!width && !height && !ahead) {
            std::lock_guard<std::mutex> hold(lock);
            give_up();
            continue;
        }
        wrong = 4;
        if (width < 16 || height < 16 || width > 1600 || height > 1600) break;
        page.rgb.resize(size_t(width) * height * 3);
        if (!transfer(in, page.rgb.data(), DWORD(page.rgb.size()), false)) break;
        wrong = 0;
        std::lock_guard<std::mutex> hold(lock);
        page.token = ++taken;
        pages.push_back(std::move(page));
        page = {};
        arrived.notify_one();
    }
    std::lock_guard<std::mutex> hold(lock);
    code = wrong;
    ended = true;
    give_up();
    arrived.notify_one();
}
}

int main() {
    wchar_t file[32768];
    DWORD n = GetModuleFileNameW(nullptr, file, 32768);
    if (!n || n >= 32768) return 2;
    auto dir = std::filesystem::path(file).parent_path();
    // The engine takes a narrow model folder. Working beside the models keeps any install folder usable.
    if (!SetCurrentDirectoryW(dir.c_str())) return 2;
    if (!LoadLibraryExW((dir / L"pcvr-ort.dll").c_str(), nullptr, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32))
        return 3;
    HANDLE in = GetStdHandle(STD_INPUT_HANDLE), out;
    if (!DuplicateHandle(GetCurrentProcess(), GetStdHandle(STD_OUTPUT_HANDLE), GetCurrentProcess(), &out, 0, FALSE, DUPLICATE_SAME_ACCESS))
        return 3;
    FILE* sink = nullptr;
    freopen_s(&sink, "NUL", "w", stdout);
    // The pipe is emptied while the models load and while a page is read.
    std::thread(receive, in).detach();
    int64_t loaded = comic_create(".");
    if (!loaded) return 5;
    std::unique_lock<std::mutex> hold(lock);
    engine = loaded;
    while (true) {
        arrived.wait(hold, [] { return ended || !pages.empty(); });
        if (ended) break;
        Page page = std::move(pages.front());
        pages.pop_front();
        bool wanted = page.token > given_up;
        if (wanted) comic_cancel(engine, page.token);
        hold.unlock();
        const char* text = nullptr;
        if (wanted) {
            // Pages read before the viewer gets there leave the processor to the headset.
            SetPriorityClass(GetCurrentProcess(), page.size[2] ? BELOW_NORMAL_PRIORITY_CLASS : NORMAL_PRIORITY_CLASS);
            text = comic_analyze(engine, page.rgb.data(), int(page.size[0]), int(page.size[1]), page.token);
        }
        const char* answer = text ? text : R"({"state":"error","error":"cancelled"})";
        uint32_t length = uint32_t(std::strlen(answer));
        bool sent = transfer(out, &length, sizeof(length), true) && transfer(out, const_cast<char*>(answer), length, true);
        if (text) comic_free(text);
        if (!sent) return 4;
        hold.lock();
    }
    int result = code;
    engine = 0;
    hold.unlock();
    comic_destroy(loaded);
    return result;
}
