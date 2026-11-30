package com.universalkm.display.core;

import java.util.List;

public final class MonitorRules {
    private MonitorRules() {}

    public static final int MAX_LONG_SIDE = 2560;
    public static final int[] STEP_DOWN_LONG_SIDES = {2560, 1920, 1280};
    public static final long RECREATE_DELAY_MS = 300;
    public static final int MAX_RECREATES = 5;
    public static final long RECREATE_WINDOW_MS = 30_000;
    public static final long LOST_TIMEOUT_MS = 60_000;

    public interface SizeCheck {
        boolean ok(int width, int height);
    }

    public static final class Candidate {
        public final int id;
        public final String name;
        public final int width;
        public final int height;

        public Candidate(int id, String name, int width, int height) {
            this.id = id;
            this.name = name;
            this.width = width;
            this.height = height;
        }
    }

    public static Candidate chooseDisplay(List<Candidate> presentationDisplays, String name, int width, int height) {
        if (presentationDisplays == null || presentationDisplays.isEmpty()) return null;
        for (Candidate c : presentationDisplays) {
            if (c.width == width && c.height == height && c.name != null && c.name.equals(name)) return c;
        }
        return presentationDisplays.get(0);
    }

    public static int[] scaleToLongSide(int width, int height, int longSide) {
        int long_ = Math.max(width, height);
        if (long_ <= longSide) return new int[] {even(width), even(height)};
        double scale = (double) longSide / long_;
        return new int[] {even(width * scale), even(height * scale)};
    }

    private static int even(double v) {
        return Math.max(2, ((int) Math.round(v)) & ~1);
    }

    public static int[] capped(int width, int height) {
        return scaleToLongSide(width, height, MAX_LONG_SIDE);
    }

    public static int[] halved(int width, int height) {
        return new int[] {even(width / 2.0), even(height / 2.0)};
    }

    /**
     * The stream size for a monitor mode: the mode capped at 2560 on the long side, halved while the decoder
     * refuses the size, then stepped down 2560, 1920, 1280 (same proportions) while the decoder or the reserve for
     * the screen's decoder cannot be created. Null when nothing fits: the receiver sends ENDED(decoder).
     */
    public static int[] streamSize(int modeWidth, int modeHeight, SizeCheck supported, SizeCheck canCreate,
            SizeCheck reserveOk) {
        int[] base = capped(modeWidth, modeHeight);
        while (!supported.ok(base[0], base[1])) {
            if (Math.max(base[0], base[1]) <= 320) return null;
            base = halved(base[0], base[1]);
        }
        int baseLong = Math.max(base[0], base[1]);
        int[] size = base;
        if (canCreate.ok(size[0], size[1]) && reserveOk.ok(size[0], size[1])) return size;
        for (int step : STEP_DOWN_LONG_SIDES) {
            if (step >= baseLong) continue;
            size = scaleToLongSide(base[0], base[1], step);
            if (canCreate.ok(size[0], size[1]) && reserveOk.ok(size[0], size[1])) return size;
        }
        return null;
    }

    public enum Dismissed {
        END_DISPLAY_REMOVED, END_DEX_ON, RECREATE, END_SURFACE_LOST
    }

    public static final class Recreations {
        private final long[] times = new long[MAX_RECREATES];
        private int count;

        public synchronized boolean allow(long nowMs) {
            int kept = 0;
            for (int i = 0; i < count; i++) if (nowMs - times[i] < RECREATE_WINDOW_MS) times[kept++] = times[i];
            count = kept;
            if (count >= MAX_RECREATES) return false;
            times[count++] = nowMs;
            return true;
        }
    }

    public static Dismissed dismissed(boolean displayGone, boolean dexOn, Recreations recreations, long nowMs) {
        if (displayGone) return Dismissed.END_DISPLAY_REMOVED;
        if (dexOn) return Dismissed.END_DEX_ON;
        return recreations.allow(nowMs) ? Dismissed.RECREATE : Dismissed.END_SURFACE_LOST;
    }

    public static int endReason(Dismissed d) {
        switch (d) {
            case END_DISPLAY_REMOVED: return Protocol.END_DISPLAY_REMOVED;
            case END_DEX_ON: return Protocol.END_DEX_ON;
            case END_SURFACE_LOST: return Protocol.END_SURFACE_LOST;
            default: return 0;
        }
    }

    public static boolean lostTimeoutPassed(long lostAtMs, long nowMs) {
        return nowMs - lostAtMs >= LOST_TIMEOUT_MS;
    }
}
