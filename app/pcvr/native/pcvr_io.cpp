#include "pcvr_io.h"
#include "pcvr_feed.h"
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <winsock2.h>
#include <windows.h>
#include <wrl/client.h>
#include <wincodec.h>
#include <mmdeviceapi.h>
#include <endpointvolume.h>
#include <cmath>
#pragma comment(lib,"windowscodecs.lib")
#pragma comment(lib,"ole32.lib")
#include <ws2tcpip.h>
#include <iphlpapi.h>
#include <netioapi.h>
#pragma comment(lib,"iphlpapi.lib")
#include <winhttp.h>
#include <winnetwk.h>
#include <lm.h>
#include <dpapi.h>
#include <string>
#include <vector>
#include <algorithm>
#include <condition_variable>
#include <mutex>
#include <atomic>
#include <thread>
#include <shellapi.h>
#include <shobjidl.h>
#include <shlobj.h>
#include <shlwapi.h>
#pragma comment(lib,"shell32.lib")
#pragma comment(lib,"shlwapi.lib")
#pragma comment(lib,"advapi32.lib")
extern "C" {
#include <libavformat/avio.h>
#include <libavutil/error.h>
}
#pragma comment(lib,"crypt32.lib")
#pragma comment(lib,"mpr.lib")
#pragma comment(lib,"netapi32.lib")
#pragma comment(lib,"winhttp.lib")

using namespace godot;
using std::wstring;

#include "pcvr_fill.h"
#include "pcvr_page.h"
#include "pcvr_focus.h"
#include "pcvr_identity.h"

void PcvrStorage::_bind_methods() {
    ClassDB::bind_method(D_METHOD("bitmap_file","path","stream"),&PcvrStorage::bitmap_file,DEFVAL(-1));
    ClassDB::bind_method(D_METHOD("style_bitmap","packed","bytes","color","opacity"),&PcvrStorage::style_bitmap);
    ClassDB::bind_method(D_METHOD("browser_pixels","window","child","width","height","epoch"),&PcvrStorage::browser_pixels);
    ClassDB::bind_method(D_METHOD("page_prepare","width","height"),&PcvrStorage::page_prepare);
    ClassDB::bind_method(D_METHOD("page_stage","pixels","width","height"),&PcvrStorage::page_stage);
    ClassDB::bind_method(D_METHOD("page_drop","slot"),&PcvrStorage::page_drop);
    ClassDB::bind_method(D_METHOD("page_present","texture","slot","width","height"),&PcvrStorage::page_present);
    ClassDB::bind_method(D_METHOD("page_join"),&PcvrStorage::page_join);
    ClassDB::bind_method(D_METHOD("browser_share","shown","now"),&PcvrStorage::browser_share);
    ClassDB::bind_method(D_METHOD("page_show","texture","ticket","width","height"),&PcvrStorage::page_show);
    ClassDB::bind_method(D_METHOD("page_collect"),&PcvrStorage::page_collect);
    ClassDB::bind_method(D_METHOD("page_held"),&PcvrStorage::page_held);
    ClassDB::bind_method(D_METHOD("page_pixels","texture","area"),&PcvrStorage::page_pixels);
    ClassDB::bind_method(D_METHOD("photo_room"),&PcvrStorage::photo_room);
    ClassDB::bind_method(D_METHOD("photo_begin"),&PcvrStorage::photo_begin);
    ClassDB::bind_method(D_METHOD("photo_stop"),&PcvrStorage::photo_stop);
    ClassDB::bind_method(D_METHOD("photo_fill","texture","width","height","levels","data","from"),&PcvrStorage::photo_fill);
    ClassDB::bind_method(D_METHOD("read_begin","texture","area"),&PcvrStorage::read_begin);
    ClassDB::bind_method(D_METHOD("read_take"),&PcvrStorage::read_take);
    ClassDB::bind_method(D_METHOD("match_eyes","pixels","width","height"),&PcvrStorage::match_eyes);
    ClassDB::bind_method(D_METHOD("recycle_file","path","expected"),&PcvrStorage::recycle_file);
    ClassDB::bind_method(D_METHOD("folder_stamp","path"),&PcvrStorage::folder_stamp);
    ClassDB::bind_method(D_METHOD("folder_dates","path"),&PcvrStorage::folder_dates);
    ClassDB::bind_method(D_METHOD("folder_plan","path","expected","bin"),&PcvrStorage::folder_plan);
    ClassDB::bind_method(D_METHOD("delete_folder","path","expected","plan"),&PcvrStorage::delete_folder);
    ClassDB::bind_method(D_METHOD("limit_depth", "raw", "params"), &PcvrStorage::limit_depth);
    ClassDB::bind_method(D_METHOD("layered_pair", "src", "dest", "raw", "params"), &PcvrStorage::layered_pair);
    ClassDB::bind_method(D_METHOD("release_pair"), &PcvrStorage::release_pair);
    ClassDB::bind_static_method("PcvrStorage", D_METHOD("end_within","ms"), &PcvrStorage::end_within);
    ClassDB::bind_method(D_METHOD("voice_open"), &PcvrStorage::voice_open);
    ClassDB::bind_method(D_METHOD("voice_read"), &PcvrStorage::voice_read);
    ClassDB::bind_method(D_METHOD("voice_opus","input","encode"), &PcvrStorage::voice_opus);
    ClassDB::bind_method(D_METHOD("speaker","requested_percent"), &PcvrStorage::speaker);
    ClassDB::bind_method(D_METHOD("power_status"), &PcvrStorage::power_status);
    ClassDB::bind_static_method("PcvrStorage", D_METHOD("system_proxy","host"), &PcvrStorage::system_proxy);
    ClassDB::bind_method(D_METHOD("decode_photo","bytes"),&PcvrStorage::decode_photo);
    ClassDB::bind_method(D_METHOD("panorama","path","dimensions","area","preview"), &PcvrStorage::panorama);
    ClassDB::bind_method(D_METHOD("file_stamp", "path"), &PcvrStorage::file_stamp);
    ClassDB::bind_method(D_METHOD("read_identity", "path"), &PcvrStorage::read_identity);
    ClassDB::bind_method(D_METHOD("save_subtitle", "path", "stamp", "language", "data"), &PcvrStorage::save_subtitle);
    ClassDB::bind_method(D_METHOD("add_subtitle", "path", "stamp", "suffix", "data"), &PcvrStorage::add_subtitle);
    ClassDB::bind_method(D_METHOD("move_file", "path", "expected", "directory", "name"), &PcvrStorage::move_file);
    ClassDB::bind_method(D_METHOD("rename_file", "path", "expected", "name"), &PcvrStorage::rename_file);
    ClassDB::bind_method(D_METHOD("delete_share_file", "path", "expected"), &PcvrStorage::delete_share_file);
    ClassDB::bind_method(D_METHOD("protect", "bytes", "encrypt"), &PcvrStorage::protect);
    ClassDB::bind_method(D_METHOD("connect_share", "root", "user", "password"), &PcvrStorage::connect_share);
    ClassDB::bind_method(D_METHOD("shares", "host"), &PcvrStorage::shares);
    ClassDB::bind_method(D_METHOD("file_servers"), &PcvrStorage::file_servers);
    ClassDB::bind_method(D_METHOD("network_link"), &PcvrStorage::network_link);
    ClassDB::bind_method(D_METHOD("detect_encoding","sample"), &PcvrStorage::detect_encoding);
    ClassDB::bind_method(D_METHOD("request", "url", "headers", "method", "body", "proxy", "limit"), &PcvrStorage::request, DEFVAL(String()), DEFVAL(16777216));
}

