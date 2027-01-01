# Called by JNI through GetMethodID, including when the consuming APK uses R8.
# Kuromoji resolves its dictionary relative to Tokenizer.class's package.
-keepnames class com.atilika.kuromoji.ipadic.Tokenizer
-keepclassmembers class org.vrpassthroughplayer.plugin.UsbStorage$PartitionReader {
    public int read(long, byte[]);
}
-keep class org.vrpassthroughplayer.plugin.UsbFsNative { *; }
-keep class org.vrpassthroughplayer.plugin.NarrationNative { *; }
-keep class org.vrpassthroughplayer.plugin.NativePlaybackProxy {
    public static java.lang.String forInput(java.lang.String);
}
-keep class org.vrpassthroughplayer.plugin.ListeningNative { *; }
-keep class org.vrpassthroughplayer.plugin.LiveCaptionNative { *; }
-keep class org.vrpassthroughplayer.plugin.ListeningInput { *; }
-keep class org.vrpassthroughplayer.plugin.VoiceCloneNative { *; }
-keep class * implements org.vrpassthroughplayer.plugin.VoiceCloneNative$ScanListener { *; }
-keep class org.vrpassthroughplayer.plugin.OriginalClipNative { *; }
-keep class org.vrpassthroughplayer.plugin.PipScreenshotNative { *; }
-keep class org.vrpassthroughplayer.plugin.PipClipNative { *; }
-keep class org.vrpassthroughplayer.plugin.LiveCaptureNative { *; }
-keep class org.vrpassthroughplayer.plugin.TiffPhotoNative { *; }
-keep class org.vrpassthroughplayer.plugin.AirplayNative { *; }
-keep class org.vrpassthroughplayer.plugin.WebBrowserDepthBridge { *; }
-keep class org.vrpassthroughplayer.plugin.PcNative { *; }
-keep class org.vrpassthroughplayer.plugin.Ps5Native { *; }
-keep class org.vrpassthroughplayer.plugin.PcHost { *; }
-keep class org.vrpassthroughplayer.plugin.PcSurface { *; }
-keep class org.vrpassthroughplayer.plugin.WebBrowserTextureBridge { public static *; }
# Godot's JavaClassWrapper resolves the browser relight sampler by name.
-keep class org.vrpassthroughplayer.plugin.LayerThumbnail { public static *; }
-keep class * implements org.vrpassthroughplayer.plugin.AirplayNative$Listener { *; }
-keep class org.vrpassthroughplayer.plugin.HdrPhotoNative { *; }
-keep class org.vrpassthroughplayer.plugin.ExtendedImageNative { *; }
-keepclassmembers class * implements org.vrpassthroughplayer.plugin.NarrationNative$Sink {
    public boolean onChunk(long, float[]);
}
-keep class org.vrpassthroughplayer.plugin.PicoInputNative { *; }
-keep class org.vrpassthroughplayer.plugin.ToolboxPico { *; }
-keep class org.vrpassthroughplayer.plugin.WindowPlayerNative { *; }
