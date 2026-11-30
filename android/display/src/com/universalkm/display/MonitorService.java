package com.universalkm.display;

import android.app.KeyguardManager;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.Presentation;
import android.app.Service;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.ServiceInfo;
import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.SurfaceTexture;
import android.hardware.display.DisplayManager;
import android.media.MediaCodec;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.PowerManager;
import android.util.Log;
import android.view.Display;
import android.view.Gravity;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.TextView;

import com.universalkm.display.core.MonitorRules;
import com.universalkm.display.core.Protocol;

import java.util.ArrayList;
import java.util.List;

public class MonitorService extends Service implements StreamSession.Host {
    private static final String TAG = "UKMMonitor";
    private static final String CHANNEL = "monitor";
    static final String EXTRA_WIDTH = "width", EXTRA_HEIGHT = "height", EXTRA_NAME = "name";

    private final Handler ui = new Handler(Looper.getMainLooper());
    private final StreamSession stream = new StreamSession(this, Protocol.SOCKET_MONITOR, this);
    private final MonitorRules.Recreations recreations = new MonitorRules.Recreations();
    private final Runnable giveUp = this::stopSelf;
    private DisplayManager displays;
    private Presentation presentation;
    private FrameLayout root;
    private SurfaceView surfaceView;
    private TextView waiting;
    private volatile Surface surface;
    private boolean started;
    private boolean closing;
    private Display display;
    private int displayId = -1;
    private int modeWidth, modeHeight;
    private int streamLong = Integer.MAX_VALUE;
    private String monitorName = "";
    private int wantedWidth, wantedHeight;
    private volatile boolean locked;
    private volatile boolean dexOn;

    private final DisplayManager.DisplayListener listener = new DisplayManager.DisplayListener() {
        @Override public void onDisplayAdded(int id) {}

        @Override public void onDisplayRemoved(int id) {
            if (id != displayId) return;
            Log.i(TAG, "display " + id + " removed");
            endWith(Protocol.END_DISPLAY_REMOVED);
        }

        @Override public void onDisplayChanged(int id) {
            if (id != displayId) return;
            Display d = displays.getDisplay(id);
            if (d == null) return;
            Display.Mode mode = d.getMode();
            int w = mode.getPhysicalWidth(), h = mode.getPhysicalHeight();
            if (w == modeWidth && h == modeHeight) return;
            modeWidth = w;
            modeHeight = h;
            int[] size = MonitorRules.scaleToLongSide(w, h, Math.min(streamLong, MonitorRules.MAX_LONG_SIDE));
            Log.i(TAG, "mode changed to " + w + "x" + h + ", stream " + size[0] + "x" + size[1]);
            applyStreamSize(size[0], size[1]);
            stream.send(Protocol.rotated(size[0], size[1]));
        }
    };

    private final BroadcastReceiver screenReceiver = new BroadcastReceiver() {
        @Override public void onReceive(Context context, Intent intent) {
            refreshState();
        }
    };

    @Override public IBinder onBind(Intent intent) {
        return null;
    }

    @Override public int onStartCommand(Intent intent, int flags, int startId) {
        if (intent != null) {
            wantedWidth = intent.getIntExtra(EXTRA_WIDTH, wantedWidth);
            wantedHeight = intent.getIntExtra(EXTRA_HEIGHT, wantedHeight);
            String name = intent.getStringExtra(EXTRA_NAME);
            if (name != null) monitorName = name;
        }
        startForeground(1, notification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK);
        if (started) return START_NOT_STICKY;
        started = true;
        displays = (DisplayManager) getSystemService(Context.DISPLAY_SERVICE);
        displays.registerDisplayListener(listener, ui);
        IntentFilter filter = new IntentFilter(Intent.ACTION_SCREEN_OFF);
        filter.addAction(Intent.ACTION_SCREEN_ON);
        filter.addAction(Intent.ACTION_USER_PRESENT);
        registerReceiver(screenReceiver, filter);
        dexOn = isDexOn(getResources().getConfiguration());
        locked = isLocked();
        pickDisplay();
        if (display != null) {
            createPresentation();
        } else {
            Log.w(TAG, "no presentation display");
            stream.listen();
        }
        return START_NOT_STICKY;
    }

