#include "pcvr_io.h"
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
#include <algorithm>
#include <condition_variable>
#include <mutex>
#include <thread>
#include <shellapi.h>
#include <shobjidl.h>
#include <shlobj.h>
#pragma comment(lib,"shell32.lib")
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

void PcvrStorage::_bind_methods() {
    ClassDB::bind_method(D_METHOD("bitmap_file","path"),&PcvrStorage::bitmap_file);
    ClassDB::bind_method(D_METHOD("style_bitmap","packed","bytes","color","opacity"),&PcvrStorage::style_bitmap);
    ClassDB::bind_method(D_METHOD("browser_pixels","window","child","width","height","epoch"),&PcvrStorage::browser_pixels);
    ClassDB::bind_method(D_METHOD("page_prepare","width","height"),&PcvrStorage::page_prepare);
    ClassDB::bind_method(D_METHOD("page_stage","pixels","width","height"),&PcvrStorage::page_stage);
    ClassDB::bind_method(D_METHOD("page_drop","slot"),&PcvrStorage::page_drop);
    ClassDB::bind_method(D_METHOD("page_present","texture","slot","width","height"),&PcvrStorage::page_present);
    ClassDB::bind_method(D_METHOD("recycle_file","path","expected"),&PcvrStorage::recycle_file);
    ClassDB::bind_method(D_METHOD("limit_depth", "raw", "params"), &PcvrStorage::limit_depth);
    ClassDB::bind_method(D_METHOD("layered_pair", "src", "dest", "raw", "params"), &PcvrStorage::layered_pair);
    ClassDB::bind_method(D_METHOD("release_pair"), &PcvrStorage::release_pair);
    ClassDB::bind_method(D_METHOD("voice_open"), &PcvrStorage::voice_open);
    ClassDB::bind_method(D_METHOD("voice_read"), &PcvrStorage::voice_read);
    ClassDB::bind_method(D_METHOD("voice_opus","input","encode"), &PcvrStorage::voice_opus);
    ClassDB::bind_method(D_METHOD("speaker","requested_percent"), &PcvrStorage::speaker);
    ClassDB::bind_method(D_METHOD("power_status"), &PcvrStorage::power_status);
    ClassDB::bind_method(D_METHOD("decode_photo","bytes"),&PcvrStorage::decode_photo);
    ClassDB::bind_method(D_METHOD("panorama","path","dimensions","area","preview"), &PcvrStorage::panorama);
    ClassDB::bind_method(D_METHOD("file_stamp", "path"), &PcvrStorage::file_stamp);
    ClassDB::bind_method(D_METHOD("save_subtitle", "path", "stamp", "language", "data"), &PcvrStorage::save_subtitle);
    ClassDB::bind_method(D_METHOD("move_file", "path", "expected", "directory", "name"), &PcvrStorage::move_file);
    ClassDB::bind_method(D_METHOD("rename_file", "path", "expected", "name"), &PcvrStorage::rename_file);
    ClassDB::bind_method(D_METHOD("delete_share_file", "path", "expected"), &PcvrStorage::delete_share_file);
    ClassDB::bind_method(D_METHOD("protect", "bytes", "encrypt"), &PcvrStorage::protect);
    ClassDB::bind_method(D_METHOD("connect_share", "root", "user", "password"), &PcvrStorage::connect_share);
    ClassDB::bind_method(D_METHOD("shares", "host"), &PcvrStorage::shares);
    ClassDB::bind_method(D_METHOD("file_servers"), &PcvrStorage::file_servers);
    ClassDB::bind_method(D_METHOD("network_link"), &PcvrStorage::network_link);
    ClassDB::bind_method(D_METHOD("detect_encoding","sample"), &PcvrStorage::detect_encoding);
    ClassDB::bind_method(D_METHOD("request", "url", "headers", "method", "body", "proxy"), &PcvrStorage::request, DEFVAL(String()));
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

// Keep the movie open during export. Only a new sibling SRT can be created.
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
    if (file_identity(movie) == stamp && full.size() > 7 && full[5] == L':' &&
            GetDriveTypeW(full.substr(4, 3).c_str()) != DRIVE_REMOTE &&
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
    Handle session, connection, request;
    wstring path, headers;
    bool tls = false;
    int64_t cursor = 0, length = -1;
    DWORD code = 0;

    Impl(String url, String fields, String proxy) {
        wstring target = wide(url);
        headers = wide(fields);
        URL_COMPONENTS parts{};
        parts.dwStructSize = sizeof(parts);
        parts.dwHostNameLength = parts.dwUrlPathLength = parts.dwExtraInfoLength = DWORD(-1);
        parts.dwUserNameLength = parts.dwPasswordLength = DWORD(-1);
        if (!WinHttpCrackUrl(target.c_str(), 0, 0, &parts) || parts.dwUserNameLength || parts.dwPasswordLength ||
                (parts.nScheme != INTERNET_SCHEME_HTTPS && parts.nScheme != INTERNET_SCHEME_HTTP)) return;
        tls = parts.nScheme == INTERNET_SCHEME_HTTPS;
        wstring host(parts.lpszHostName, parts.dwHostNameLength);
        path = parts.dwUrlPathLength ? wstring(parts.lpszUrlPath, parts.dwUrlPathLength) : L"/";
        if (parts.dwExtraInfoLength) path.append(parts.lpszExtraInfo, parts.dwExtraInfoLength);
        const auto route = wide(proxy); // Already selected for this URL by shared ProxyPolicy.
        if (!route.empty() && (route.size()>300 || route.find_first_of(L";/@= \t\r\n")!=wstring::npos)) return;
        session.reset(WinHttpOpen(L"Thru3D PCVR", route.empty() ? WINHTTP_ACCESS_TYPE_NO_PROXY : WINHTTP_ACCESS_TYPE_NAMED_PROXY,
            route.empty() ? nullptr : route.c_str(), nullptr, 0));
        if (!session.ptr || !WinHttpSetTimeouts(session.ptr, 4000, 5000, 8000, 10000)) return;
        connection.reset(WinHttpConnect(session.ptr, host.c_str(), parts.nPort, 0));
    }

    bool send(const wchar_t *method, const wstring &extra, const char *data = nullptr, DWORD count = 0) {
        if (!connection.ptr) return false;
        request.reset(WinHttpOpenRequest(connection.ptr, method, path.c_str(), nullptr, nullptr, nullptr,
            WINHTTP_FLAG_ESCAPE_DISABLE | (tls ? WINHTTP_FLAG_SECURE : 0)));
        DWORD disabled = WINHTTP_DISABLE_REDIRECTS | WINHTTP_DISABLE_COOKIES | WINHTTP_DISABLE_AUTHENTICATION;
        if (!request.ptr || !WinHttpSetOption(request.ptr, WINHTTP_OPTION_DISABLE_FEATURE, &disabled, sizeof(disabled))) return false;
        auto h = headers + extra;
        DWORD bytes = sizeof(code);
        return WinHttpSendRequest(request.ptr, h.c_str(), DWORD(h.size()), (void *)data, count, count, 0)
            && WinHttpReceiveResponse(request.ptr, nullptr)
            && WinHttpQueryHeaders(request.ptr, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                    nullptr, &code, &bytes, nullptr);
    }

    bool range() {
        if (!send(L"GET", L"Range: bytes=" + std::to_wstring(cursor) + L"-\r\n")) return false;
        wchar_t text[128]{};
        DWORD bytes = sizeof(text);
        long long first = -1, last = -1, size = -1;
        if (code == 206) {
            if (!WinHttpQueryHeaders(request.ptr, WINHTTP_QUERY_CONTENT_RANGE, nullptr, text, &bytes, nullptr) ||
                    swscanf_s(text, L"bytes %lld-%lld/%lld", &first, &last, &size) != 3 ||
                    first != cursor || last < first || last >= size) return false;
        } else if (code != 200 || cursor != 0 ||
                !WinHttpQueryHeaders(request.ptr, WINHTTP_QUERY_CONTENT_LENGTH, nullptr, text, &bytes, nullptr) ||
                swscanf_s(text, L"%lld", &size) != 1) return false;
        if (size <= cursor || (length != -1 && size != length)) return false;
        length = size;
        return true;
    }
};

PcvrReader::PcvrReader(String url, String headers, String proxy) : state(new Impl(url, headers, proxy)) {}
PcvrReader::~PcvrReader() = default;

int PcvrReader::read(uint8_t *buffer, int count) {
    auto &s = *state;
    if (s.length >= 0 && s.cursor >= s.length) return AVERROR_EOF;
    for (int attempt = 0; attempt < 2; ++attempt) {
        if (!s.request.ptr && !s.range()) {
            s.request.reset();
            return AVERROR(EIO);
        }
        DWORD got = 0;
        if (WinHttpReadData(s.request.ptr, buffer, DWORD(std::min<int64_t>(s.length - s.cursor, count)), &got) && got) {
            s.cursor += got;
            return int(got);
        }
        s.request.reset();
    }
    return AVERROR(EIO);
}

int64_t PcvrReader::seek(int64_t offset, int whence) {
    auto &s = *state;
    whence &= ~AVSEEK_FORCE;
    if (s.length < 0 && !s.range()) {
        s.request.reset();
        return AVERROR(EIO);
    }
    if (whence == AVSEEK_SIZE) return s.length;
    int64_t base = whence == SEEK_SET ? 0 : whence == SEEK_CUR ? s.cursor : whence == SEEK_END ? s.length : -1;
    if (base < 0 || offset < -base || offset > s.length - base) return AVERROR(EINVAL);
    if (s.cursor != base + offset) s.request.reset();
    return s.cursor = base + offset;
}

Dictionary PcvrStorage::request(String url, String headers, String method, String body, String proxy) {
    Dictionary result;
    bool unstar = method == "DELETE" && url.contains("/FavoriteItems/") &&
                  !url.contains("?") && !url.contains("#") && body.is_empty();
    if (method != "GET" && method != "POST" && method != "PROPFIND" && !unstar) return result;
    PcvrReader::Impl http(url, headers, proxy);
    auto bytes = body.utf8();
    if (!http.send(wide(method).c_str(), L"", bytes.get_data(), bytes.length())) return result;
    result["code"] = int(http.code);
    if (http.code / 100 != 2) return result;
    PackedByteArray output;
    DWORD got = 0;
    do {
        int used = output.size();
        if (used >= 16777216 || output.resize(used + 65536) != OK ||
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
