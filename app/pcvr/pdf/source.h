// Reads a file or an http address in pieces, for helpers that open one document or one
// recording at a time. Nothing is written to disk, and neither the address nor its headers
// are ever printed.
#pragma once
#include <windows.h>
#include <winhttp.h>
#include <shlwapi.h>
#include <algorithm>
#include <atomic>
#include <cstdint>
#include <list>
#include <map>
#include <mutex>
#include <string>
#include <vector>
using std::wstring;

struct Failure { const wchar_t *code; };

struct Source {
    int64_t size = 0;
    std::atomic<bool> failed{false};
    virtual ~Source() = default;
    virtual bool read(int64_t at, uint8_t *to, uint32_t count) = 0;
    virtual void rest() {} // Between pages no connection is kept waiting.
};

struct Disk : Source {
    HANDLE file = INVALID_HANDLE_VALUE;
    explicit Disk(wstring path) {
        std::replace(path.begin(), path.end(), L'/', L'\\');
        // Long folder names, on a drive and on a share.
        if (path.rfind(L"\\\\?\\", 0) == 0 || path.rfind(L"\\\\.\\", 0) == 0) throw Failure{L"PDF_UNAVAILABLE"};
        path = path.rfind(L"\\\\", 0) == 0 ? L"\\\\?\\UNC\\" + path.substr(2) : L"\\\\?\\" + path;
        file = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                           nullptr, OPEN_EXISTING, FILE_FLAG_RANDOM_ACCESS, nullptr);
        LARGE_INTEGER length{};
        if (file == INVALID_HANDLE_VALUE || GetFileType(file) != FILE_TYPE_DISK || !GetFileSizeEx(file, &length)) {
            if (file != INVALID_HANDLE_VALUE) CloseHandle(file);
            throw Failure{L"PDF_UNAVAILABLE"};
        }
        size = length.QuadPart;
    }
    ~Disk() override { CloseHandle(file); }
    bool read(int64_t at, uint8_t *to, uint32_t count) override {
        while (count) {
            OVERLAPPED place{};
            place.Offset = DWORD(at);
            place.OffsetHigh = DWORD(at >> 32);
            DWORD got = 0;
            if (!ReadFile(file, to, count, &got, &place) || !got) { failed = true; return false; }
            at += got; to += got; count -= got;
        }
        return true;
    }
};

struct Handle {
    HINTERNET ptr = nullptr;
    Handle(HINTERNET value = nullptr) : ptr(value) {}
    Handle(const Handle &) = delete;
    ~Handle() { if (ptr) WinHttpCloseHandle(ptr); }
};

// Windows reads a little at every page when it opens a document, then only what a page needs.
// One request runs on through short gaps. A new one is made where waiting for it costs less
// than reading what lies between, from the times this server has shown.
struct Web : Source {
    static constexpr int64_t BLOCK = 64 * 1024;
    static constexpr size_t HELD = 768;             // 48 MB of the document at most.
    static constexpr int64_t WHOLE = 128 * 1048576; // A server without ranges sends a small file whole.
    struct Block { std::vector<uint8_t> data; std::list<int64_t>::iterator place; };
    wstring url, headers;
    Handle session, connection, reply;
    std::map<int64_t, Block> blocks;
    std::list<int64_t> order;
    std::vector<uint8_t> whole;
    std::mutex guard;
    int64_t live = 0, until = 0;    // The next block of the open request, and the one after its last.
    int64_t span = 0;
    double wait = 0.05, rate = 4e6; // Seconds before an answer, bytes each second after it.
    double told = 0;
    void (*progress)(int64_t, int64_t) = nullptr; // Only while the document opens.

    Web(wstring address, wstring fields, const wstring &proxy) : url(std::move(address)), headers(std::move(fields)) {
        if (!proxy.empty() && (proxy.size() > 300 || proxy.find_first_of(L";/@= \t\r\n") != wstring::npos))
            throw Failure{L"PDF_NETWORK_UNAVAILABLE"};
        session.ptr = WinHttpOpen(L"Thru3D PCVR", proxy.empty() ? WINHTTP_ACCESS_TYPE_NO_PROXY : WINHTTP_ACCESS_TYPE_NAMED_PROXY,
                                  proxy.empty() ? nullptr : proxy.c_str(), nullptr, 0);
        if (!session.ptr || !WinHttpSetTimeouts(session.ptr, 4000, 5000, 8000, 10000)) throw Failure{L"PDF_NETWORK_UNAVAILABLE"};
        if (!begin(0) && !begin(0)) throw Failure{size < 0 ? L"PDF_NOT_SEEKABLE" : L"PDF_NETWORK_UNAVAILABLE"};
    }

