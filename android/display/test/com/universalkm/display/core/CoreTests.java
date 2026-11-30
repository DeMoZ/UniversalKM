package com.universalkm.display.core;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.util.Arrays;
import java.util.List;

/** Plain-Java checks of the protocol (no Android SDK, no test framework): scripts/build-display-apk.sh --test. */
public final class CoreTests {
    private static int checks = 0;

    private static void check(boolean ok, String what) {
        checks++;
        if (!ok) throw new AssertionError("FAIL: " + what);
    }

    private static byte[] bytes(int... v) {
        byte[] b = new byte[v.length];
        for (int i = 0; i < v.length; i++) b[i] = (byte) v[i];
        return b;
    }

    public static void main(String[] args) throws IOException {
        // The same golden bytes are asserted in the Mac's SecondDisplayTests.goldenBytes.
        check(Arrays.equals(Protocol.hello(2000, 1200, true), bytes(1, 0, 0, 0, 11, 0, 2, 0, 0, 7, 0xD0, 0, 0, 4, 0xB0, 1)), "hello");
        check(Arrays.equals(Protocol.keyFrameRequest(), bytes(4, 0, 0, 0, 0)), "keyFrameRequest");
        check(Arrays.equals(Protocol.rotated(1200, 2000), bytes(5, 0, 0, 0, 8, 0, 0, 4, 0xB0, 0, 0, 7, 0xD0)), "rotated");
        check(Arrays.equals(Protocol.stats(4000, 9000), bytes(6, 0, 0, 0, 8, 0, 0, 0x0F, 0xA0, 0, 0, 0x23, 0x28)), "stats");
        check(Arrays.equals(Protocol.touch(Protocol.TOUCH_DOWN, 1, 65535, 0, 123456),
                bytes(7, 0, 0, 0, 10, 0, 1, 0xFF, 0xFF, 0, 0, 0, 0x01, 0xE2, 0x40)), "touch");
        check(Arrays.equals(Protocol.touch(Protocol.TOUCH_MOVE, 2, 70000, -5, 0),
                bytes(7, 0, 0, 0, 10, 1, 2, 0xFF, 0xFF, 0, 0, 0, 0, 0, 0)), "touch is clamped");

        check(Arrays.equals(Protocol.monitorState(true, false, "HDMI"), bytes(8, 0, 0, 0, 7, 1, 0, 4, 0x48, 0x44, 0x4D, 0x49)), "monitorState");
        check(Arrays.equals(Protocol.monitorState(false, true, ""), bytes(8, 0, 0, 0, 3, 2, 0, 0)), "monitorState empty name");
        check(Arrays.equals(Protocol.ended(Protocol.END_DECODER), bytes(9, 0, 0, 0, 1, 4)), "ended");
        byte[] longName = Protocol.monitorState(true, true, "m".repeat(300));
        check(longName.length == 5 + 3 + 300 && longName[5] == 3 && longName[6] == 1 && longName[7] == 44, "monitorState 300 bytes");
        check(Protocol.VERSION == 2 && Protocol.SOCKET_MONITOR.equals("ukm_display_monitor"), "version and socket");
        Protocol.Message stop = Protocol.read(new ByteArrayInputStream(bytes(10, 0, 0, 0, 0)));
        check(stop.type == Protocol.STOP && stop.body.length == 0, "stop parsed");

        monitorRules();

        // A CONFIG and a FRAME as the Mac writes them.
        byte[] sets = bytes(0, 0, 0, 1, 0x67, 0x42, 0, 0, 0, 1, 0x68, 0xCE);
        byte[] cfgBody = new byte[8 + sets.length];
        cfgBody[2] = 7; cfgBody[3] = (byte) 0xD0; cfgBody[6] = 4; cfgBody[7] = (byte) 0xB0;
        System.arraycopy(sets, 0, cfgBody, 8, sets.length);
        byte[] stream = concat(bytes(2, 0, 0, 0, cfgBody.length), cfgBody,
                bytes(3, 0, 0, 0, 13, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 1, 0x65));
        ByteArrayInputStream in = new ByteArrayInputStream(stream);
        Protocol.Message m = Protocol.read(in);
        check(m.type == Protocol.CONFIG, "config type");
        check(Protocol.configWidth(m.body) == 2000 && Protocol.configHeight(m.body) == 1200, "config size");
        check(Arrays.equals(Protocol.configParameterSets(m.body), sets), "config sets");
        m = Protocol.read(in);
        check(m.type == Protocol.FRAME && Protocol.frameIsKey(m.body), "frame key");
        check(Protocol.framePtsUs(m.body) == 0x1_0000_0001L, "frame pts");
        check(m.body.length - Protocol.FRAME_DATA_OFFSET == 4, "frame data length");
        check(Protocol.read(in) == null, "clean end");

        boolean threw = false;
        try { Protocol.read(new ByteArrayInputStream(bytes(2, 0, 0, 0, 9, 1))); } catch (IOException e) { threw = true; }
        check(threw, "short body is an error");
        threw = false;
        try { Protocol.read(new ByteArrayInputStream(bytes(3, 0xFF, 0xFF, 0xFF, 0xFF))); } catch (IOException e) { threw = true; }
        check(threw, "huge length is an error");

        // Annex B: a 4-byte and a 3-byte start code.
        List<byte[]> nals = Protocol.nalUnits(sets);
        check(nals.size() == 2, "two NAL units");
        check(Protocol.nalType(nals.get(0)) == 7 && Protocol.nalType(nals.get(1)) == 8, "SPS then PPS");
        check(Arrays.equals(Protocol.findNal(sets, 8), bytes(0, 0, 0, 1, 0x68, 0xCE)) || Arrays.equals(Protocol.findNal(sets, 8), bytes(0, 0, 1, 0x68, 0xCE)), "PPS kept with start code");
        check(Protocol.findNal(sets, 5) == null, "no IDR");

        System.out.println("display core: " + checks + " checks passed");
    }