PackedByteArray PcvrStorage::protect(PackedByteArray value, bool encrypt) {
    PackedByteArray result;
    if (!value.size() || value.size() > 4194304) return result;
    DATA_BLOB src{DWORD(value.size()), value.ptrw()}, dest{};
    BOOL ok = encrypt ?
        CryptProtectData(&src, L"Thru3D PCVR", nullptr, nullptr, nullptr, CRYPTPROTECT_UI_FORBIDDEN, &dest) :
        CryptUnprotectData(&src, nullptr, nullptr, nullptr, nullptr, CRYPTPROTECT_UI_FORBIDDEN, &dest);
    if (ok) {
        if (result.resize(dest.cbData) == OK) memcpy(result.ptrw(), dest.pbData, dest.cbData);
        SecureZeroMemory(dest.pbData, dest.cbData);
        LocalFree(dest.pbData);
    }
    return result;
}

static wstring wide(const String &s) { return s.wide_string().get_data(); }

namespace {
struct Apartment {
    HRESULT result = CoInitializeEx(nullptr,COINIT_MULTITHREADED);
    bool ready() const { return SUCCEEDED(result) || result==RPC_E_CHANGED_MODE; }
    ~Apartment() { if (SUCCEEDED(result)) CoUninitialize(); }
};
}
using Microsoft::WRL::ComPtr;
#include "pcvr_voice.h"

// What Windows' own proxy setting says for an https address on [host]: "name:port", or empty for none.
// Looking for a proxy nobody set takes seconds on most networks, so only a set one counts.
String PcvrStorage::system_proxy(String host) {
    WINHTTP_CURRENT_USER_IE_PROXY_CONFIG user{};
    if (!WinHttpGetIEProxyConfigForCurrentUser(&user)) return "";
    wstring list = user.lpszProxy ? user.lpszProxy : L"", past = user.lpszProxyBypass ? user.lpszProxyBypass : L"";
    const wstring script = user.lpszAutoConfigUrl ? user.lpszAutoConfigUrl : L"";
    for (auto text : {user.lpszProxy, user.lpszProxyBypass, user.lpszAutoConfigUrl}) if (text) GlobalFree(text);
    if (!script.empty()) {
        HINTERNET session = WinHttpOpen(L"Thru3D PCVR", WINHTTP_ACCESS_TYPE_NO_PROXY, nullptr, nullptr, 0);
        WINHTTP_AUTOPROXY_OPTIONS options{};
        options.dwFlags = WINHTTP_AUTOPROXY_CONFIG_URL;
        options.lpszAutoConfigUrl = script.c_str();
        WINHTTP_PROXY_INFO info{};
        if (session && WinHttpSetTimeouts(session, 3000, 3000, 3000, 3000)
                && WinHttpGetProxyForUrl(session, wide("https://" + host + "/").c_str(), &options, &info)) {
            list = info.dwAccessType == WINHTTP_ACCESS_TYPE_NAMED_PROXY && info.lpszProxy ? info.lpszProxy : L"";
            past.clear();
            if (info.lpszProxy) GlobalFree(info.lpszProxy);
            if (info.lpszProxyBypass) GlobalFree(info.lpszProxyBypass);
        }
        if (session) WinHttpCloseHandle(session);
    }
    const auto text = [](const wstring &value) { return String::utf16(reinterpret_cast<const char16_t *>(value.c_str())); };
    for (const String &rule : text(past).replace(" ", ";").split(";", false))
        if (host.matchn(rule)) return "";
    String any;
    for (const String &entry : text(list).replace(" ", ";").split(";", false)) {
        const auto kind = entry.contains("=") ? entry.get_slice("=", 0).to_lower() : String();
        String address = entry.get_slice("=", entry.get_slice_count("=") - 1).trim_prefix("http://").trim_suffix("/");
        if (!address.contains(":") || address.contains("/") || address.contains("@")) continue;
        if (kind == "https") return address;
        if (any.is_empty() && (kind.is_empty() || kind == "http")) any = address;
    }
    return any;
}

Dictionary PcvrStorage::power_status() {
    Dictionary status;
    SYSTEM_POWER_STATUS power{};
    if(GetSystemPowerStatus(&power) && power.BatteryFlag!=255 && !(power.BatteryFlag&128) && power.BatteryLifePercent<=100) {
        status["percent"]=int(power.BatteryLifePercent);
        status["charging"]=bool(power.BatteryFlag&8);
        status["plugged"]=power.ACLineStatus==1;
    }
    return status;
}

// Leaving waits for every worker, and Windows can hold one for minutes over a share that is gone.
void PcvrStorage::end_within(int ms) {
    static std::atomic<bool> armed{false};
    if (armed.exchange(true)) return;
    std::thread([ms] {
        Sleep(DWORD(std::max(1000, ms)));
        fputs("PCVR_EXIT a worker did not come back\n", stderr);
        fflush(stderr);
        TerminateProcess(GetCurrentProcess(), 0);
    }).detach();
}

Dictionary PcvrStorage::speaker(double value) {
    Dictionary result;
    if(!std::isfinite(value) || value>100 || (value<0 && value!=-1))return result;
    Apartment apartment;
    ComPtr<IMMDeviceEnumerator> devices;
    ComPtr<IMMDevice> device;
    ComPtr<IAudioEndpointVolume> volume;
    if(!apartment.ready() ||
       FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator),nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&devices))) ||
       FAILED(devices->GetDefaultAudioEndpoint(eRender,eMultimedia,&device)) ||
       FAILED(device->Activate(__uuidof(IAudioEndpointVolume),CLSCTX_INPROC_SERVER,nullptr,reinterpret_cast<void**>(volume.GetAddressOf()))))return result;
    if(value==0) {
        if(FAILED(volume->SetMute(TRUE,nullptr)))return result;
    } else if(value>0) {
        if(FAILED(volume->SetMasterVolumeLevelScalar(float(value*.01),nullptr)) || FAILED(volume->SetMute(FALSE,nullptr)))return result;
    }
    float scalar;
    BOOL muted;
    if(FAILED(volume->GetMasterVolumeLevelScalar(&scalar)) || FAILED(volume->GetMute(&muted)))return result;
    result["available"]=true;
    result["writable"]=true;
    result["percent"]=double(scalar)*100.0;
    result["muted"]=muted!=0;
    return result;
}

// The renderer holds only the overview and a bounded set of original pixels.
// Decode in memory only. Keep the same pixel ceiling as the shared reader.
// Windows optional codecs (HEIF, RAW) are installed by the user, never fetched.
Dictionary PcvrStorage::decode_photo(PackedByteArray bytes) {
    Dictionary data;
    if(bytes.size()<8 || bytes.size()>128*1024*1024)return data;
    Apartment apartment;
    ComPtr<IWICImagingFactory> factory;
    ComPtr<IWICStream> stream;
    ComPtr<IWICBitmapDecoder> decoder;
    ComPtr<IWICBitmapFrameDecode> frame;
    ComPtr<IWICFormatConverter> converter;
    UINT w=0,h=0;
    if(!apartment.ready() ||
       FAILED(CoCreateInstance(CLSID_WICImagingFactory,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&factory))) ||
       FAILED(factory->CreateStream(&stream)) ||
       FAILED(stream->InitializeFromMemory(bytes.ptrw(),DWORD(bytes.size()))) ||
       FAILED(factory->CreateDecoderFromStream(stream.Get(),nullptr,WICDecodeMetadataCacheOnDemand,&decoder)) ||
       FAILED(decoder->GetFrame(0,&frame)) || FAILED(frame->GetSize(&w,&h)) ||
       !w || !h || w>8192 || h>8192 || w*h>32*1024*1024 ||
       FAILED(factory->CreateFormatConverter(&converter)) ||
       FAILED(converter->Initialize(frame.Get(),GUID_WICPixelFormat32bppRGBA,WICBitmapDitherTypeNone,nullptr,0,WICBitmapPaletteTypeCustom)))return data;
    PackedByteArray pixels;
    if(pixels.resize(w*h*4)!=OK || FAILED(converter->CopyPixels(nullptr,w*4,w*h*4,pixels.ptrw())))return data;
    data["pixels"]=pixels;
    data["width"]=int(w);
    data["height"]=int(h);
    return data;
}