    static double now() {
        LARGE_INTEGER count{}, second{};
        QueryPerformanceCounter(&count);
        QueryPerformanceFrequency(&second);
        return double(count.QuadPart) / double(second.QuadPart);
    }

    void rest() override {
        std::lock_guard<std::mutex> lock(guard);
        drop();
    }

    void drop() {
        if (reply.ptr) WinHttpCloseHandle(reply.ptr);
        if (connection.ptr) WinHttpCloseHandle(connection.ptr);
        reply.ptr = connection.ptr = nullptr;
    }

    static wstring origin(const URL_COMPONENTS &parts) {
        return wstring(parts.lpszHostName, parts.dwHostNameLength) + L":" + std::to_wstring(parts.nPort) + L":" + std::to_wstring(parts.nScheme);
    }

    // Headers belong to the address the account gave. A redirect elsewhere never carries them along.
    bool request(const wstring &range, DWORD &code) {
        wstring target = url, fields = headers, home;
        for (int hop = 0; hop < 6; ++hop) {
            URL_COMPONENTS parts{};
            parts.dwStructSize = sizeof(parts);
            parts.dwHostNameLength = parts.dwUrlPathLength = parts.dwExtraInfoLength = DWORD(-1);
            parts.dwUserNameLength = parts.dwPasswordLength = DWORD(-1);
            if (!WinHttpCrackUrl(target.c_str(), 0, 0, &parts) || parts.dwUserNameLength || parts.dwPasswordLength ||
                (parts.nScheme != INTERNET_SCHEME_HTTPS && parts.nScheme != INTERNET_SCHEME_HTTP)) return false;
            if (home.empty()) home = origin(parts);
            else if (origin(parts) != home) fields.clear();
            wstring host(parts.lpszHostName, parts.dwHostNameLength);
            wstring path = parts.dwUrlPathLength ? wstring(parts.lpszUrlPath, parts.dwUrlPathLength) : L"/";
            if (parts.dwExtraInfoLength) path.append(parts.lpszExtraInfo, parts.dwExtraInfoLength);
            if (path.find(L'#') != wstring::npos) path.resize(path.find(L'#'));
            const bool tls = parts.nScheme == INTERNET_SCHEME_HTTPS;
            drop();
            connection.ptr = WinHttpConnect(session.ptr, host.c_str(), parts.nPort, 0);
            if (!connection.ptr) return false;
            reply.ptr = WinHttpOpenRequest(connection.ptr, L"GET", path.c_str(), nullptr, nullptr, nullptr,
                                           WINHTTP_FLAG_ESCAPE_DISABLE | (tls ? WINHTTP_FLAG_SECURE : 0));
            DWORD off = WINHTTP_DISABLE_REDIRECTS | WINHTTP_DISABLE_COOKIES | WINHTTP_DISABLE_AUTHENTICATION;
            wstring all = fields + range;
            DWORD bytes = sizeof(code);
            if (!reply.ptr || !WinHttpSetOption(reply.ptr, WINHTTP_OPTION_DISABLE_FEATURE, &off, sizeof(off)) ||
                !WinHttpSendRequest(reply.ptr, all.c_str(), DWORD(all.size()), nullptr, 0, 0, 0) ||
                !WinHttpReceiveResponse(reply.ptr, nullptr) ||
                !WinHttpQueryHeaders(reply.ptr, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, nullptr, &code, &bytes, nullptr))
                return false;
            if (code != 301 && code != 302 && code != 303 && code != 307 && code != 308) return true;
            wchar_t location[8192]{}, joined[8192]{};
            DWORD room = sizeof(location), length = 8192;
            if (!WinHttpQueryHeaders(reply.ptr, WINHTTP_QUERY_LOCATION, nullptr, location, &room, nullptr) ||
                FAILED(UrlCombineW(target.c_str(), location, joined, &length, URL_DONT_SIMPLIFY))) return false;
            if (tls && _wcsnicmp(joined, L"https://", 8)) return false;
            target = joined;
        }
        return false;
    }

