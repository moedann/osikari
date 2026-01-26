package com.example.flutter_application_5_new

import io.flutter.plugin.common.EventChannel
import android.util.Log

object EventBridge {
    @Volatile
    var eventSink: EventChannel.EventSink? = null

    fun emit(event: Any) {
        try {
            eventSink?.success(event)
        } catch (e: Exception) {
            Log.w("EventBridge", "emit failed: $e")
        }
    }
}