    private static void monitorRules() {
        List<MonitorRules.Candidate> list = Arrays.asList(
                new MonitorRules.Candidate(9, "Other", 1920, 1080), new MonitorRules.Candidate(10, "HDMI Screen", 2560, 1600));
        check(MonitorRules.chooseDisplay(list, "HDMI Screen", 2560, 1600).id == 10, "display by name and size");
        check(MonitorRules.chooseDisplay(list, "HDMI Screen", 1280, 720).id == 9, "no match: the first");
        check(MonitorRules.chooseDisplay(list, "Gone", 2560, 1600).id == 9, "other name: the first");
        check(MonitorRules.chooseDisplay(Arrays.<MonitorRules.Candidate>asList(), "x", 1, 1) == null, "no display");
        check(MonitorRules.chooseDisplay(null, "x", 1, 1) == null, "null list");

        MonitorRules.SizeCheck yes = (w, h) -> true;
        check(Arrays.equals(MonitorRules.capped(2560, 1600), new int[] {2560, 1600}), "2560 x 1600 stays");
        check(Arrays.equals(MonitorRules.capped(3840, 2160), new int[] {2560, 1440}), "3840 x 2160 is capped");
        check(Arrays.equals(MonitorRules.capped(1921, 1081), new int[] {1920, 1080}), "sides are even");
        check(Arrays.equals(MonitorRules.streamSize(2560, 1600, yes, yes, yes), new int[] {2560, 1600}), "full size");
        check(Arrays.equals(MonitorRules.streamSize(3840, 2160, yes, yes, yes), new int[] {2560, 1440}), "capped size");
        check(Arrays.equals(MonitorRules.streamSize(2560, 1600, (w, h) -> w <= 1280, yes, yes), new int[] {1280, 800}), "halved while refused");
        check(Arrays.equals(MonitorRules.streamSize(2560, 1600, yes, (w, h) -> w <= 1920, yes), new int[] {1920, 1200}), "step down to 1920");
        check(Arrays.equals(MonitorRules.streamSize(2560, 1600, yes, yes, (w, h) -> w <= 1280), new int[] {1280, 800}), "reserve step down to 1280");
        check(Arrays.equals(MonitorRules.streamSize(1920, 1080, yes, yes, (w, h) -> w <= 1280), new int[] {1280, 720}), "other proportions");
        check(Arrays.equals(MonitorRules.streamSize(1920, 1200, yes, (w, h) -> w < 1920, yes), new int[] {1280, 800}), "from 1920 straight to 1280");
        check(MonitorRules.streamSize(2560, 1600, yes, (w, h) -> false, yes) == null, "nothing fits: decoder");
        check(MonitorRules.streamSize(2560, 1600, yes, yes, (w, h) -> false) == null, "no reserve: decoder");
        check(MonitorRules.streamSize(2560, 1600, (w, h) -> false, yes, yes) == null, "never supported");
        check(Arrays.equals(MonitorRules.streamSize(1280, 800, yes, (w, h) -> w < 1280, yes), null), "smaller than the last step");

        MonitorRules.Recreations r = new MonitorRules.Recreations();
        check(MonitorRules.dismissed(true, false, r, 0) == MonitorRules.Dismissed.END_DISPLAY_REMOVED, "display gone");
        check(MonitorRules.dismissed(true, true, r, 0) == MonitorRules.Dismissed.END_DISPLAY_REMOVED, "display gone wins over DeX");
        check(MonitorRules.dismissed(false, true, r, 0) == MonitorRules.Dismissed.END_DEX_ON, "DeX on");
        for (int i = 0; i < 5; i++) check(MonitorRules.dismissed(false, false, r, i * 1000L) == MonitorRules.Dismissed.RECREATE, "recreate " + i);
        check(MonitorRules.dismissed(false, false, r, 6000) == MonitorRules.Dismissed.END_SURFACE_LOST, "sixth in 30 s");
        check(MonitorRules.dismissed(false, false, r, 31_000) == MonitorRules.Dismissed.RECREATE, "window passed");
        check(MonitorRules.endReason(MonitorRules.Dismissed.END_DEX_ON) == Protocol.END_DEX_ON, "reason dexOn");
        check(MonitorRules.endReason(MonitorRules.Dismissed.END_SURFACE_LOST) == Protocol.END_SURFACE_LOST, "reason surfaceLost");
        check(MonitorRules.endReason(MonitorRules.Dismissed.END_DISPLAY_REMOVED) == Protocol.END_DISPLAY_REMOVED, "reason displayRemoved");
        check(MonitorRules.peerAllowed(2000) && MonitorRules.peerAllowed(0), "adb's uids are allowed");
        check(!MonitorRules.peerAllowed(10123) && !MonitorRules.peerAllowed(1000) && !MonitorRules.peerAllowed(-1), "apps are refused");
        check(MonitorRules.canStartCodec(true, true), "codec starts with a surface");
        check(!MonitorRules.canStartCodec(false, true) && !MonitorRules.canStartCodec(true, false), "codec waits for the surface");
        check(!MonitorRules.heartbeatDue(0, 899_999_999L) && MonitorRules.heartbeatDue(0, 900_000_000L), "heartbeat after 0.9 s of silence");
    }

    private static byte[] concat(byte[]... parts) {
        int n = 0;
        for (byte[] p : parts) n += p.length;
        byte[] out = new byte[n];
        int at = 0;
        for (byte[] p : parts) {
            System.arraycopy(p, 0, out, at, p.length);
            at += p.length;
        }
        return out;
    }
}