    int64_t bridge() const { return std::clamp<int64_t>(int64_t(wait * rate) / BLOCK, 1, 128); }

    // Asked for in stretches that grow while the reader keeps going, so a jump leaves little behind.
    bool begin(int64_t block) {
        const int64_t from = block * BLOCK;
        const bool onward = span && block >= live && block - live <= bridge();
        span = onward ? std::min<int64_t>(span * 2, 256) : std::max<int64_t>(bridge(), 4);
        const double started = now();
        DWORD code = 0;
        if (!request(L"Range: bytes=" + std::to_wstring(from) + L"-" + std::to_wstring(from + span * BLOCK - 1) + L"\r\n", code)) { drop(); return false; }
        wait = std::clamp(wait * 0.5 + (now() - started) * 0.5, 0.001, 2.0);
        wchar_t text[128]{};
        DWORD bytes = sizeof(text);
        long long start = -1, end = -1, total = -1;
        if (code == 206 && WinHttpQueryHeaders(reply.ptr, WINHTTP_QUERY_CONTENT_RANGE, nullptr, text, &bytes, nullptr) &&
            swscanf_s(text, L"bytes %lld-%lld/%lld", &start, &end, &total) == 3 && start == from && end >= start && end < total &&
            (size <= 0 || total == size)) {
            size = total;
            live = block;
            until = std::min(block + span, (end + BLOCK) / BLOCK);
            if (end + 1 < size && (end + 1) % BLOCK) until = (end + 1) / BLOCK;
            return until > block;
        }
        if (code == 200 && from == 0 && size <= 0) {
            size = -1;
            if (WinHttpQueryHeaders(reply.ptr, WINHTTP_QUERY_CONTENT_LENGTH, nullptr, text, &bytes, nullptr) &&
                swscanf_s(text, L"%lld", &total) == 1 && total > 0 && total <= WHOLE) {
                whole.resize(size_t(total));
                if (pull(whole.data(), whole.size())) { size = total; drop(); return true; }
                whole.clear();
                size = 0;
            }
        }
        drop();
        return false;
    }

    bool pull(uint8_t *to, size_t count) {
        const double started = now();
        for (size_t used = 0; used < count;) {
            DWORD got = 0;
            if (!WinHttpReadData(reply.ptr, to + used, DWORD(std::min<size_t>(count - used, 65536)), &got) || !got) return false;
            used += got;
        }
        rate = std::clamp(rate * 0.9 + double(count) / std::max(now() - started, 1e-5) * 0.1, 1e5, 2e8);
        return true;
    }

    bool load(int64_t block) {
        for (int attempt = 0; attempt < 3; ++attempt) {
            if (!reply.ptr || block < live || block - live > bridge()) {
                if (!begin(block)) { drop(); continue; }
            }
            while (live <= block && live < until) {
                std::vector<uint8_t> data(size_t(std::min<int64_t>(BLOCK, size - live * BLOCK)));
                if (!pull(data.data(), data.size())) { drop(); break; }
                if (!blocks.count(live)) {
                    order.push_front(live);
                    blocks[live] = {std::move(data), order.begin()};
                }
                ++live;
                if (progress && now() - told > 0.4) { told = now(); progress(live * BLOCK, size); }
            }
            while (blocks.size() > HELD) { blocks.erase(order.back()); order.pop_back(); }
            if (live >= until) drop();
            if (blocks.count(block)) return true;
        }
        return false;
    }

    bool read(int64_t at, uint8_t *to, uint32_t count) override {
        std::lock_guard<std::mutex> lock(guard);
        if (failed) return false;
        if (!whole.empty()) { memcpy(to, whole.data() + at, count); return true; }
        while (count) {
            const int64_t key = at / BLOCK;
            auto found = blocks.find(key);
            if (found == blocks.end()) {
                if (!load(key)) { failed = true; return false; }
                found = blocks.find(key);
            }
            order.splice(order.begin(), order, found->second.place);
            const auto inside = size_t(at % BLOCK);
            const auto part = std::min<size_t>(count, found->second.data.size() - inside);
            memcpy(to, found->second.data.data() + inside, part);
            at += part; to += part; count -= uint32_t(part);
        }
        return true;
    }
};
