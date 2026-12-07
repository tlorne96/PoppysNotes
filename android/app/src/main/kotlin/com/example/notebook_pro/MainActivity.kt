package com.example.notebook_pro

import android.view.MotionEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var updates: AndroidUpdateChannel? = null
    private val stylusMotionDispatcher = StylusMotionDispatcher(
        dispatchTouchEvent = { event -> super.dispatchTouchEvent(event) },
        requestUnbufferedDispatch = { event -> window.decorView.requestUnbufferedDispatch(event) },
    )

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        return stylusMotionDispatcher.dispatch(event)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        updates?.dispose()
        updates = AndroidUpdateChannel(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        updates?.dispose()
        updates = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        updates?.dispose()
        updates = null
        super.onDestroy()
    }
}
