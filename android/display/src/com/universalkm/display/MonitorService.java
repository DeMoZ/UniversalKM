package com.universalkm.display;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.Presentation;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.hardware.display.DisplayManager;
import android.graphics.SurfaceTexture;
import android.media.MediaCodec;
import android.media.MediaCodecInfo;
import android.media.MediaCodecList;
import android.media.MediaFormat;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.widget.FrameLayout;
import java.util.ArrayList;
import java.util.List;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.util.Log;
import android.view.Display;
import android.view.View;
import android.view.WindowManager;

public class MonitorService extends Service {
    private static final String TAG = "UKMMonitor";
    private static final String CHANNEL = "monitor";
    private Presentation presentation;
    private DisplayManager displays;
    private final List<MediaCodec> codecs = new ArrayList<>();
    private final DisplayManager.DisplayListener listener = new DisplayManager.DisplayListener() {
        @Override public void onDisplayAdded(int id) { Log.i(TAG, "onDisplayAdded " + id); }
        @Override public void onDisplayRemoved(int id) {
            Log.i(TAG, "onDisplayRemoved " + id);
            if (presentation != null && presentation.getDisplay().getDisplayId() == id) stopSelf();
        }
        @Override public void onDisplayChanged(int id) { Log.i(TAG, "onDisplayChanged " + id); }
    };

    @Override public IBinder onBind(Intent intent) { return null; }

    @Override public int onStartCommand(Intent intent, int flags, int startId) {
        NotificationManager nm = getSystemService(NotificationManager.class);
        nm.createNotificationChannel(new NotificationChannel(CHANNEL, "Monitor", NotificationManager.IMPORTANCE_LOW));
        Notification n = new Notification.Builder(this, CHANNEL)
                .setSmallIcon(android.R.drawable.ic_menu_gallery)
                .setContentTitle("UniversalKM monitor spike")
                .build();
        startForeground(1, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK);
        displays = (DisplayManager) getSystemService(Context.DISPLAY_SERVICE);
        displays.registerDisplayListener(listener, new Handler(Looper.getMainLooper()));
        Display[] list = displays.getDisplays(DisplayManager.DISPLAY_CATEGORY_PRESENTATION);
        Log.i(TAG, "presentation displays: " + list.length);
        if (list.length == 0) { Log.w(TAG, "no presentation display"); return START_NOT_STICKY; }
        if (presentation == null) {
            presentation = new Presentation(this, list[0]);
            presentation.getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                    | WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE | WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE);
            String probe = intent == null ? null : intent.getStringExtra("probe");
            FrameLayout root = new FrameLayout(presentation.getContext());
            root.addView(new Pattern(presentation.getContext()));
            if (probe != null) {
                SurfaceView sv = new SurfaceView(presentation.getContext());
                root.addView(sv, new FrameLayout.LayoutParams(64, 64));
                sv.getHolder().addCallback(new SurfaceHolder.Callback() {
                    @Override public void surfaceCreated(SurfaceHolder h) { runProbe(probe, h.getSurface()); }
                    @Override public void surfaceChanged(SurfaceHolder h, int f, int w, int hh) { }
                    @Override public void surfaceDestroyed(SurfaceHolder h) { }
                });
            }
            presentation.setContentView(root);
            try { presentation.show(); Log.i(TAG, "presentation shown on display " + list[0].getDisplayId()); }
            catch (RuntimeException e) { Log.e(TAG, "show failed", e); stopSelf(); }
        }
        return START_NOT_STICKY;
    }

    private void runProbe(String probe, Surface target) {
        for (MediaCodecInfo info : new MediaCodecList(MediaCodecList.REGULAR_CODECS).getCodecInfos()) {
            if (info.isEncoder()) continue;
            try {
                MediaCodecInfo.CodecCapabilities caps = info.getCapabilitiesForType("video/avc");
                Log.i(TAG, "probe decoder " + info.getName() + " maxInstances=" + caps.getMaxSupportedInstances()
                        + " hw=" + info.isHardwareAccelerated() + " perf=" + caps.getVideoCapabilities().getSupportedPerformancePoints());
            } catch (IllegalArgumentException ignored) { }
        }
        String[] parts = probe.split(",");
        for (int i = 0; i < parts.length; i++) {
            String[] wh = parts[i].split("x");
            int w = Integer.parseInt(wh[0]), h = Integer.parseInt(wh[1]);
            Surface surface = i == 0 ? target : new Surface(new SurfaceTexture(100 + i));
            int[][] steps = i == 0 ? new int[][] {{w, h}, {1920, 1200}, {1280, 800}} : new int[][] {{w, h}};
            for (int[] st : steps) {
                if (startDecoder(st[0], st[1], surface, i)) break;
            }
        }
    }

    private boolean startDecoder(int w, int h, Surface surface, int index) {
        MediaCodec c = null;
        try {
            MediaFormat f = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, w, h);
            f.setInteger(MediaFormat.KEY_LOW_LATENCY, 1);
            c = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_VIDEO_AVC);
            c.configure(f, surface, null, 0);
            c.start();
            codecs.add(c);
            Log.i(TAG, "probe " + index + " " + w + "x" + h + " OK codec=" + c.getName());
            return true;
        } catch (MediaCodec.CodecException e) {
            Log.w(TAG, "probe " + index + " " + w + "x" + h + " FAIL CodecException recoverable=" + e.isRecoverable()
                    + " code=" + e.getErrorCode() + " insufficient=" + (e.getErrorCode() == MediaCodec.CodecException.ERROR_INSUFFICIENT_RESOURCE)
                    + " " + e.getDiagnosticInfo());
        } catch (RuntimeException | java.io.IOException e) {
            Log.w(TAG, "probe " + index + " " + w + "x" + h + " FAIL " + e);
        }
        if (c != null) { try { c.release(); } catch (RuntimeException ignored) { } }
        return false;
    }

    @Override public void onDestroy() {
        for (MediaCodec c : codecs) { try { c.stop(); c.release(); } catch (RuntimeException ignored) { } }
        codecs.clear();
        if (displays != null) displays.unregisterDisplayListener(listener);
        if (presentation != null) { presentation.dismiss(); presentation = null; }
        super.onDestroy();
    }

    private static final class Pattern extends View {
        private final Paint paint = new Paint();
        private long frame;
        Pattern(Context c) { super(c); paint.setTextSize(64); paint.setAntiAlias(true); }
        @Override protected void onDraw(Canvas canvas) {
            int w = getWidth(), h = getHeight();
            canvas.drawColor(Color.BLACK);
            paint.setColor(Color.rgb(0, 160, 255));
            int x = (int) ((frame * 12) % Math.max(1, w - 80));
            canvas.drawRect(x, 0, x + 80, h, paint);
            paint.setColor(Color.WHITE);
            canvas.drawText("UKM monitor spike  " + w + " x " + h + "  frame " + frame, 40, h / 2f, paint);
            frame++;
            postInvalidateOnAnimation();
        }
    }
}