    private Notification notification() {
        NotificationManager nm = getSystemService(NotificationManager.class);
        nm.createNotificationChannel(new NotificationChannel(CHANNEL, getString(R.string.monitor_channel),
                NotificationManager.IMPORTANCE_LOW));
        String name = monitorName.isEmpty() ? getString(R.string.monitor_default_name) : monitorName;
        return new Notification.Builder(this, CHANNEL)
                .setSmallIcon(android.R.drawable.ic_menu_gallery)
                .setContentTitle(getString(R.string.monitor_title, name))
                .setOngoing(true)
                .build();
    }

    private void pickDisplay() {
        List<MonitorRules.Candidate> candidates = new ArrayList<>();
        for (Display d : displays.getDisplays(DisplayManager.DISPLAY_CATEGORY_PRESENTATION)) {
            Display.Mode m = d.getMode();
            candidates.add(new MonitorRules.Candidate(d.getDisplayId(), d.getName(), m.getPhysicalWidth(),
                    m.getPhysicalHeight()));
        }
        MonitorRules.Candidate chosen = MonitorRules.chooseDisplay(candidates, monitorName, wantedWidth, wantedHeight);
        if (chosen == null) return;
        display = displays.getDisplay(chosen.id);
        if (display == null) return;
        displayId = chosen.id;
        modeWidth = chosen.width;
        modeHeight = chosen.height;
        if (monitorName.isEmpty()) monitorName = chosen.name;
    }

