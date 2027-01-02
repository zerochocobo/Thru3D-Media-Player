package org.vrpassthroughplayer.plugin;

import android.content.Context;
import android.content.ContextWrapper;
import android.content.res.AssetManager;
import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileReader;
import java.io.RandomAccessFile;
import java.lang.reflect.Field;
import java.nio.ByteBuffer;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Feeds the player's own AirplayCaptions as a mirrored screen does: 44.1 kHz stereo, 480 frames at a time, on the
 * clock. Run by tools/Test-LiveCaptionsDevice.py through app_process: nothing is installed and no window opens.
 *   LiveCaptionsProbe <folder> <language>=<name>.pcm...
 * Prints tab-separated lines; what was said is the caller's to keep private.
 */
public final class LiveCaptionsProbe {
    private static final int RATE = 44100, FRAMES = 480, FRAME_BYTES = 4;

    private static final class Fixture extends ContextWrapper {
        private final File files;
        private final AssetManager assets;
        Fixture(File files, String archive) throws Exception {
            super(null);
            this.files = files;
            assets = AssetManager.class.getDeclaredConstructor().newInstance();
            AssetManager.class.getMethod("addAssetPath", String.class).invoke(assets, archive);
        }
        @Override public File getFilesDir() { return files; }
        @Override public AssetManager getAssets() { return assets; }
    }

    private static long memory(String name) throws Exception {
        try (BufferedReader reader = new BufferedReader(new FileReader("/proc/self/status"))) {
            for (String line; (line = reader.readLine()) != null; )
                if (line.startsWith(name + ":")) return Long.parseLong(line.replaceAll("\\D", "")) / 1024;
        }
        return -1;
    }

    private static Object peek(AirplayCaptions captions, String name) throws Exception {
        Field field = AirplayCaptions.class.getDeclaredField(name);
        field.setAccessible(true);
        return field.get(captions);
    }

    private static String await(AirplayCaptions captions, long limit) throws Exception {
        for (long end = System.currentTimeMillis() + limit; System.currentTimeMillis() < end; Thread.sleep(5)) {
            String state = new JSONObject(captions.status()).getString("state");
            if (!state.equals("preparing")) return state;
        }
        return "timeout";
    }

    private static void play(AirplayCaptions captions, File file) throws Exception {
        String name = file.getName();
        ByteBuffer packet = ByteBuffer.allocateDirect(FRAMES * FRAME_BYTES);
        byte[] bytes = new byte[FRAMES * FRAME_BYTES];
        Object lock = peek(captions, "lock");
        ByteArrayOutputStream unread = (ByteArrayOutputStream) peek(captions, "audio");
        long sequence = new JSONObject(captions.status()).getLong("sequence"), cpu = android.os.Process.getElapsedCpuTime();
        int fullest = 0, lost = 0, lines = 0;
        long sent = 0, start = System.nanoTime(), polled = 0;
        try (RandomAccessFile input = new RandomAccessFile(file, "r")) {
            long total = input.length() / FRAME_BYTES, end = total + RATE * 2; // Two seconds of silence finish the last line.
            while (sent < end) {
                long due = start + sent * 1_000_000_000L / RATE, now = System.nanoTime();
                if (due > now) Thread.sleep((due - now) / 1_000_000, (int) ((due - now) % 1_000_000));
                java.util.Arrays.fill(bytes, (byte) 0);
                if (sent < total) input.readFully(bytes, 0, (int) Math.min(bytes.length, (total - sent) * FRAME_BYTES));
                packet.clear(); packet.put(bytes).flip();
                int before, after;
                synchronized (lock) {
                    before = unread.size();
                    captions.offer(packet, RATE, 2);
                    after = unread.size();
                }
                if (after < before + bytes.length) lost++; // It was full and began anew.
                fullest = Math.max(fullest, after);
                sent += FRAMES;
                if (System.nanoTime() - polled < 100_000_000L) continue; // As often as the player asks.
                polled = System.nanoTime();
                JSONObject status = new JSONObject(captions.status());
                if (!status.getString("state").equals("ready")) throw new IllegalStateException(status.getString("state"));
                if (status.getLong("sequence") == sequence) continue;
                sequence = status.getLong("sequence");
                JSONArray cues = status.getJSONArray("cues");
                for (int i = 0; i < cues.length(); i++, lines++)
                    System.out.println("line\t" + name + "\t" + String.format(java.util.Locale.ROOT, "%.2f", (polled - start) / 1e9) + "\t" + cues.getJSONObject(i).getString("text"));
            }
            System.out.println("clip\t" + name + "\t" + total / RATE + "\tlines\t" + lines + "\tlost\t" + lost + "\tfullest_ms\t" + fullest * 1000L / (RATE * FRAME_BYTES)
                + "\tcpu_ms\t" + (android.os.Process.getElapsedCpuTime() - cpu) + "\trss_mib\t" + memory("VmRSS"));
        }
    }

    public static void main(String[] args) throws Exception {
        final File root = new File(args[0]);
        final Context good = new Fixture(new File(root, "files"), root + "/assets.apk"), damaged = new Fixture(new File(root, "damaged"), root + "/assets.apk");
        final Context[] current = {damaged};
        AirplayCaptions captions = new AirplayCaptions(() -> current[0]);
        System.out.println("check\tunknown language refused\t" + !captions.configure("../en"));
        File wrong = new File(root, "damaged/listening_live/en-ru-uk/encoder.onnx");
        captions.configure("en");
        System.out.println("check\tdamaged model\t" + ("model_missing".equals(await(captions, 30000)) && !wrong.exists()));
        captions.configure("zh");
        System.out.println("check\tno model\t" + "model_missing".equals(await(captions, 30000)));
        current[0] = good;
        System.out.println("memory\tbefore\t" + memory("VmRSS"));
        for (int i = 1; i < args.length; i++) {
            String[] clip = args[i].split("=");
            long began = System.nanoTime();
            captions.configure(clip[0]);
            String state = await(captions, 60000);
            System.out.println("open\t" + clip[0] + "\t" + state + "\t" + (System.nanoTime() - began) / 1_000_000 + "\trss_mib\t" + memory("VmRSS"));
            if (!state.equals("ready")) break;
            play(captions, new File(root, clip[1]));
        }
        captions.configure("");
        Thread.sleep(1500);
        System.out.println("memory\tafter\t" + memory("VmRSS") + "\tpeak\t" + memory("VmHWM"));
        captions.close();
        System.out.println("done");
        System.exit(0);
    }
}
