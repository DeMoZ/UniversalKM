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
            presentation.setContentView(new Pattern(presentation.getContext()));
            try { presentation.show(); Log.i(TAG, "presentation shown on display " + list[0].getDisplayId()); }
            catch (RuntimeException e) { Log.e(TAG, "show failed", e); stopSelf(); }
        }
        return START_NOT_STICKY;
    }

    @Override public void onDestroy() {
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