    private void createPresentation() {
        Display d = displays.getDisplay(displayId);
        if (d == null) {
            endWith(Protocol.END_DISPLAY_REMOVED);
            return;
        }
        Presentation p = new Presentation(this, d);
        p.getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                | WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE | WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE);
        root = new FrameLayout(p.getContext());
        root.setBackgroundColor(Color.BLACK);
        surfaceView = new SurfaceView(p.getContext());
        surfaceView.getHolder().addCallback(new SurfaceHolder.Callback() {
            @Override public void surfaceCreated(SurfaceHolder holder) {
                surface = holder.getSurface();
                stream.listen();
                stream.resume();
            }

            @Override public void surfaceChanged(SurfaceHolder holder, int format, int width, int height) {}

            @Override public void surfaceDestroyed(SurfaceHolder holder) {
                surface = null;
                stream.pause();
            }
        });
        root.addView(surfaceView, new FrameLayout.LayoutParams(-1, -1, Gravity.CENTER));
        waiting = new TextView(p.getContext());
        waiting.setText(R.string.waiting);
        waiting.setTextColor(Color.LTGRAY);
        waiting.setTextSize(28);
        root.addView(waiting, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));
        p.setContentView(root);
        p.setOnDismissListener(dialog -> onDismissed(p));
        presentation = p;
        try {
            p.show();
            Log.i(TAG, "presentation shown on display " + displayId);
        } catch (RuntimeException e) {
            Log.e(TAG, "show failed", e);
            presentation = null;
            endWith(Protocol.END_SURFACE_LOST);
        }
    }

    private void onDismissed(Presentation p) {
        if (closing || p != presentation) return;
        presentation = null;
        surface = null;
        boolean gone = displays.getDisplay(displayId) == null;
        MonitorRules.Dismissed what = MonitorRules.dismissed(gone, isDexOn(getResources().getConfiguration()),
                recreations, System.currentTimeMillis());
        Log.i(TAG, "presentation dismissed: " + what);
        if (what == MonitorRules.Dismissed.RECREATE) {
            ui.postDelayed(() -> {
                if (!closing && presentation == null) createPresentation();
            }, MonitorRules.RECREATE_DELAY_MS);
        } else {
            endWith(MonitorRules.endReason(what));
        }
    }

    private void applyStreamSize(int width, int height) {
        ui.post(() -> {
            if (surfaceView == null || root == null) return;
            int rw = root.getWidth(), rh = root.getHeight();
            if (rw <= 0 || rh <= 0 || width <= 0 || height <= 0) return;
            double scale = Math.min((double) rw / width, (double) rh / height);
            FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams((int) Math.round(width * scale),
                    (int) Math.round(height * scale), Gravity.CENTER);
            surfaceView.setLayoutParams(lp);
        });
    }

    private void endWith(int reason) {
        stream.send(Protocol.ended(reason));
        ui.postDelayed(this::stopSelf, 300);
    }

    @Override public void onDestroy() {
        closing = true;
        ui.removeCallbacks(giveUp);
        stream.close();
        if (displays != null) displays.unregisterDisplayListener(listener);
        if (started) {
            try {
                unregisterReceiver(screenReceiver);
            } catch (IllegalArgumentException ignored) {
            }
        }
        Presentation p = presentation;
        presentation = null;
        if (p != null) p.dismiss();
        super.onDestroy();
    }

    @Override public void onConfigurationChanged(Configuration config) {
        super.onConfigurationChanged(config);
        boolean now = isDexOn(config);
        if (now == dexOn) return;
        dexOn = now;
        refreshState();
        if (dexOn) endWith(Protocol.END_DEX_ON);
    }

    private boolean isLocked() {
        KeyguardManager km = getSystemService(KeyguardManager.class);
        PowerManager pm = getSystemService(PowerManager.class);
        return (pm != null && !pm.isInteractive()) || (km != null && km.isKeyguardLocked());
    }

    private void refreshState() {
        locked = isLocked();
        stream.send(Protocol.monitorState(locked, dexOn, monitorName));
    }

    static boolean isDexOn(Configuration config) {
        try {
            Class<?> type = config.getClass();
            int enabled = type.getField("SEM_DESKTOP_MODE_ENABLED").getInt(type);
            return type.getField("semDesktopModeEnabled").getInt(config) == enabled;
        } catch (ReflectiveOperationException | IllegalArgumentException e) {
            return false;
        }
    }

    @Override public Surface surface() {
        return surface;
    }

    @Override public int[] announce() {
        if (display == null) return new int[] {wantedWidth, wantedHeight, Protocol.END_NO_DISPLAY};
        int[] capped = MonitorRules.capped(modeWidth, modeHeight);
        if (isDexOn(getResources().getConfiguration())) return new int[] {capped[0], capped[1], Protocol.END_DEX_ON};
        int[] size = MonitorRules.streamSize(modeWidth, modeHeight, StreamSession::supportsSize,
                stream::prepareDecoder, this::reserveForScreen);
        if (size == null) return new int[] {capped[0], capped[1], Protocol.END_DECODER};
        streamLong = Math.max(size[0], size[1]);
        applyStreamSize(size[0], size[1]);
        return new int[] {size[0], size[1], 0};
    }

    private boolean reserveForScreen(int width, int height) {
        if (DisplayActivity.decoding) return true;
        Display screen = displays.getDisplay(Display.DEFAULT_DISPLAY);
        if (screen == null) return true;
        Display.Mode m = screen.getMode();
        SurfaceTexture texture = new SurfaceTexture(false);
        Surface probeSurface = new Surface(texture);
        MediaCodec probe = StreamSession.startDecoder(m.getPhysicalWidth(), m.getPhysicalHeight(), probeSurface, null, null);
        boolean ok = probe != null;
        if (probe != null) {
            try {
                probe.stop();
            } catch (RuntimeException ignored) {
            }
            probe.release();
        }
        probeSurface.release();
        texture.release();
        return ok;
    }

    @Override public void clientWaiting() {
        ui.post(() -> {
            if (waiting != null) waiting.setVisibility(android.view.View.VISIBLE);
            ui.removeCallbacks(giveUp);
            ui.postDelayed(giveUp, MonitorRules.LOST_TIMEOUT_MS);
        });
    }

    @Override public void clientConnected() {
        ui.post(() -> ui.removeCallbacks(giveUp));
    }

    @Override public void clientHello(int reason) {
        if (reason != 0) {
            ui.postDelayed(this::stopSelf, 2000);
            return;
        }
        refreshState();
    }

    @Override public void pictureStarted() {
        ui.post(() -> {
            if (waiting != null) waiting.setVisibility(android.view.View.GONE);
        });
    }

    @Override public void stopRequested() {
        ui.post(this::stopSelf);
    }

    @Override public void decoderLive(boolean live) {}

    @Override public void listenFailed() {
        ui.post(this::stopSelf);
    }
}