// Instantiate the decoder on the calling thread. WIC objects never cross apartments.
PackedByteArray PcvrStorage::panorama(String path,Vector2i dimensions,Rect2i area,int preview) {
    PackedByteArray data;
    if(dimensions.x<8192 || dimensions.x>32768 || dimensions.y!=dimensions.x/2 || dimensions.x%2 ||
       !path.is_absolute_path() || path.contains("://") || (preview!=0 && preview!=4096))return data;
    if(!preview && (area.position.x<0 || area.position.y<0 || area.size.x<=0 || area.size.y<=0 ||
       area.size.x>1028 || area.size.y>1028 || area.position.x>dimensions.x-area.size.x || area.position.y>dimensions.y-area.size.y))return data;
    Apartment apartment;
    ComPtr<IWICImagingFactory> factory;
    ComPtr<IWICBitmapDecoder> decoder;
    ComPtr<IWICBitmapFrameDecode> frame;
    ComPtr<IWICBitmapScaler> scaler;
    ComPtr<IWICFormatConverter> converter;
    UINT width=0,height=0;
    GUID format{};
    if(!apartment.ready() ||
       FAILED(CoCreateInstance(CLSID_WICImagingFactory,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&factory))) ||
       FAILED(factory->CreateDecoderFromFilename(wide(path).c_str(),&GUID_VendorMicrosoft,GENERIC_READ,WICDecodeMetadataCacheOnDemand,&decoder)) ||
       FAILED(decoder->GetContainerFormat(&format)) || format!=GUID_ContainerFormatJpeg ||
       FAILED(decoder->GetFrame(0,&frame)) || FAILED(frame->GetSize(&width,&height)) ||
       width!=unsigned(dimensions.x) || height!=unsigned(dimensions.y))return data;
    IWICBitmapSource* source=frame.Get();
    WICRect rect={area.position.x,area.position.y,area.size.x,area.size.y};
    if(preview) {
        if(FAILED(factory->CreateBitmapScaler(&scaler)) ||
           FAILED(scaler->Initialize(source,preview,preview/2,WICBitmapInterpolationModeLinear)))return data;
        source=scaler.Get();
        rect={0,0,preview,preview/2};
    }
    if(FAILED(factory->CreateFormatConverter(&converter)) ||
       FAILED(converter->Initialize(source,GUID_WICPixelFormat32bppRGBA,WICBitmapDitherTypeNone,nullptr,0,WICBitmapPaletteTypeCustom)))return data;
    const UINT bytes=rect.Width*rect.Height*4;
    if(data.resize(bytes)!=OK || FAILED(converter->CopyPixels(&rect,rect.Width*4,bytes,data.ptrw())))return {};
    return data;
}

// Persist neither the OS identity nor the share credentials in library rows.
static String file_identity(HANDLE handle) {
    BY_HANDLE_FILE_INFORMATION info{};
    if (GetFileType(handle) != FILE_TYPE_DISK || !GetFileInformationByHandle(handle, &info) ||
        (info.dwFileAttributes & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DIRECTORY |
                                  FILE_ATTRIBUTE_SYSTEM | FILE_ATTRIBUTE_OFFLINE)) ||
        info.nNumberOfLinks != 1 || !(info.nFileIndexHigh || info.nFileIndexLow)) return {};
    char buf[80];
    snprintf(buf, sizeof(buf), "%08lx%08lx%08lx%08lx%08lx%08lx%08lx", info.dwVolumeSerialNumber,
             info.nFileIndexHigh, info.nFileIndexLow, info.ftLastWriteTime.dwHighDateTime,
             info.ftLastWriteTime.dwLowDateTime, info.nFileSizeHigh, info.nFileSizeLow);
    return String::utf8(buf);
}

static wstring canonical_path(HANDLE handle) {
    wstring out(32768, L'\0');
    DWORD used = GetFinalPathNameByHandleW(handle, out.data(), DWORD(out.size()), FILE_NAME_NORMALIZED);
    if (!used || used >= out.size()) return {};
    out.resize(used);
    return out;
}

