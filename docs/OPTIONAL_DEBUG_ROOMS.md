# Optional Debug co-watch source

Co-watch is Debug-only experimental source, not a feature advertised for Release 0.19.15. Main/scene-recovery references require its scripts, so those and the vendored Tube scripts are included. Tube retains its original MIT copyright/license. Internal vendor README and development/probe records are not copied.

Native support comes from the Godot [webrtc-native project](https://github.com/godotengine/webrtc-native). This export does not distribute its Android/Windows binaries or extension descriptor. Upstream/component notices are retained in app/godot/addons/webrtc_native. Prepared inputs are listed below for correspondence, not as a promise that an arbitrary upstream build matches these bytes. Supply/rebuild compatible inputs separately before enabling this scaffold; Release packaging excludes the directory.

| Optional input | Bytes | SHA-256 |
| --- | ---: | --- |
| app/godot/addons/webrtc_native/webrtc_native.gdextension | 372 | 1131df1894f93b5ed9daa1711c22e36a0bbad744b2c4750c40688679f6e51839 |
| app/godot/addons/webrtc_native/lib/libwebrtc_native.android.template_debug.arm64.so | 3389864 | 672905fc3e090a7dd43e27b3d1bd6a1743ad4148f21ae93e99a2330a7e104123 |
| app/godot/addons/webrtc_native/lib/libwebrtc_native.windows.template_debug.x86_64.dll | 4052992 | 0faff9c71966de25c09b6959d2b436c62452c661498de8f0bf85f5ece0cb32cd |

Production room endpoints are replaced with two loopback examples; supply your own compatible signaling service configuration. Private room-server deployment files, TURN credentials, session identities, scene/user transfers and machine temporary DLLs are excluded. Availability additionally checks for the separately supplied descriptor before probing WebRTC, so a source checkout without that optional input stays unavailable. These public-only adaptations do not enable co-watch in Release or alter the shipped Release viewing logic. Native/library installation and real-network room acceptance were not performed during this synchronization.
