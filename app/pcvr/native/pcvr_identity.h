#pragma once
// Who a file is, for reading it only. A folder mounted as a drive (CloudDrive2 and others) looks like a disk of this
// PC, but Windows has no number for its files, or no path to give back. Date and size have to do for those, together
// with the path the caller keeps. Their stamp starts with 24 zeros, which file_identity() in pcvr_io.cpp never gives:
// nothing can be deleted, renamed, moved or replaced with it. Only add_subtitle() puts a new file beside such a film.
#include <windows.h>
#include <cstdio>

struct PcvrReadable {
    char stamp[57] = {};
    bool mounted = false; // such a drive
    const char *why = ""; // why it may not be read
    unsigned long code = 0; // what Windows said, or the attributes
};

inline PcvrReadable pcvr_readable(HANDLE file) {
    PcvrReadable told;
    BY_HANDLE_FILE_INFORMATION info{};
    if (GetFileType(file) != FILE_TYPE_DISK) { told.why = "type"; return told; }
    if (!GetFileInformationByHandle(file, &info)) { told.why = "info"; told.code = GetLastError(); return told; }
    if (info.dwFileAttributes & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DIRECTORY |
                                 FILE_ATTRIBUTE_SYSTEM | FILE_ATTRIBUTE_OFFLINE)) {
        told.why = "attributes";
        told.code = info.dwFileAttributes;
        return told;
    }
    if (info.nNumberOfLinks != 1) { told.why = "links"; told.code = info.nNumberOfLinks; return told; }
    const bool nameless = !GetFinalPathNameByHandleW(file, nullptr, 0, FILE_NAME_NORMALIZED);
    if (nameless) told.code = GetLastError();
    told.mounted = nameless || !(info.nFileIndexHigh || info.nFileIndexLow);
    if (told.mounted) info.dwVolumeSerialNumber = info.nFileIndexHigh = info.nFileIndexLow = 0;
    snprintf(told.stamp, sizeof(told.stamp), "%08lx%08lx%08lx%08lx%08lx%08lx%08lx", info.dwVolumeSerialNumber,
             info.nFileIndexHigh, info.nFileIndexLow, info.ftLastWriteTime.dwHighDateTime,
             info.ftLastWriteTime.dwLowDateTime, info.nFileSizeHigh, info.nFileSizeLow);
    return told;
}
