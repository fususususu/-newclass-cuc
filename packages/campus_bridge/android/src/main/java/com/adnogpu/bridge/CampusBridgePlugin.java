package com.adnogpu.bridge;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodChannel;
import java.util.ArrayDeque;

/** Each WorkManager engine gets its own binding. All calls run on the platform thread. */
public final class CampusBridgePlugin implements FlutterPlugin {
    public interface Host extends MethodChannel.MethodCallHandler {}

    private static final ArrayDeque<CampusBridgePlugin> waiting = new ArrayDeque<>();
    private static CampusBridgePlugin owner;
    private MethodChannel channel;
    private MethodChannel.Result pending;

    @Override public void onAttachedToEngine(FlutterPluginBinding binding) {
        channel = new MethodChannel(binding.getBinaryMessenger(), "newclass/background");
        Host host = (Host) binding.getApplicationContext();
        channel.setMethodCallHandler((call, result) -> {
            switch (call.method) {
                case "acquire":
                    if (pending != null || owner == this) {
                        result.error("busy", "Nested cache write", null);
                        return;
                    }
                    pending = result;
                    waiting.addLast(this);
                    grantNext();
                    break;
                case "release":
                    release();
                    result.success(null);
                    break;
                default:
                    host.onMethodCall(call, result);
            }
        });
    }

    private static void grantNext() {
        if (owner != null || waiting.isEmpty()) return;
        owner = waiting.removeFirst();
        MethodChannel.Result result = owner.pending;
        owner.pending = null;
        result.success(true);
    }

    private void release() {
        if (owner == this) owner = null;
        grantNext();
    }

    @Override public void onDetachedFromEngine(FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
        waiting.remove(this);
        pending = null;
        release();
    }
}
