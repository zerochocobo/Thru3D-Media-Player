package com.godot.game;

import android.content.Context;
import android.os.Build;
import android.system.ErrnoException;
import android.system.Os;
import android.util.Log;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

final class YvrOpenXR {
    private YvrOpenXR() {}

    static boolean isSupportedDevice(String maker, String brand, String model) {
        // ALVR also checks these two manufacturer names before it creates the XR instance.
        if (isVendor(maker) || isVendor(brand)) return true;
        String name = model == null ? "" : model.trim().replace(" ", "");
        return "YVR1".equalsIgnoreCase(name) || "YVR2".equalsIgnoreCase(name)
                || "PFDMMR".equalsIgnoreCase(name) || "PlayForDreamMR".equalsIgnoreCase(name);
    }

    private static boolean isVendor(String value) {
        return "YVR".equalsIgnoreCase(value) || "Play For Dream".equalsIgnoreCase(value);
    }

    static void preload(Context context) {
        if (!isSupportedDevice(Build.MANUFACTURER, Build.BRAND, Build.MODEL)) return;
        String loader = "system";
        try {
            System.load(stage(context.getPackageCodePath(), context.getCodeCacheDir()).toString());
            loader = "sdk";
        } catch (IOException | SecurityException | UnsatisfiedLinkError error) {
            Log.w("Thru3D", "YVR SDK unavailable; trying the system OpenXR loader", error);
        }
        try {
            Os.setenv("THRU3D_YVR_OPENXR", loader, true);
            Log.i("Thru3D", "Play For Dream OpenXR: model=" + Build.MODEL + ", loader=" + loader);
        } catch (ErrnoException error) {
            Log.e("Thru3D", "Could not pass YVR device selection to the engine", error);
        }
    }

    // Only the installed, signed APK supplies library bytes. Keep the 4 KiB ELF out of lib/
    // so newer headsets retain the standard distribution's 16 KiB native-library alignment.
    static Path stage(String apk, File cache) throws IOException {
        try (ZipFile zip = new ZipFile(apk)) {
            ZipEntry sdk = zip.getEntry("assets/yvr-sdk/openxr-loader.bin");
            if (sdk == null) throw new IOException("YVR SDK asset missing");
            Path directory = Files.createDirectories(cache.toPath().resolve("yvr-openxr-" + Long.toHexString(sdk.getCrc())));
            Path library = directory.resolve("libthru3d_yvr_openxr.so");
            if (Files.isRegularFile(library) && Files.size(library) == sdk.getSize()) return library;

            Path temporary = Files.createTempFile(directory, "loader-", ".tmp");
            try (InputStream stream = zip.getInputStream(sdk)) {
                if (Files.copy(stream, temporary, StandardCopyOption.REPLACE_EXISTING) != sdk.getSize()
                        || !temporary.toFile().setReadOnly()) throw new IOException("Could not prepare the complete YVR SDK");
                Files.move(temporary, library, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
            } finally {
                Files.deleteIfExists(temporary);
            }
            return library;
        }
    }
}
