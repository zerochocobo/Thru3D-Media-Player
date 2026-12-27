package org.vrpassthroughplayer.plugin

import java.nio.file.AccessDeniedException
import java.nio.file.DirectoryIteratorException
import java.nio.file.NoSuchFileException

internal object LocalStorageReadPolicy {
    data class Failure(val state: String, val message: String)
    // Every app's own files. Since Android 11 no other app may list these, whatever it was granted.
    private val appFolders = Regex("/storage/(?:emulated/\\d+|[^/]+)/Android/(?:data|obb)(?:/.*)?", RegexOption.IGNORE_CASE)
    fun systemProtected(path: String, sdk: Int): Boolean = sdk >= 30 && appFolders.matches(path)

    fun failure(error: Exception, removable: Boolean, allFiles: Boolean, path: String = "", sdk: Int = 0): Failure {
        val cause = if (error is DirectoryIteratorException) error.cause else error
        val denied = cause is AccessDeniedException || cause is SecurityException
        return when {
            denied && systemProtected(path, sdk) -> Failure("error", SYSTEM_PROTECTED)
            denied && removable -> Failure("denied", "STORAGE_FOLDER_ACCESS_NEEDED")
            denied && !allFiles -> Failure("denied", "ALL_FILES_ACCESS_NEEDED")
            cause is NoSuchFileException -> Failure("error", "Storage device unavailable")
            else -> Failure("error", "Storage folder could not be read")
        }
    }

    const val SYSTEM_PROTECTED = "System-protected folder; move the files to Download or Movies"
}
