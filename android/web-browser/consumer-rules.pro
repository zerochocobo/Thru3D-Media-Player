-keep class org.vrpassthroughplayer.plugin.WebBrowserSurfaceBridge { public static *; }
-keep class org.vrpassthroughplayer.plugin.WebBrowserLayerNative { public static *; }
-keep class org.vrpassthroughplayer.plugin.GeckoLoginSurfaceBridge { public static *; }
# Native code finds acquire, release and clear by name; the engine's class is reached by reflection.
-keep class org.vrpassthroughplayer.plugin.WebVrNative { public static *; private static *; }
-keep class org.mozilla.gecko.gfx.GeckoSurfaceTexture { public *; }