static wstring executable_directory() {
    wstring file(32768, L'\0');
    DWORD used = GetModuleFileNameW(nullptr, file.data(), DWORD(file.size()));
    if (!used || used >= file.size()) return {};
    HANDLE h = CreateFileW(file.c_str(), FILE_READ_ATTRIBUTES, FILE_SHARE_READ | FILE_SHARE_WRITE |
        FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (h == INVALID_HANDLE_VALUE) return {};
    auto full = canonical_path(h);
    CloseHandle(h);
    // Protect both portable data and the nested runtime from file operations.
    constexpr wchar_t engine[] = L"runtime\\Thru3D-Engine.exe";
    const size_t suffix = (sizeof(engine) / sizeof(wchar_t)) - 1;
    if (full.size() > suffix && full[full.size() - suffix - 1] == L'\\' &&
        _wcsicmp(full.c_str() + full.size() - suffix, engine) == 0)
        return full.substr(0, full.size() - suffix);
    return full.substr(0, full.find_last_of(L'\\') + 1);
}

String PcvrStorage::file_stamp(String path) {
    HANDLE h = CreateFileW(wide(path.replace("/", "\\")).c_str(), FILE_READ_ATTRIBUTES,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
    if (h == INVALID_HANDLE_VALUE) return {};
    static const auto install = executable_directory();
    auto file = canonical_path(h);
    bool internal = file.empty() || install.empty() || (file.size() >= install.size() &&
        CompareStringOrdinal(file.data(), int(install.size()), install.data(), int(install.size()), TRUE) == CSTR_EQUAL);
    String stamp = internal ? String() : file_identity(h);
    CloseHandle(h);
    return stamp;
}

// For what is only read: file_stamp(), or what stands in for it on a mounted drive. Without a stamp it says why.
Dictionary PcvrStorage::read_identity(String path) {
    Dictionary told;
    String strict = file_stamp(path);
    if (!strict.is_empty()) {
        told["stamp"] = strict;
        return told;
    }
    HANDLE h = CreateFileW(wide(path.replace("/", "\\")).c_str(), FILE_READ_ATTRIBUTES,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
    if (h == INVALID_HANDLE_VALUE) {
        told["why"] = "open";
        told["code"] = int64_t(GetLastError());
        return told;
    }
    const auto known = pcvr_readable(h);
    CloseHandle(h);
    told["code"] = int64_t(known.code);
    if (known.mounted) {
        told["stamp"] = String::utf8(known.stamp);
        told["mounted"] = true;
    } else told["why"] = *known.why ? known.why : "protected"; // a file of this program
    return told;
}

static bool same_path(const wstring &a, const wstring &b);
static wstring expanded_path(String path);

// Keep the movie open during export. Only a new sibling SRT can be created,
// on this PC or in the shared folder the caller named.
String PcvrStorage::save_subtitle(String path, String stamp, String language, PackedByteArray data) {
    auto lang = wide(language);
    if (lang.empty() || lang.size() > 20 || lang.find_first_not_of(L"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-") != wstring::npos ||
            !data.size() || data.size() > 8388608 || stamp.is_empty() || file_stamp(path) != stamp)
        return "export_changed";
    HANDLE movie = CreateFileW(wide(path.replace("/", "\\")).c_str(), FILE_READ_ATTRIBUTES,
        FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
    if (movie == INVALID_HANDLE_VALUE) return "export_changed";
    auto full = canonical_path(movie);
    size_t dot = full.find_last_of(L'.');
    String result = "export_changed";
    if (file_identity(movie) == stamp && full.size() > 7 &&
            (path.begins_with("//") ? same_path(full, expanded_path(path)) :
                full[5] == L':' && GetDriveTypeW(full.substr(4, 3).c_str()) != DRIVE_REMOTE) &&
            dot != wstring::npos && dot > full.find_last_of(L'\\')) {
        auto target = full.substr(0, dot + 1) + lang + L".srt";
        HANDLE out = CreateFileW(target.c_str(), GENERIC_WRITE | DELETE, 0, nullptr,
            CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
        if (out == INVALID_HANDLE_VALUE) {
            result = GetLastError() == ERROR_FILE_EXISTS ? "export_exists" : "export_folder";
        } else {
            DWORD written = 0;
            if (!WriteFile(out, data.ptr(), DWORD(data.size()), &written, nullptr) ||
                    written != data.size() || !FlushFileBuffers(out)) {
                FILE_DISPOSITION_INFO discard{TRUE};
                SetFileInformationByHandle(out, FileDispositionInfo, &discard, sizeof(discard));
                result = "export_space";
            } else result = "";
            CloseHandle(out);
        }
    }
    CloseHandle(movie);
    return result;
}

// A new file beside a film of a mounted drive, and nothing else: a name that is taken is left alone, and what was
// written is never replaced, renamed or taken back. No handle here may delete. [suffix] is a language, or a date,
// a dot and a language.
Dictionary PcvrStorage::add_subtitle(String path, String stamp, String suffix, PackedByteArray data) {
    auto said = [](const char *error, DWORD code = 0) {
        Dictionary told;
        told["error"] = error;
        told["code"] = int64_t(code);
        return told;
    };
    auto tail = wide(suffix);
    size_t lang = 0;
    if (tail.size() > 16 && tail[8] == L'-' && tail[15] == L'.') {
        lang = 16;
        for (size_t i = 0; i < 15; i++)
            if (i != 8 && (tail[i] < L'0' || tail[i] > L'9')) return said("export_source");
    }
    if (tail.size() == lang || tail.size() - lang > 20 || !data.size() || data.size() > 8388608 ||
            tail.find_first_not_of(L"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-", lang) != wstring::npos)
        return said("export_source");
    auto film = wide(path.replace("/", "\\"));
    const size_t dot = film.find_last_of(L'.');
    if (film.size() < 5 || film[1] != L':' || film[2] != L'\\' || film.find(L':', 2) != wstring::npos ||
            film.find(L"\\..\\") != wstring::npos || dot == wstring::npos || dot < film.find_last_of(L'\\') ||
            GetDriveTypeW(film.substr(0, 3).c_str()) == DRIVE_REMOTE)
        return said("export_source");
    HANDLE movie = CreateFileW(film.c_str(), FILE_READ_ATTRIBUTES,
        FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
    if (movie == INVALID_HANDLE_VALUE) return said("export_changed", GetLastError());
    struct Close { HANDLE h; ~Close() { CloseHandle(h); } } close{movie};
    const auto known = pcvr_readable(movie);
    if (!known.mounted || stamp != String::utf8(known.stamp)) return said("export_changed", known.code);

    const auto target = film.substr(0, dot + 1) + tail + L".srt";
    if (GetFileAttributesW(target.c_str()) != INVALID_FILE_ATTRIBUTES) return said("export_exists");
    HANDLE out = CreateFileW(target.c_str(), GENERIC_WRITE | FILE_READ_ATTRIBUTES, 0, nullptr,
        CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
    DWORD code = GetLastError();
    if (out == INVALID_HANDLE_VALUE) {
        if (code == ERROR_FILE_EXISTS || code == ERROR_ALREADY_EXISTS) return said("export_exists", code);
        if (code == ERROR_ACCESS_DENIED || code == ERROR_WRITE_PROTECT) return said("export_denied", code);
        return said(code == ERROR_DISK_FULL || code == ERROR_HANDLE_DISK_FULL ? "export_space" : "export_folder", code);
    }
    // The drive is another program's. One that opened a file it already had must not lose it.
    LARGE_INTEGER size{};
    if (!GetFileSizeEx(out, &size) || size.QuadPart) {
        CloseHandle(out);
        return said("export_exists");
    }
    DWORD written = 0;
    const bool whole = WriteFile(out, data.ptr(), DWORD(data.size()), &written, nullptr) && written == DWORD(data.size());
    code = whole ? 0 : GetLastError();
    FlushFileBuffers(out); // not every such drive can; reading it again tells
    CloseHandle(out);
    if (!whole) return said(code == ERROR_DISK_FULL || code == ERROR_HANDLE_DISK_FULL ? "export_space" : "export_check", code);
    HANDLE again = CreateFileW(target.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        nullptr, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
    if (again == INVALID_HANDLE_VALUE) return said("export_check", GetLastError());
    std::vector<uint8_t> back(size_t(data.size()) + 1);
    DWORD total = 0, got = 0;
    while (total < back.size() && ReadFile(again, back.data() + total, DWORD(back.size() - total), &got, nullptr) && got) total += got;
    CloseHandle(again);
    return said(total == DWORD(data.size()) && !memcmp(back.data(), data.ptr(), total) ? "" : "export_check");
}

// Bind the rename to the exact selected file. A different object inserted at
// the original path cannot be renamed, trashed, or overwritten by this call.
bool PcvrStorage::rename_file(String path, String expected, String name) {
    return move_file(path, expected, {}, name);
}

static bool same_path(const wstring &a, const wstring &b) {
    return !a.empty() && a.size()==b.size() &&
        CompareStringOrdinal(a.data(),int(a.size()),b.data(),int(b.size()),TRUE)==CSTR_EQUAL;
}

static wstring expanded_path(String path) {
    auto value = wide(path.replace("/", "\\"));
    if (value.rfind(L"\\\\",0)==0) return L"\\\\?\\UNC\\" + value.substr(2);
    return L"\\\\?\\" + value;
}

bool PcvrStorage::move_file(String path, String expected, String directory, String name) {
    if (expected.length() != 56 || name.is_empty() || name.length() > 255 ||
        name.begins_with(".") || name.ends_with(".") || name != name.strip_edges() ||
        name.contains(":") || name.contains("/") || name.contains("\\") ||
        name.contains("*") || name.contains("?") || name.contains("\"") ||
        name.contains("<") || name.contains(">") || name.contains("|")) return false;
    HANDLE h = CreateFileW(wide(path.replace("/", "\\")).c_str(), DELETE | FILE_READ_ATTRIBUTES,
        0, nullptr, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
    if (h == INVALID_HANDLE_VALUE) return false;
    bool moved = false;
    auto current = canonical_path(h);
    auto folder = current.substr(0, current.find_last_of(L'\\') + 1);
    HANDLE target = INVALID_HANDLE_VALUE;
    bool safe = !current.empty() && file_identity(h) == expected;
    if (safe && !directory.is_empty()) {
        // Pin the destination directory against replacement. Reject reparses,
        // volume changes, and moves into or out of the application tree.
        target = CreateFileW(wide(directory.replace("/", "\\")).c_str(), FILE_READ_ATTRIBUTES,
            FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING,
            FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
        BY_HANDLE_FILE_INFORMATION src{}, dst{};
        auto resolved = target==INVALID_HANDLE_VALUE ? wstring{} : canonical_path(target);
        auto install = executable_directory();
        if (!resolved.empty() && resolved.back()!=L'\\') resolved += L'\\';
        if (!directory.ends_with("/")) directory += "/";
        safe = target!=INVALID_HANDLE_VALUE && same_path(current,expanded_path(path)) &&
            same_path(resolved,expanded_path(directory)) && !install.empty() &&
            !same_path(current.substr(0,install.size()),install) && !same_path(resolved.substr(0,install.size()),install) &&
            !same_path(resolved,install.substr(0,install.size()-1)) &&
            GetFileInformationByHandle(h,&src) && GetFileInformationByHandle(target,&dst) &&
            (dst.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) && !(dst.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) &&
            src.dwVolumeSerialNumber==dst.dwVolumeSerialNumber;
        folder = resolved;
    }
    if (safe) {
        auto dest = folder + wide(name);
        DWORD bytes = DWORD(dest.size() * sizeof(wchar_t));
        DWORD length = sizeof(FILE_RENAME_INFO) + bytes;
        std::unique_ptr<unsigned char[]> buffer(new unsigned char[length]());
        auto info = reinterpret_cast<FILE_RENAME_INFO *>(buffer.get());
        info->ReplaceIfExists = FALSE;
        info->FileNameLength = bytes;
        memcpy(info->FileName, dest.data(), bytes);
        moved = SetFileInformationByHandle(h, FileRenameInfo, info, length);
    }
    if (target!=INVALID_HANDLE_VALUE) CloseHandle(target);
    CloseHandle(h);
    return moved;
}

#include "pcvr_tree.h"
#include "pcvr_recycle.h"

// A confirmed single SMB file, never a directory, local path or wildcard.
// The identity check and disposition operate on the same exclusive handle.
bool PcvrStorage::delete_share_file(String path, String expected) {
    if (expected.is_empty() || !path.begins_with("//") || path.begins_with("//?/") ||
        path.begins_with("//./") || path.contains(":") || path.contains("\\") ||
        path.contains("/../") || path.contains("/./") || path.contains("*") || path.contains("?")) return false;
    HANDLE h = CreateFileW(wide(path.replace("/", "\\")).c_str(), DELETE | FILE_READ_ATTRIBUTES,
        0, nullptr, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
    if (h == INVALID_HANDLE_VALUE) return false;
    FILE_DISPOSITION_INFO disposition{TRUE};
    bool ok = file_identity(h) == expected && SetFileInformationByHandle(h, FileDispositionInfo, &disposition, sizeof(disposition));
    return CloseHandle(h) && ok;
}
// Windows' own number for a file that did not open: 5 when this account may not read it, 32 while another program
// keeps it, 0 when it opens now. The engine tells only a missing file apart.
int pcvr_refusal(const String &path) {
    HANDLE h = CreateFileW(wide(path.replace("/", "\\")).c_str(), GENERIC_READ,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (h == INVALID_HANDLE_VALUE) return int(GetLastError());
    CloseHandle(h);
    return 0;
}
int PcvrStorage::connect_share(String root, String user, String password) {
    auto name = wide(root), id = wide(user), secret = wide(password);
    NETRESOURCEW target{};
    target.dwType = name.size() >= 5 && name.compare(name.size() - 5, 5, L"\\IPC$") == 0
        ? RESOURCETYPE_ANY : RESOURCETYPE_DISK;
    target.lpRemoteName = name.data();
    // No drive mapping, profile updates, global disconnect or interactive prompts.
    auto status = WNetAddConnection2W(&target, id.empty() ? nullptr : secret.c_str(),
        id.empty() ? nullptr : id.c_str(), CONNECT_TEMPORARY);
    SecureZeroMemory(secret.data(), secret.size() * sizeof(wchar_t));
    return int(status);
}

// Ask the Windows network browser. Never iterate over IP ranges.
PackedStringArray PcvrStorage::file_servers() {
    PackedStringArray result;
    BYTE *buffer = nullptr;
    DWORD count = 0, total = 0;
    auto rc = NetServerEnum(nullptr, 100, &buffer, 65536, &count, &total,
                            SV_TYPE_SERVER, nullptr, nullptr);
    if (rc == NERR_Success || rc == ERROR_MORE_DATA) {
        auto rows = reinterpret_cast<SERVER_INFO_100 *>(buffer);
        for (DWORD i = 0; i < count && i < 100; ++i)
            if (rows[i].sv100_name) result.append(String(rows[i].sv100_name));
    }
    if (buffer) NetApiBufferFree(buffer);
    return result;
}

PackedStringArray PcvrStorage::shares(String host) {
    PackedStringArray names;
    auto server = wide(host);
    DWORD resume = 0, status;
    do {
        BYTE *buffer = nullptr;
        DWORD count = 0, total = 0;
        status = NetShareEnum(server.data(), 1, &buffer, MAX_PREFERRED_LENGTH, &count, &total, &resume);
        auto entries = reinterpret_cast<SHARE_INFO_1 *>(buffer);
        if (status == NERR_Success || status == ERROR_MORE_DATA) {
            for (DWORD i = 0; i < count; i++) {
                if (entries[i].shi1_type == STYPE_DISKTREE) names.append(String(entries[i].shi1_netname));
            }
        }
        if (buffer) NetApiBufferFree(buffer);
    } while (status == ERROR_MORE_DATA);
    return names;
}

namespace {
struct Handle {
    HINTERNET ptr = nullptr;
    ~Handle() { reset(); }
    void reset(HINTERNET next = nullptr) {
        if (ptr) WinHttpCloseHandle(ptr);
        ptr = next;
    }
};
}

struct PcvrReader::Impl {
    Handle session;
    // To the newest address, and the one the request was made on: closing that would end the request.
    std::shared_ptr<Handle> connection, lane;
    Handle request; // gone before its connection is
    wstring path, headers;
    bool tls = false;
    int64_t cursor = 0, length = -1; // cursor: what the request sends next
    DWORD code = 0, fault = 0; // of the last request: its answer, or what WinHTTP says went wrong
    // Where the reader was sent, and how to get back when that address has expired.
    wstring first, first_headers, here;
    // The file has no known end, so its size and its last bytes cannot be asked for.
    bool endless = false;
    bool page = false;
    String refusal; // the cloud core's own word for a refused read
    String saying; // what the drive itself said to that, still percent-encoded
    int64_t received = 0;
    bool cut = false; // it answered with the film's size and closed before sending any of it
    std::shared_ptr<PcvrFeed::State> feed;
    // The reader may be told to stop while it waits inside WinHTTP. Closing the
    // request from outside is the documented way to end a synchronous call.
    std::mutex handles;
    std::atomic<int> halted{0};
    static constexpr int OPENING_BUSY_MS = 15000; // the player gives an address 25 s
    std::chrono::steady_clock::time_point busy_since{};

    void drop() {
        std::lock_guard<std::mutex> guard(handles);
        request.reset();
    }

    // Some films keep their sound far from the picture, and the demuxer goes back and forth between the two for every
    // few pictures. Asking again each time brings a distant server to a crawl, so once a film is seen to do that the
    // request being left waits until it is come back to. A server that allows one only is asked for seconds of the film
    // at a time instead. Any other film never notices.
    static constexpr int64_t NEAR_BYTES = 1 << 20; // more than the demuxer's own buffer, which it throws away
    static constexpr int64_t AT_A_TIME = 16 << 20; // or a second's worth, whichever is less
    static constexpr int RETURNS = 3; // opening a film alone may come back once or twice
    struct { // all of it under `handles`
        std::shared_ptr<Handle> lane;
        Handle request;
        int64_t cursor = 0;
        std::vector<uint8_t> tail;
    } aside;
    std::vector<uint8_t> tail; // what was read last, up to the cursor; only kept for such a film
    int64_t behind = 0; // how many of them are wanted again; below 0, how many bytes to pass over
    int64_t left = -1;
    int returns = 0, broken = 0;
    bool back_and_forth = false, single = false, rejoined = false;

    int64_t place() const { return cursor - behind; }

    // At once, or a request that changes places meanwhile goes on.
    void drop_both() {
        std::lock_guard<std::mutex> guard(handles);
        request.reset();
        aside.request.reset();
    }

    // This server does not put up with two requests at a time. False: it has not been asked for two.
    bool alone() {
        if (!back_and_forth || single) return false;
        std::lock_guard<std::mutex> guard(handles);
        if (!aside.request.ptr) return false;
        single = true;
        aside.request.reset();
        return true;
    }

    void keep(const uint8_t *bytes, int count) {
        if (!back_and_forth) return;
        const size_t wanted = size_t(std::max<int64_t>(behind, 0) + NEAR_BYTES);
        if (tail.size() > wanted + NEAR_BYTES) tail.erase(tail.begin(), tail.end() - wanted);
        tail.insert(tail.end(), bytes, bytes + count);
    }

    void gather() {
        const auto begun = std::chrono::steady_clock::now();
        std::vector<uint8_t> piece(262144);
        while (behind < AT_A_TIME && cursor < length && std::chrono::steady_clock::now() - begun < std::chrono::seconds(1)) {
            DWORD got = 0;
            if (!WinHttpReadData(request.ptr, piece.data(), DWORD(std::min<int64_t>(piece.size(), length - cursor)), &got) || !got) {
                drop();
                return;
            }
            keep(piece.data(), int(got));
            cursor += got;
            received += got;
            behind += got;
        }
    }

    void move(int64_t to) {
        const int64_t from = place();
        if (to == from) return;
        const auto within = [to](int64_t end, const std::vector<uint8_t> &kept, const Handle &open) {
            return to > end ? open.ptr && to - end <= NEAR_BYTES : end - to <= int64_t(kept.size());
        };
        if (back_and_forth && within(cursor, tail, request)) {
            behind = cursor - to;
            return;
        }
        if (std::abs(to - from) > NEAR_BYTES) {
            returns = left >= 0 && std::abs(left - to) <= NEAR_BYTES ? returns + 1 : 0;
            left = cursor;
            if (returns >= RETURNS) back_and_forth = true;
        }
        if (!back_and_forth) {
            drop();
            behind = 0;
            cursor = to;
            return;
        }
        std::lock_guard<std::mutex> guard(handles);
        const bool known = within(aside.cursor, aside.tail, aside.request);
        if (!known) { // somewhere new: what waited longest goes
            aside.request.reset();
            aside.lane.reset();
            aside.tail.clear();
            aside.cursor = to;
        }
        std::swap(request.ptr, aside.request.ptr);
        std::swap(cursor, aside.cursor);
        lane.swap(aside.lane);
        tail.swap(aside.tail);
        if (single) aside.request.reset();
        rejoined = known && request.ptr;
        behind = cursor - to;
    }

    Impl(String url, String fields, String proxy) {
        if (url.begins_with(PcvrFeed::SCHEME)) {
            feed = PcvrFeed::find(url);
            return;
        }
        const auto route = wide(proxy); // Already selected for this URL by shared ProxyPolicy.
        if (!route.empty() && (route.size()>300 || route.find_first_of(L";/@= \t\r\n")!=wstring::npos)) return;
        session.reset(WinHttpOpen(L"Thru3D PCVR", route.empty() ? WINHTTP_ACCESS_TYPE_NO_PROXY : WINHTTP_ACCESS_TYPE_NAMED_PROXY,
            route.empty() ? nullptr : route.c_str(), nullptr, 0));
        if (!session.ptr || !WinHttpSetTimeouts(session.ptr, 4000, 5000, 8000, 10000)) return;
        first = wide(url);
        first_headers = wide(fields);
        go(first, first_headers);
    }

    bool go(const wstring &target, const wstring &fields) {
        headers = fields;
        here = target;
        URL_COMPONENTS parts{};
        parts.dwStructSize = sizeof(parts);
        parts.dwHostNameLength = parts.dwUrlPathLength = parts.dwExtraInfoLength = DWORD(-1);
        parts.dwUserNameLength = parts.dwPasswordLength = DWORD(-1);
        if (!WinHttpCrackUrl(target.c_str(), 0, 0, &parts) || parts.dwUserNameLength || parts.dwPasswordLength ||
                (parts.nScheme != INTERNET_SCHEME_HTTPS && parts.nScheme != INTERNET_SCHEME_HTTP)) {
            fault = ERROR_WINHTTP_INVALID_URL;
            return false;
        }
        tls = parts.nScheme == INTERNET_SCHEME_HTTPS;
        wstring host(parts.lpszHostName, parts.dwHostNameLength);
        path = parts.dwUrlPathLength ? wstring(parts.lpszUrlPath, parts.dwUrlPathLength) : L"/";
        if (parts.dwExtraInfoLength) path.append(parts.lpszExtraInfo, parts.dwExtraInfoLength);
        drop();
        connection = std::make_shared<Handle>();
        connection->reset(WinHttpConnect(session.ptr, host.c_str(), parts.nPort, 0));
        return connection->ptr != nullptr;
    }

    // A media server may send the player on to the address that holds the film. Its
    // sign-in stays behind; only the name of the player goes along, since some
    // storage links answer to the one that asked for them.
    bool follow() {
        wchar_t text[8192]{};
        DWORD bytes = sizeof(text), size = 8192;
        wchar_t next[8192]{};
        if (!WinHttpQueryHeaders(request.ptr, WINHTTP_QUERY_LOCATION, nullptr, text, &bytes, nullptr) ||
                FAILED(UrlCombineW(here.c_str(), text, next, &size, 0))) return false;
        const auto origin = [](const wstring &url) {
            const size_t at = url.find(L"://");
            return at == wstring::npos ? url : url.substr(0, url.find_first_of(L"/?#", at + 3));
        };
        wstring kept = headers;
        if (_wcsicmp(origin(next).c_str(), origin(here).c_str())) {
            kept.clear();
            for (size_t i = 0; i < headers.size();) {
                size_t end = headers.find(L"\r\n", i);
                if (end == wstring::npos) end = headers.size();
                if (!_wcsnicmp(headers.c_str() + i, L"User-Agent:", 11)) kept = headers.substr(i, end - i) + L"\r\n";
                i = end + 2;
            }
        }
        return go(next, kept);
    }

    bool send(const wchar_t *method, const wstring &extra, const char *data = nullptr, DWORD count = 0) {
        code = 0;
        if (!connection || !connection->ptr) return false;
        fault = 0;
        {
            std::lock_guard<std::mutex> guard(handles);
            if (halted) return false;
            request.reset();
            lane = connection;
            request.reset(WinHttpOpenRequest(lane->ptr, method, path.c_str(), nullptr, nullptr, nullptr,
                WINHTTP_FLAG_ESCAPE_DISABLE | (tls ? WINHTTP_FLAG_SECURE : 0)));
        }
        DWORD disabled = WINHTTP_DISABLE_REDIRECTS | WINHTTP_DISABLE_COOKIES | WINHTTP_DISABLE_AUTHENTICATION;
        if (!request.ptr || !WinHttpSetOption(request.ptr, WINHTTP_OPTION_DISABLE_FEATURE, &disabled, sizeof(disabled))) return false;
        auto h = headers + extra;
        DWORD bytes = sizeof(code);
        if (WinHttpSendRequest(request.ptr, h.c_str(), DWORD(h.size()), (void *)data, count, count, 0)
            && WinHttpReceiveResponse(request.ptr, nullptr)
            && WinHttpQueryHeaders(request.ptr, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                    nullptr, &code, &bytes, nullptr)) return true;
        fault = GetLastError();
        return false;
    }

    bool range() {
        if (patiently() || (!halted && alone() && patiently())) return true;
        // The place it was sent to may be an expired link. Ask for a new one.
        if (halted || here == first) return false;
        return go(first, first_headers) && patiently();
    }

    // A drive that counts the films just left for some seconds more refuses until it forgets them.
    // Six growing waits for any read, then a steady pace while the film has not opened yet.
    bool patiently() {
        for (int tries = 0;; ++tries) {
            if (ask()) return true;
            if ((code != 403 && code != 429 && code != 503) || refusal != String("cdn_connections_limited")) return false;
            const bool opening = length < 0 && !endless;
            const auto now = std::chrono::steady_clock::now();
            if (busy_since == std::chrono::steady_clock::time_point{}) busy_since = now;
            alone();
            const int pause = tries < 6 ? 250 * (tries + 1) : opening ? 2000 : 0;
            if (!pause || (opening && now - busy_since > std::chrono::milliseconds(OPENING_BUSY_MS - pause))) return false;
            drop();
            for (int waited = 0; waited < pause; waited += 50) {
                if (halted) return false;
                std::this_thread::sleep_for(std::chrono::milliseconds(50));
            }
        }
    }

    bool skip(int64_t count) {
        std::vector<uint8_t> waste(262144);
        for (DWORD got = 0; count > 0; count -= got) {
            if (!WinHttpReadData(request.ptr, waste.data(), DWORD(std::min<int64_t>(count, waste.size())), &got) || !got) return false;
        }
        return true;
    }

    bool ask() {
        for (int hops = 0;; ++hops) {
            if (!send(L"GET", L"Range: bytes=" + std::to_wstring(cursor) + L"-\r\n")) return false;
            if (code != 301 && code != 302 && code != 303 && code != 307 && code != 308) break;
            if (hops == 5 || !follow()) {
                fault = ERROR_WINHTTP_REDIRECT_FAILED;
                return false;
            }
        }
        wchar_t text[128]{};
        DWORD bytes = sizeof(text);
        long long start = -1, last = -1, size = -1;
        if (code >= 400) {
            wchar_t word[64]{};
            DWORD room = sizeof(word);
            const auto header = [&](const wchar_t *name, const wchar_t *letters) {
                room = sizeof(word);
                return WinHttpQueryHeaders(request.ptr, WINHTTP_QUERY_CUSTOM, name, word, &room, nullptr) && *word && wcsspn(word, letters) == wcslen(word);
            };
            const wchar_t *plain = L"abcdefghijklmnopqrstuvwxyz_";
            refusal = header(L"X-Thru3D-Upstream-Reason", plain) ? String(word) : String();
            // The drive answered the request for an address with a number of its own: the only thing that says why.
            if (refusal.is_empty() && header(L"X-Thru3D-Read-Step", plain) && String(word) == "link" && header(L"X-Thru3D-Read-Error", plain)) {
                if (String(word) == "no_url") refusal = "cloud_no_address"; // It answered normally and left the address out.
                else if (String(word) == "provider" && header(L"X-Thru3D-Provider-Code", L"-0123456789") && wcslen(word) <= 13)
                    refusal = String("cloud_refused:") + String(word);
            }
            wchar_t said[1024]{};
            room = sizeof(said);
            saying = refusal.begins_with("cloud_refused:") &&
                WinHttpQueryHeaders(request.ptr, WINHTTP_QUERY_CUSTOM, L"X-Thru3D-Provider-Message", said, &room, nullptr) &&
                wcsspn(said, L"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz%+-._~") == wcslen(said) ? String(said) : String();
        }
        if (code == 206) {
            if (!WinHttpQueryHeaders(request.ptr, WINHTTP_QUERY_CONTENT_RANGE, nullptr, text, &bytes, nullptr) ||
                    swscanf_s(text, L"bytes %lld-%lld/%lld", &start, &last, &size) != 3 ||
                    start != cursor || last < start || last >= size) return false;
        } else if (code == 200) {
            // This server always starts at the beginning. Playing works, a jump takes as long as reading up to it.
            wchar_t type[64]{};
            DWORD room = sizeof(type);
            page = WinHttpQueryHeaders(request.ptr, WINHTTP_QUERY_CONTENT_TYPE, nullptr, type, &room, nullptr) && !_wcsnicmp(type, L"text/html", 9);
            const bool known = WinHttpQueryHeaders(request.ptr, WINHTTP_QUERY_CONTENT_LENGTH, nullptr, text, &bytes, nullptr) &&
                    swscanf_s(text, L"%lld", &size) == 1;
            if (page || (!known && length != -1)) return false;
            if (!skip(cursor)) return false;
            if (!known) return endless = true;
        } else return false;
        if (size <= cursor || (length != -1 && size != length)) return false;
        length = size;
        return true;
    }
};

PcvrReader::PcvrReader(String url, String headers, String proxy) : state(new Impl(url, headers, proxy)) {}
PcvrReader::~PcvrReader() = default;

bool PcvrReader::live() const { return state->feed && state->feed->live(); }
bool PcvrReader::waiting() const { return state->feed && state->feed->waiting(); }
void PcvrReader::go_on() { if (state->feed) state->feed->go_on(); }
void PcvrReader::settle() { if (state->feed) state->feed->settle(); }

int PcvrReader::read(uint8_t *buffer, int count) {
    auto &s = *state;
    if (s.feed) return s.feed->read(buffer, count);
    if (s.length >= 0 && s.place() >= s.length) return AVERROR_EOF;
    if (s.behind > 0) {
        const int again = int(std::min<int64_t>(s.behind, count));
        std::copy_n(s.tail.end() - s.behind, again, buffer);
        s.behind -= again;
        return again;
    }
    for (int attempt = 0; attempt < 2; ++attempt) {
        if (s.halted) return AVERROR_EXIT;
        if (!s.request.ptr) {
            if (s.behind) { // nothing to pass over in a new request
                s.cursor = s.place();
                s.behind = 0;
                s.tail.clear();
            }
            if (!s.range()) {
                s.drop();
                return s.halted ? AVERROR_EXIT : AVERROR(EIO);
            }
        }
        DWORD got = 0;
        const BOOL fine = WinHttpReadData(s.request.ptr, buffer, DWORD(s.endless ? count : std::min<int64_t>(s.length - s.cursor, count)), &got);
        if (fine && got) {
            s.cursor += got;
            s.received += got;
            s.keep(buffer, int(got));
            if (s.rejoined) s.broken = 0;
            s.rejoined = false;
            if (!s.behind) {
                if (s.single) s.gather();
                return int(got);
            }
            s.behind += got;
            if (s.behind > 0) return read(buffer, count); // the end of this piece is what was asked for
            --attempt;
            continue;
        }
        if (fine && s.endless) return AVERROR_EOF;
        if (!fine) s.fault = GetLastError();
        s.drop();
        if (s.halted) return AVERROR_EXIT;
        if (s.rejoined && ++s.broken >= 3) s.alone(); // it closes the one that waits
        s.rejoined = false;
        s.cut = !s.received && (fine || s.fault == ERROR_WINHTTP_CONNECTION_ERROR);
    }
    return AVERROR(EIO);
}

void PcvrReader::interrupt(bool for_good) {
    if (for_good && state->feed) state->feed->end(true);
    if (for_good) state->halted = 2;
    else if (!state->halted) state->halted = 1;
    state->drop_both();
}

int PcvrReader::status() const { return int(state->code); }
int PcvrReader::fault() const { return state->page ? -1 : int(state->fault); }
String PcvrReader::refusal() const { return state->refusal; }
String PcvrReader::saying() const { return state->saying; }
bool PcvrReader::cut() const { return state->cut && !state->received; }

void PcvrReader::resume() {
    int once = 1;
    state->halted.compare_exchange_strong(once, 0);
}

int64_t PcvrReader::seek(int64_t offset, int whence) {
    auto &s = *state;
    whence &= ~AVSEEK_FORCE;
    if (s.feed) return AVERROR(ENOSYS);
    if (s.length < 0 && !s.endless && !s.range()) {
        s.drop();
        return AVERROR(EIO);
    }
    if (s.endless) {
        if (whence == AVSEEK_SIZE || whence == SEEK_END) return AVERROR(ENOSYS);
        const int64_t place = whence == SEEK_CUR ? s.cursor + offset : offset;
        if (place < 0) return AVERROR(EINVAL);
        if (s.cursor != place) s.drop();
        return s.cursor = place;
    }
    if (whence == AVSEEK_SIZE) return s.length;
    int64_t base = whence == SEEK_SET ? 0 : whence == SEEK_CUR ? s.place() : whence == SEEK_END ? s.length : -1;
    if (base < 0 || offset < -base || offset > s.length - base) return AVERROR(EINVAL);
    s.move(base + offset);
    return base + offset;
}

Dictionary PcvrStorage::request(String url, String headers, String method, String body, String proxy, int64_t limit) {
    Dictionary result;
    bool unstar = method == "DELETE" && url.contains("/FavoriteItems/") &&
                  !url.contains("?") && !url.contains("#") && body.is_empty();
    if (method != "GET" && method != "POST" && method != "PROPFIND" && !unstar) return result;
    PcvrReader::Impl http(url, headers, proxy);
    auto bytes = body.utf8();
    for (int hops = 0;; ++hops) {
        if (!http.send(wide(method).c_str(), L"", bytes.get_data(), bytes.length())) return result;
        const auto code = http.code;
        if (method != "GET" || (code != 301 && code != 302 && code != 303 && code != 307 && code != 308) || hops == 5 || !http.follow()) break;
    }
    result["code"] = int(http.code);
    if (http.code / 100 != 2) return result;
    PackedByteArray output;
    DWORD got = 0;
    do {
        int used = output.size();
        if (used >= limit) {
            Dictionary large;
            large["too_large"] = true;
            // With a limit of zero this is all that is asked: nothing of the file is read.
            wchar_t text[32]{};
            DWORD room = sizeof(text);
            if (!used && WinHttpQueryHeaders(http.request.ptr, WINHTTP_QUERY_CONTENT_LENGTH, nullptr, text, &room, nullptr))
                large["length"] = int64_t(_wcstoi64(text, nullptr, 10));
            return large;
        }
        if (output.resize(used + 65536) != OK ||
            !WinHttpReadData(http.request.ptr, output.ptrw() + used, 65536, &got)) return {};
        output.resize(used + got);
    } while (got);
    result["body"] = output;
    return result;
}

Dictionary PcvrStorage::network_link() {
    // Inspect the preferred default route without probing any host. Never return adapter names/addresses.
    Dictionary result;
    PMIB_IPFORWARD_TABLE2 routes = nullptr;
    if (GetIpForwardTable2(AF_UNSPEC,&routes) != NO_ERROR) return result;
    uint64_t score = UINT64_MAX;
    result["transport"] = "none";
    for (ULONG i = 0; i < routes->NumEntries; ++i) {
        auto &row = routes->Table[i];
        if (row.DestinationPrefix.PrefixLength || !row.ValidLifetime) continue;
        MIB_IPINTERFACE_ROW net{};
        net.Family = row.DestinationPrefix.Prefix.si_family;
        net.InterfaceLuid = row.InterfaceLuid;
        if (GetIpInterfaceEntry(&net) || !net.Connected || uint64_t(row.Metric)+net.Metric >= score) continue;
        MIB_IF_ROW2 link{};
        link.InterfaceLuid = row.InterfaceLuid;
        if (GetIfEntry2(&link) || link.OperStatus != IfOperStatusUp || link.Type == IF_TYPE_SOFTWARE_LOOPBACK) continue;
        score = uint64_t(row.Metric)+net.Metric;
        result["transport"] = link.Type == IF_TYPE_IEEE80211 ? "wifi" : link.Type == IF_TYPE_ETHERNET_CSMACD ? "ethernet" : "other";
        result["rx_mbps"] = int64_t(link.ReceiveLinkSpeed == UINT64_MAX ? 0 : link.ReceiveLinkSpeed / 1000000);
        result["tx_mbps"] = int64_t(link.TransmitLinkSpeed == UINT64_MAX ? 0 : link.TransmitLinkSpeed / 1000000);
    }
    FreeMibTable(routes);
    return result;
}

Dictionary PcvrStorage::detect_encoding(PackedByteArray sample) {
    // Windows ICU supplies the same list of guesses as Android ICU. SubtitleEncoding
    // owns markup removal, charset mapping, scoring, language hints and strict decode.
    Dictionary out;
    if (!sample.size() || sample.size() > 128 * 1024) return out;
    static HMODULE icu = LoadLibraryExW(L"icu.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!icu) return out;
    using Err = int32_t;
    auto open = reinterpret_cast<void* (*)(Err*)>(GetProcAddress(icu,"ucsdet_open"));
    auto close = reinterpret_cast<void (*)(void*)>(GetProcAddress(icu,"ucsdet_close"));
    auto set = reinterpret_cast<void (*)(void*,const char*,int32_t,Err*)>(GetProcAddress(icu,"ucsdet_setText"));
    auto all = reinterpret_cast<const void** (*)(void*,int32_t*,Err*)>(GetProcAddress(icu,"ucsdet_detectAll"));
    auto name = reinterpret_cast<const char* (*)(const void*,Err*)>(GetProcAddress(icu,"ucsdet_getName"));
    auto confidence = reinterpret_cast<int32_t (*)(const void*,Err*)>(GetProcAddress(icu,"ucsdet_getConfidence"));
    if (!open || !close || !set || !all || !name || !confidence) return out;
    Err err = 0;
    auto detector = open(&err);
    if (!detector) return out;
    set(detector,reinterpret_cast<const char*>(sample.ptr()),int32_t(sample.size()),&err);
    int32_t n = 0;
    auto list = all(detector,&n,&err);
    for (int i=0; list && err<=0 && i<n && i<64; ++i) {
        auto key = name(list[i],&err);
        auto value = confidence(list[i],&err);
        if (key && err<=0) out[String(key)] = value;
    }
    close(detector);
    return out;
}

void PcvrSource::_bind_methods() {
    ClassDB::bind_method(D_METHOD("open", "url", "headers", "proxy"), &PcvrSource::open);
    ClassDB::bind_method(D_METHOD("size"), &PcvrSource::size);
    ClassDB::bind_method(D_METHOD("read", "offset", "count"), &PcvrSource::read);
    ClassDB::bind_method(D_METHOD("failure"), &PcvrSource::failure);
    ClassDB::bind_method(D_METHOD("close"), &PcvrSource::close);
}

bool PcvrSource::open(String url, String headers, String proxy) {
    {
        std::lock_guard<std::mutex> lock(gate);
        if (closed) return false;
        reader.reset(new PcvrReader(url, headers, proxy));
    }
    length = reader->seek(0, AVSEEK_SIZE);
    return length > 0;
}

const PcvrSource::Block *PcvrSource::block(int64_t at) {
    Block *oldest = nullptr;
    for (auto &b : blocks) {
        if (b.at == at) { b.used = ++turn; return &b; }
        if (!oldest || b.used < oldest->used) oldest = &b;
    }
    const int64_t count = std::min<int64_t>(BLOCK, length - at);
    PackedByteArray data;
    data.resize(count);
    for (int attempt = 0; attempt < 3; ++attempt) {
        for (int waited = 0; waited < 300 * attempt; waited += 50) {
            {
                std::lock_guard<std::mutex> lock(gate);
                if (closed) return nullptr;
            }
            std::this_thread::sleep_for(std::chrono::milliseconds(50));
        }
        int64_t have = 0;
        if (reader->seek(at, SEEK_SET) != at) have = -1;
        while (have >= 0 && have < count) {
            const int got = reader->read(data.ptrw() + have, int(count - have));
            if (got == AVERROR_EXIT) return nullptr;
            if (got <= 0) break;
            have += got;
        }
        if (have == count) {
            if (blocks.size() < KEPT) { blocks.emplace_back(); oldest = &blocks.back(); }
            *oldest = { at, ++turn, data };
            return oldest;
        }
        const int status = reader->status();
        if (status >= 400 && status < 500 && status != 408 && status != 429) break;
    }
    return nullptr;
}

PackedByteArray PcvrSource::read(int64_t offset, int64_t count) {
    PackedByteArray result;
    if (!reader || offset < 0 || count <= 0 || count > 4 * 1024 * 1024 || offset > length - count) return result;
    result.resize(count);
    for (int64_t done = 0; done < count;) {
        const int64_t at = (offset + done) / BLOCK * BLOCK;
        const Block *b = block(at);
        if (!b) return PackedByteArray();
        const int64_t from = offset + done - at, n = std::min(count - done, b->data.size() - from);
        memcpy(result.ptrw() + done, b->data.ptr() + from, n);
        done += n;
    }
    return result;
}

Dictionary PcvrSource::failure() const {
    Dictionary told;
    if (reader && reader->status() >= 400) { told["status"] = reader->status(); told["refusal"] = reader->refusal(); }
    if (reader && reader->fault()) told["fault"] = reader->fault();
    return told;
}

void PcvrSource::close() {
    std::lock_guard<std::mutex> lock(gate);
    closed = true;
    if (reader) reader->interrupt(true);
}
