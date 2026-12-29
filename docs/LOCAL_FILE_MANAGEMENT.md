# Local file operations

With file management enabled, you can assign controller shortcuts for deletion and undo. Both are unassigned by default. When you delete a local or SMB video or photo this way, the player moves it to Deleted and advances to the next item. Use undo or restore it from Deleted. You can also select several files to move to another folder. Regular browsing hides folders whose names start with a dot.

Local deletion/tree deletion/rename keep identity, no-follow traversal and no-replace rules. Android native code opens ancestor directory handles with `O_PATH | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC`: search permission is enough for traversal; the final operation still requires actual write permission. Errors distinguish denied access from other failures without logging private filenames/paths.

`tests/native/media_delete_test.cpp` includes production `native/rvm/media_delete.cpp`; `media_delete_host/jni.h` replaces only the JNI byte-array boundary. Compile with a Linux C++17 compiler and `-I tests/native/media_delete_host`, then pass a disposable output directory on a filesystem enforcing POSIX permissions. Run as an unprivileged user; WSL root can use `setpriv --reuid=65534 --regid=65534 --clear-groups`. Keep executables/reports in `build/output/`. The fixture creates/removes only its own `media-delete-XXXXXX` subtree; never supply user media as test data.

Host checks cover search-only ancestors, UTF-8, files/directories, symlink escape, parent traversal, retained write protection, no-replace and descriptor cleanup. They do not establish Android SELinux/FUSE or headset acceptance.

0.16.3 improves mounted-volume discovery, permission-aware fallback and typed document-provider transport failure handling. A grant is not proof that every provider can transfer a readable descriptor. Some PICO OS/provider routes remain incompatible; system eject followed by the app's retry can allow an app-managed route on tested combinations, without guaranteeing every filesystem/device. The in-app Stop action releases this application's USB readers/connections only; use system controls for actual eject/unmount. Caller data, provider descriptors and personal volume records are never part of public source.

应用内“停止访问”只释放本应用读者／连接，不是系统卸载。部分PICO服务商问题仍未根治，系统弹出后重试仅为兼容组合的绕行，不承诺全部文件系统／设备可用。

## Copy to a network destination

Select local files, choose **Copy** and select an SMB share or a connected account on 115 Open, 115 Client, Baidu Netdisk, Aliyun Drive, 123 Cloud Drive, OneDrive or WebDAV. Choose an existing folder or create one at the destination. The destination account must allow writes. The local originals stay in place.

## Selection and USB access

Select all applies to eligible files in the current filtered folder. It skips folders and includes only loaded cloud items. Hold for two seconds to confirm a batch deletion. You can stop remaining operations. Recoverable local and SMB files move to Deleted by default and continue to occupy space. Windows uses its Recycle Bin for local files.

With write permission on system-mounted USB storage, you can rename files and permanently delete files or folders. Select the drive again if the old grant is read-only. Drives managed directly by the player still use read-only access.
