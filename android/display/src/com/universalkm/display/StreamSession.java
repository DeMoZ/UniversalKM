package com.universalkm.display;

import android.content.Context;
import android.media.MediaCodec;
import android.media.MediaCodecInfo;
import android.media.MediaCodecList;
import android.media.MediaFormat;
import android.net.LocalServerSocket;
import android.net.LocalSocket;
import android.net.LocalSocketAddress;
import android.os.PowerManager;
import android.view.Surface;

import com.universalkm.display.core.MonitorRules;
import com.universalkm.display.core.Protocol;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.ByteBuffer;
import java.util.HashMap;
import java.util.Map;

final class StreamSession {
    interface Host {
        Surface surface();

        int[] announce();

        void clientWaiting();

        void clientConnected();

        void clientHello(int reason);

        void pictureStarted();

        void stopRequested();

        void decoderLive(boolean live);

        void listenFailed();
    }

    private final String socketName;
    private final Host host;
    private final Context context;
    private PowerManager.WakeLock wakeLock;
    private volatile LocalServerSocket server;
    private Thread acceptor;
    private volatile boolean closing;
    private volatile Client client;

    StreamSession(Context context, String socketName, Host host) {
        this.context = context;
        this.socketName = socketName;
        this.host = host;
    }

    private synchronized void holdWake() {
        if (wakeLock == null) {
            PowerManager pm = context.getSystemService(PowerManager.class);
            if (pm == null) return;
            wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "universalkm:" + socketName);
            wakeLock.setReferenceCounted(false);
        }
        if (!wakeLock.isHeld()) wakeLock.acquire();
    }

    private synchronized boolean installClient(Client next) {
        if (closing) return false;
        client = next;
        holdWake();
        return true;
    }

    private synchronized boolean dropClient(Client old) {
        if (client != old) return false;
        client = null;
        releaseWake();
        return true;
    }

    private synchronized void releaseWake() {
        if (wakeLock != null && wakeLock.isHeld()) wakeLock.release();
    }

    static boolean hasHardwareH264() {
        for (MediaCodecInfo info : new MediaCodecList(MediaCodecList.REGULAR_CODECS).getCodecInfos()) {
            if (info.isEncoder() || !info.isHardwareAccelerated()) continue;
            for (String type : info.getSupportedTypes()) if (type.equalsIgnoreCase("video/avc")) return true;
        }
        return false;
    }

    static boolean supportsSize(int width, int height) {
        for (MediaCodecInfo info : new MediaCodecList(MediaCodecList.REGULAR_CODECS).getCodecInfos()) {
            if (info.isEncoder() || !info.isHardwareAccelerated()) continue;
            try {
                MediaCodecInfo.VideoCapabilities v = info.getCapabilitiesForType("video/avc").getVideoCapabilities();
                if (v != null && v.areSizeAndRateSupported(width, height, 60)) return true;
            } catch (IllegalArgumentException ignored) {
            }
        }
        return false;
    }

    static MediaCodec startDecoder(int width, int height, Surface target, byte[] sps, byte[] pps) {
        MediaCodec c = null;
        try {
            MediaFormat format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height);
            if (sps != null) format.setByteBuffer("csd-0", ByteBuffer.wrap(sps));
            if (pps != null) format.setByteBuffer("csd-1", ByteBuffer.wrap(pps));
            format.setInteger(MediaFormat.KEY_LOW_LATENCY, 1);
            format.setInteger(MediaFormat.KEY_PRIORITY, 0);
            format.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 1 << 20);
            c = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_VIDEO_AVC);
            c.configure(format, target, null, 0);
            c.start();
            return c;
        } catch (IOException | RuntimeException e) {
            if (c != null) {
                try {
                    c.release();
                } catch (RuntimeException ignored) {
                }
            }
            return null;
        }
    }

    synchronized void listen() {
        if (acceptor != null) return;
        acceptor = new Thread(this::acceptLoop, "ukm-accept-" + socketName);
        acceptor.start();
    }

    private void acceptLoop() {
        try {
            server = new LocalServerSocket(socketName);
        } catch (IOException e) {
            host.listenFailed();
            return;
        }
        while (!closing) {
            if (client == null) host.clientWaiting();
            LocalSocket socket;
            try {
                socket = server.accept();
            } catch (IOException e) {
                break;
            }
            if (closing) {
                try {
                    socket.close();
                } catch (IOException ignored) {
                }
                break;
            }
            try {
                if (!MonitorRules.peerAllowed(socket.getPeerCredentials().getUid())) {
                    socket.close();
                    continue;
                }
            } catch (IOException e) {
                try {
                    socket.close();
                } catch (IOException ignored) {
                }
                continue;
            }
            Client old = client;
            if (old != null) old.closeAndWait();
            Client next = new Client(socket);
            if (!installClient(next)) {
                next.close();
                break;
            }
            host.clientConnected();
            next.start();
        }
        closeServer();
    }

    private void closeServer() {
        try {
            if (server != null) server.close();
        } catch (IOException ignored) {
        }
    }

    boolean hasClient() {
        Client c = client;
        return c != null && !c.done;
    }

    void send(byte[] message) {
        Client c = client;
        if (c != null) c.send(message);
    }

    void pause() {
        Client c = client;
        if (c != null) c.stopCodec();
    }

    void resume() {
        Client c = client;
        if (c != null) c.resume();
    }

    boolean prepareDecoder(int width, int height) {
        Client c = client;
        return c != null && c.prepare(width, height);
    }

    void close() {
        synchronized (this) {
            closing = true;
        }
        Client c = client;
        if (c != null) c.close();
        releaseWake();
        Thread t = acceptor;
        if (t == null) return;
        LocalSocket wake = new LocalSocket();
        try {
            wake.connect(new LocalSocketAddress(socketName));
        } catch (IOException ignored) {
        }
        try {
            wake.close();
        } catch (IOException ignored) {
        }
        try {
            t.join(1000);
        } catch (InterruptedException ignored) {
        }
        closeServer();
        Client last = client;
        if (last != null) last.close();
        releaseWake();
    }

    private final class Client implements Runnable {
        private final LocalSocket socket;
        private final Object writeLock = new Object();
        private final Object codecLock = new Object();
        private final Map<Long, Long> queuedAt = new HashMap<>();
        private final Thread thread;
        private OutputStream out;
        private MediaCodec codec;
        private Thread output;
        private volatile boolean done;
        private boolean needKey = true;
        private boolean live;
        private volatile long lastSentNs = System.nanoTime();
        private int lastWidth, lastHeight;
        private byte[] lastSets;

        Client(LocalSocket socket) {
            this.socket = socket;
            thread = new Thread(this, "ukm-session-" + socketName);
        }

        void start() {
            thread.start();
        }

        void closeAndWait() {
            close();
            try {
                thread.join(1500);
            } catch (InterruptedException ignored) {
            }
        }

        void send(byte[] message) {
            synchronized (writeLock) {
                try {
                    if (out != null) out.write(message);
                    lastSentNs = System.nanoTime();
                } catch (IOException e) {
                    close();
                }
            }
        }

        void close() {
            done = true;
            try {
                socket.shutdownInput();
            } catch (IOException ignored) {
            }
            try {
                socket.shutdownOutput();
            } catch (IOException ignored) {
            }
            try {
                socket.close();
            } catch (IOException ignored) {
            }
        }

        boolean prepare(int width, int height) {
            synchronized (codecLock) {
                stopCodecLocked();
                Surface target = host.surface();
                if (target == null) return false;
                MediaCodec c = startDecoder(width, height, target, null, null);
                if (c == null) return false;
                codec = c;
                setLive(true);
                return true;
            }
        }

        private void setLive(boolean value) {
            if (live == value) return;
            live = value;
            host.decoderLive(value);
        }

        @Override public void run() {
            try {
                out = socket.getOutputStream();
                InputStream in = socket.getInputStream();
                int[] announced = host.announce();
                send(Protocol.hello(announced[0], announced[1], hasHardwareH264()));
                if (announced[2] != 0) send(Protocol.ended(announced[2]));
                host.clientHello(announced[2]);
                startHeartbeat();
                Protocol.Message m;
                while (!done && (m = Protocol.read(in)) != null) handle(m);
            } catch (IOException | RuntimeException ignored) {
            } finally {
                done = true;
                stopCodec();
                try {
                    socket.close();
                } catch (IOException ignored) {
                }
                if (dropClient(this) && !closing) host.clientWaiting();
            }
        }

        private void startHeartbeat() {
            Thread beat = new Thread(() -> {
                while (!done) {
                    try {
                        Thread.sleep(500);
                    } catch (InterruptedException e) {
                        return;
                    }
                    if (!done && MonitorRules.heartbeatDue(lastSentNs, System.nanoTime())) send(Protocol.stats(0, 0));
                }
            }, "ukm-heartbeat-" + socketName);
            beat.setDaemon(true);
            beat.start();
        }

        private void handle(Protocol.Message m) throws IOException {
            if (m.type == Protocol.CONFIG) {
                startCodec(Protocol.configWidth(m.body), Protocol.configHeight(m.body),
                        Protocol.configParameterSets(m.body));
            } else if (m.type == Protocol.FRAME) {
                decode(m.body);
            } else if (m.type == Protocol.STOP) {
                host.stopRequested();
            }
        }

        void resume() {
            synchronized (codecLock) {
                if (lastSets == null || codec != null || done) return;
                try {
                    startCodec(lastWidth, lastHeight, lastSets);
                    if (codec != null) send(Protocol.keyFrameRequest());
                } catch (IOException | RuntimeException ignored) {
                }
            }
        }

        private void startCodec(int width, int height, byte[] parameterSets) throws IOException {
            synchronized (codecLock) {
                lastWidth = width;
                lastHeight = height;
                lastSets = parameterSets;
                stopCodecLocked();
                Surface target = host.surface();
                byte[] sps = Protocol.findNal(parameterSets, 7), pps = Protocol.findNal(parameterSets, 8);
                if (sps == null || pps == null) throw new IOException("no parameter sets");
                if (target == null) return;
                MediaCodec c = startDecoder(width, height, target, sps, pps);
                if (c == null) {
                    send(Protocol.ended(Protocol.END_DECODER));
                    throw new IOException("decoder");
                }
                codec = c;
                setLive(true);
                needKey = true;
                output = new Thread(() -> drain(c), "ukm-output-" + socketName);
                output.start();
                host.pictureStarted();
            }
        }

        void stopCodec() {
            synchronized (codecLock) {
                stopCodecLocked();
                setLive(false);
            }
        }

        private void stopCodecLocked() {
            MediaCodec c = codec;
            codec = null;
            if (c == null) return;
            try {
                c.stop();
            } catch (RuntimeException ignored) {
            }
            c.release();
            Thread t = output;
            output = null;
            if (t != null) {
                try {
                    t.join(500);
                } catch (InterruptedException ignored) {
                }
            }
            synchronized (queuedAt) {
                queuedAt.clear();
            }
        }

        private void decode(byte[] body) {
            synchronized (codecLock) {
                MediaCodec c = codec;
                if (c == null) return;
                boolean key = Protocol.frameIsKey(body);
                if (needKey && !key) return;
                try {
                    int i = c.dequeueInputBuffer(20_000);
                    if (i < 0) {
                        needKey = true;
                        send(Protocol.keyFrameRequest());
                        return;
                    }
                    ByteBuffer buf = c.getInputBuffer(i);
                    int length = body.length - Protocol.FRAME_DATA_OFFSET;
                    buf.clear();
                    buf.put(body, Protocol.FRAME_DATA_OFFSET, length);
                    long pts = Protocol.framePtsUs(body);
                    synchronized (queuedAt) {
                        queuedAt.put(pts, System.nanoTime());
                    }
                    c.queueInputBuffer(i, 0, length, pts, 0);
                    if (key) needKey = false;
                } catch (RuntimeException e) {
                    close();
                }
            }
        }

        private void drain(MediaCodec c) {
            MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
            long lastStats = 0;
            try {
                while (!done && codec == c) {
                    int i = c.dequeueOutputBuffer(info, 10_000);
                    if (i < 0) continue;
                    long got = System.nanoTime();
                    c.releaseOutputBuffer(i, true);
                    long shown = System.nanoTime();
                    Long queued;
                    synchronized (queuedAt) {
                        queued = queuedAt.remove(info.presentationTimeUs);
                    }
                    if (queued != null && shown - lastStats > 1_000_000_000L) {
                        lastStats = shown;
                        send(Protocol.stats((got - queued) / 1000, (shown - got) / 1000));
                    }
                }
            } catch (RuntimeException ignored) {
            }
        }
    }
}
