#include <jni.h>
#include <unistd.h>
#include <cerrno>
#include <string>
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/syscall.h>

// Directory handles are used only for path resolution, never enumeration. Android
// allows searching system ancestors such as / and /storage but denies reading
// them, even with all-files access. O_PATH preserves the no-follow directory walk
// without requesting that unrelated read permission (supported since API 21).
static constexpr int directoryHandleFlags = O_PATH | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC;

static std::string bytes(JNIEnv* env, jbyteArray source) {
    if (!source) return {};
    const jsize length = env->GetArrayLength(source);
    if (length < 0 || length > 4096) return {};
    std::string value(static_cast<size_t>(length), '\0');
    if (length) env->GetByteArrayRegion(source, 0, length, reinterpret_cast<jbyte*>(&value[0]));
    return value;
}

// Resolve every parent with openat + O_NOFOLLOW. A swapped directory cannot redirect deletion
// into another tree. unlinkat never traverses a link and removes directories only when empty.
extern "C" JNIEXPORT jint JNICALL
Java_org_vrpassthroughplayer_plugin_NativeMediaDelete_removeAt(JNIEnv* env, jobject, jbyteArray root,
                                                            jbyteArray relative, jboolean directory) {
    std::string base = bytes(env, root), child = bytes(env, relative);
    if (env->ExceptionCheck() || base.empty() || base[0] != '/' || base.find('\0') != std::string::npos ||
        child.find('\0') != std::string::npos || (!child.empty() && child[0] == '/')) return EINVAL;
    std::string path = base + (child.empty() ? "" : "/" + child);
    int parent = ::open("/", directoryHandleFlags);
    if (parent < 0) return errno;
    size_t start = 1;
    while (true) {
        size_t end = path.find('/', start);
        std::string part = path.substr(start, end == std::string::npos ? end : end - start);
        if (part.empty() || part == "." || part == "..") { ::close(parent); return EINVAL; }
        if (end == std::string::npos) {
            int result = ::unlinkat(parent, part.c_str(), directory ? AT_REMOVEDIR : 0);
            int error = result == 0 ? 0 : errno;
            ::close(parent); return error;
        }
        int next = ::openat(parent, part.c_str(), directoryHandleFlags);
        int error = errno;
        ::close(parent);
        if (next < 0) return error;
        parent = next; start = end + 1;
    }
}

extern "C" JNIEXPORT jint JNICALL
Java_org_vrpassthroughplayer_plugin_NativeMediaDelete_unlink(JNIEnv* env, jobject, jbyteArray path) {
    if (!path) return EINVAL;
    const jsize length = env->GetArrayLength(path);
    if (length <= 0 || length > 4096) return EINVAL;
    std::string value(static_cast<size_t>(length), '\0');
    env->GetByteArrayRegion(path, 0, length, reinterpret_cast<jbyte*>(&value[0]));
    if (env->ExceptionCheck()) return EINVAL;
    if (value.find('\0') != std::string::npos || value[0] != '/') return EINVAL;
    jbyteArray empty = env->NewByteArray(0);
    if (!empty) return ENOMEM;
    int result = Java_org_vrpassthroughplayer_plugin_NativeMediaDelete_removeAt(env, nullptr, path, empty, false);
    env->DeleteLocalRef(empty);
    return result;
}

#ifndef MEDIA_DELETE_RENAMEAT2
#define MEDIA_DELETE_RENAMEAT2(fd, from, to, flags) ::syscall(SYS_renameat2, fd, from, fd, to, flags)
#endif

// Linux RENAME_NOREPLACE=1 never replaces a concurrently created destination. Android's
// shared storage (/storage/emulated, FUSE since Android 11) rejects every renameat2 flag
// with EINVAL, and old kernels lack the call: there, refuse an existing destination and
// fall back to a plain rename (the caller has already checked the destination is free).
static int renameNoReplace(int fd, const char* from, const char* to) {
    if (MEDIA_DELETE_RENAMEAT2(fd, from, to, 1) == 0) return 0;
    int error = errno;
    if (error != EINVAL && error != ENOSYS) return error;
    struct stat existing;
    if (::fstatat(fd, to, &existing, AT_SYMLINK_NOFOLLOW) == 0) return EEXIST;
    if (errno != ENOENT) return errno;
    return ::renameat(fd, from, fd, to) == 0 ? 0 : errno;
}

extern "C" JNIEXPORT jint JNICALL
Java_org_vrpassthroughplayer_plugin_NativeMediaDelete_renameAt(JNIEnv* env, jobject, jbyteArray parentPath,
                                                            jbyteArray oldName, jbyteArray newName) {
    std::string parent = bytes(env, parentPath), from = bytes(env, oldName), to = bytes(env, newName);
    if (env->ExceptionCheck() || parent.empty() || parent[0] != '/' || from.empty() || to.empty() ||
        from.find_first_of("/\0", 0, 2) != std::string::npos || to.find_first_of("/\0", 0, 2) != std::string::npos ||
        from == "." || from == ".." || to == "." || to == ".." || parent.find('\0') != std::string::npos) return EINVAL;
    int fd = ::open("/", directoryHandleFlags);
    size_t start = 1;
    while (fd >= 0 && start < parent.size()) {
        size_t end = parent.find('/', start);
        std::string part = parent.substr(start, end == std::string::npos ? end : end - start);
        if (part.empty() || part == "." || part == "..") { ::close(fd); return EINVAL; }
        int next = ::openat(fd, part.c_str(), directoryHandleFlags);
        int error = errno; ::close(fd);
        if (next < 0) return error;
        fd = next;
        if (end == std::string::npos) break;
        start = end + 1;
    }
    if (fd < 0) return errno;
    int error = renameNoReplace(fd, from.c_str(), to.c_str());
    ::close(fd); return error;
}
