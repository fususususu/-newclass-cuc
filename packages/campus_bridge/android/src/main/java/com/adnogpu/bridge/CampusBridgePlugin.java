package com.adnogpu.bridge;

import android.os.Handler;
import android.os.Looper;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodChannel;
import java.util.ArrayDeque;
import java.util.Iterator;

/**
 * Each WorkManager engine gets its own binding. All calls run on the platform
 * thread.
 *
 * <p>Cross-engine cache lock with per-acquire tokens. A Dart caller that times
 * out waiting sends {@code cancelAcquire} with its token so its queued entry
 * is dropped instead of being granted later to an abandoned waiter (which
 * would then hold the lock forever: the poisoned-lock stall). As a second
 * line of defence the granted lock is a 15-second lease: if the holder never
 * releases (engine killed/suspended mid-write), ownership expires and the
 * next waiter is granted. {@code release} only frees the lock when the token
 * matches the current owner, so a late release from an expired holder cannot
 * evict the new owner.
 */
public final class CampusBridgePlugin implements FlutterPlugin {
    public interface Host extends MethodChannel.MethodCallHandler {}

    private static final long LEASE_MS = 15_000;

    private static final class Entry {
        final CampusBridgePlugin plugin;
        final long token;
        MethodChannel.Result result; // non-null while queued

        Entry(CampusBridgePlugin plugin, long token, MethodChannel.Result result) {
            this.plugin = plugin;
            this.token = token;
            this.result = result;
        }
    }

    private static final ArrayDeque<Entry> waiting = new ArrayDeque<>();
    private static final Handler handler = new Handler(Looper.getMainLooper());
    private static Entry owner;
    private static long ownerDeadlineMs;

    private MethodChannel channel;

    @Override public void onAttachedToEngine(FlutterPluginBinding binding) {
        channel = new MethodChannel(binding.getBinaryMessenger(), "newclass/background");
        Host host = (Host) binding.getApplicationContext();
        channel.setMethodCallHandler((call, result) -> {
            switch (call.method) {
                case "acquire": {
                    long token = tokenOf(call.arguments);
                    if (isBusy(this)) {
                        result.error("busy", "Nested cache write", null);
                        return;
                    }
                    waiting.addLast(new Entry(this, token, result));
                    grantNext();
                    break;
                }
                case "cancelAcquire": {
                    long token = tokenOf(call.arguments);
                    // Drop the queued entry; if the grant raced ahead of the
                    // cancel, free the lease so the lock is not poisoned.
                    removeWaiting(this, token);
                    if (owner != null && owner.plugin == this && owner.token == token) {
                        owner = null;
                        grantNext();
                    }
                    result.success(null);
                    break;
                }
                case "release": {
                    long token = tokenOf(call.arguments);
                    if (owner != null && owner.plugin == this
                            && (token == 0 || owner.token == token)) {
                        owner = null;
                        grantNext();
                    }
                    result.success(null);
                    break;
                }
                default:
                    host.onMethodCall(call, result);
            }
        });
    }

    private static long tokenOf(Object arguments) {
        return arguments instanceof Number ? ((Number) arguments).longValue() : 0;
    }

    private static boolean isBusy(CampusBridgePlugin plugin) {
        expireOwnerIfNeeded();
        if (owner != null && owner.plugin == plugin) return true;
        for (Entry entry : waiting) {
            if (entry.plugin == plugin) return true;
        }
        return false;
    }

    private static void removeWaiting(CampusBridgePlugin plugin, long token) {
        Iterator<Entry> it = waiting.iterator();
        while (it.hasNext()) {
            Entry entry = it.next();
            if (entry.plugin == plugin && entry.token == token) {
                it.remove();
                // Answer the abandoned acquire so no result leaks; the Dart
                // side has already timed out and ignores the late reply,
                // but a false grant must never be mistaken for ownership.
                if (entry.result != null) entry.result.success(false);
            }
        }
    }

    private static void expireOwnerIfNeeded() {
        if (owner != null && System.currentTimeMillis() >= ownerDeadlineMs) {
            owner = null;
        }
    }

    private static void grantNext() {
        expireOwnerIfNeeded();
        if (owner != null || waiting.isEmpty()) return;
        owner = waiting.removeFirst();
        ownerDeadlineMs = System.currentTimeMillis() + LEASE_MS;
        MethodChannel.Result result = owner.result;
        owner.result = null;
        // Lease expiry: a holder that never releases loses the lock after
        // 15s and the next waiter proceeds instead of stalling forever.
        final Entry granted = owner;
        handler.postDelayed(() -> {
            if (owner == granted) {
                owner = null;
                grantNext();
            }
        }, LEASE_MS);
        result.success(true);
    }

    @Override public void onDetachedFromEngine(FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
        Iterator<Entry> it = waiting.iterator();
        while (it.hasNext()) {
            if (it.next().plugin == this) it.remove();
        }
        if (owner != null && owner.plugin == this) {
            owner = null;
            grantNext();
        }
    }
}
