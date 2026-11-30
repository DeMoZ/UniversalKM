package com.universalkm.display;

import android.app.Activity;
import android.graphics.Color;
import android.graphics.Rect;
import android.content.Intent;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.View;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.TextView;

import com.universalkm.display.core.MonitorRules;
import com.universalkm.display.core.Protocol;

/**
 * The receiver of the Mac's second display (openspec/changes/add-android-second-display, design D4, D5): listens
 * on a local socket the Mac reaches through {@code adb forward}, decodes its H.264 stream onto a full-screen
 * surface and sends the touches back. Keeps the screen on, hides the system bars, closes 60 s after the Mac is lost.
 */
public final class DisplayActivity extends Activity implements SurfaceHolder.Callback, StreamSession.Host {
    static final String EXTRA_STOP = "stop";
    static volatile boolean decoding;

    private final Handler ui = new Handler(Looper.getMainLooper());
    private SurfaceView surfaceView;
    private TextView waiting;
    private volatile Surface surface;
    private final StreamSession stream = new StreamSession(this, Protocol.SOCKET, this);
    private final Runnable giveUp = this::finish;

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        if (getIntent().getBooleanExtra(EXTRA_STOP, false)) {
            finish();
            return;
        }
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(Color.BLACK);
        surfaceView = new SurfaceView(this);
        surfaceView.getHolder().addCallback(this);
        root.addView(surfaceView, new FrameLayout.LayoutParams(-1, -1));
        waiting = new TextView(this);
        waiting.setText(R.string.waiting);
        waiting.setTextColor(Color.LTGRAY);
        waiting.setTextSize(20);
        root.addView(waiting, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));
        setContentView(root);
        hideSystemBars();
    }

    @Override protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        if (intent.getBooleanExtra(EXTRA_STOP, false)) finish();
    }

    @Override public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (hasFocus) hideSystemBars();
    }

    private void hideSystemBars() {
        getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_FULLSCREEN
                | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY);
    }

    // MARK: Surface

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

    @Override public void onConfigurationChanged(android.content.res.Configuration config) {
        super.onConfigurationChanged(config);
        if (stream.hasClient()) {
            int[] size = screenSize();
            stream.send(Protocol.rotated(size[0], size[1]));
        }
    }

    private int[] screenSize() {
        Rect b = getWindowManager().getMaximumWindowMetrics().getBounds();
        return new int[] {b.width(), b.height()};
    }

    @Override protected void onDestroy() {
        ui.removeCallbacks(giveUp);
        stream.close();
        super.onDestroy();
    }

    @Override public Surface surface() {
        return surface;
    }

    @Override public int[] announce() {
        int[] size = screenSize();
        boolean ok = stream.prepareDecoder(size[0], size[1]);
        return new int[] {size[0], size[1], ok ? 0 : Protocol.END_DECODER};
    }

    @Override public void clientWaiting() {
        ui.post(() -> {
            waiting.setText(StreamSession.hasHardwareH264() ? R.string.waiting : R.string.no_decoder);
            waiting.setVisibility(View.VISIBLE);
            ui.removeCallbacks(giveUp);
            ui.postDelayed(giveUp, MonitorRules.LOST_TIMEOUT_MS);
        });
    }

    @Override public void clientConnected() {
        ui.post(() -> ui.removeCallbacks(giveUp));
    }

    @Override public void clientHello(int reason) {}

    @Override public void pictureStarted() {
        ui.post(() -> waiting.setVisibility(View.GONE));
    }

    @Override public void stopRequested() {
        ui.post(this::finish);
    }

    @Override public void decoderLive(boolean live) {
        decoding = live;
    }

    @Override public void listenFailed() {
        ui.post(this::finish);
    }

    // MARK: Touches

    @Override public boolean onTouchEvent(MotionEvent e) {
        if (!stream.hasClient()) return super.onTouchEvent(e);
        int action;
        int fingers = e.getPointerCount();
        switch (e.getActionMasked()) {
            case MotionEvent.ACTION_DOWN: action = Protocol.TOUCH_DOWN; break;
            case MotionEvent.ACTION_UP:
            case MotionEvent.ACTION_CANCEL: action = Protocol.TOUCH_UP; break;
            case MotionEvent.ACTION_POINTER_UP: action = Protocol.TOUCH_MOVE; fingers -= 1; break;
            default: action = Protocol.TOUCH_MOVE; break;
        }
        // The centre of the fingers that stay down, over the picture.
        float x = 0, y = 0;
        int n = 0;
        for (int i = 0; i < e.getPointerCount(); i++) {
            if (e.getActionMasked() == MotionEvent.ACTION_POINTER_UP && i == e.getActionIndex()) continue;
            x += e.getX(i);
            y += e.getY(i);
            n++;
        }
        if (n == 0) return true;
        int w = Math.max(surfaceView.getWidth(), 1), h = Math.max(surfaceView.getHeight(), 1);
        stream.send(Protocol.touch(action, fingers, Math.round(x / n / w * 65535), Math.round(y / n / h * 65535),
                e.getEventTime()));
        return true;
    }
}
