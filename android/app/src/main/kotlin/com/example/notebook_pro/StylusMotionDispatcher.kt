package com.example.notebook_pro

import android.graphics.Matrix
import android.view.MotionEvent

/** Unpacks contact-pen history through the normal Activity/View/Flutter path. */
internal class StylusMotionDispatcher(
    private val dispatchTouchEvent: (MotionEvent) -> Boolean,
    private val requestUnbufferedDispatch: (MotionEvent) -> Unit = {},
) {
    fun dispatch(event: MotionEvent): Boolean {
        if (isPenDown(event)) requestUnbufferedDispatch(event)
        // Callbacks are retained once. Ordinary history-free moves allocate nothing.
        if (event.historySize == 0 || !hasContactPenHistory(event)) {
            return dispatchTouchEvent(event)
        }

        val coordinates = Array(event.pointerCount) { MotionEvent.PointerCoords() }
        val replayTransform = probeBatchTransform(event, coordinates)
        val normalized = if (replayTransform == null) {
            event
        } else {
            val inverse = Matrix()
            // A singular input transform cannot be safely normalized. Preserve the
            // original dispatch rather than fabricating or distorting coordinates.
            if (!replayTransform.invert(inverse)) return dispatchTouchEvent(event)
            MotionEvent.obtain(event).also { it.transform(inverse) }
        }
        var handled = false
        try {
            for (historyIndex in 0 until normalized.historySize) {
                for (pointerIndex in 0 until normalized.pointerCount) {
                    normalized.getHistoricalPointerCoords(
                        pointerIndex, historyIndex, coordinates[pointerIndex],
                    )
                }
                val historical = historicalSample(normalized, historyIndex, coordinates)
                try {
                    replayTransform?.let { historical.transform(it) }
                    // Do not short-circuit later samples when one was handled.
                    handled = dispatchTouchEvent(historical) || handled
                } finally {
                    historical.recycle()
                }
            }
        } finally {
            if (normalized !== event) normalized.recycle()
        }

        // Current action/index/timestamp are copied unchanged, with no already-
        // replayed history, including if Flutter later starts consuming history.
        val current = MotionEvent.obtainNoHistory(event)
        try {
            return dispatchTouchEvent(current) || handled
        } finally {
            current.recycle()
        }
    }

    private fun isPenDown(event: MotionEvent): Boolean {
        return (event.actionMasked == MotionEvent.ACTION_DOWN ||
            event.actionMasked == MotionEvent.ACTION_POINTER_DOWN) &&
            isPen(event.getToolType(event.actionIndex))
    }

    private fun hasContactPenHistory(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_MOVE,
            MotionEvent.ACTION_UP,
            MotionEvent.ACTION_POINTER_UP,
            MotionEvent.ACTION_CANCEL -> Unit
            // DOWN cannot legally batch contact movement. Hover, mouse and
            // finger-only gestures stay on their existing dispatch path.
            else -> return false
        }
        for (pointerIndex in 0 until event.pointerCount) {
            if (isPen(event.getToolType(pointerIndex))) return true
        }
        // No pressure check: UP/CANCEL can have residual in-contact history.
        return false
    }

    private fun isPen(toolType: Int): Boolean {
        return toolType == MotionEvent.TOOL_TYPE_STYLUS ||
            toolType == MotionEvent.TOOL_TYPE_ERASER
    }

    private fun historicalSample(
        original: MotionEvent,
        historyIndex: Int,
        coordinates: Array<MotionEvent.PointerCoords>,
    ): MotionEvent {
        // Copies retain IDs, properties, axes, source/buttons, flags, classification
        // and native raw/local metadata. In the normalized frame addBatch only
        // subtracts a translation; it cannot rotate/scale these coordinates twice.
        val batch = MotionEvent.obtainNoHistory(original)
        try {
            batch.action = MotionEvent.ACTION_MOVE
            batch.addBatch(
                original.getHistoricalEventTime(historyIndex), coordinates, original.metaState,
            )
            return MotionEvent.obtainNoHistory(batch)
        } finally {
            batch.recycle()
        }
        // Public addBatch accepts milliseconds, matching Flutter's getEventTime
        // reader. The original current event retains its native timestamp.
    }

    private fun probeBatchTransform(
        original: MotionEvent,
        coordinates: Array<MotionEvent.PointerCoords>,
    ): Matrix? {
        // Android's public addBatch subtracts only native X/Y translation, not
        // an inverse affine transform. Determine its observable mapping using
        // three basis points on an undispatched copy. No hidden APIs/SDK patches.
        // For translation-only input (and older Android implementations) the
        // mapping is identity, so no matrices or full-history copy are needed.
        val probe = MotionEvent.obtainNoHistory(original)
        try {
            probe.action = MotionEvent.ACTION_MOVE
            probe.addBatch(original.eventTime, coordinates, original.metaState)
            val originX = probe.x
            val originY = probe.y
            for (coords in coordinates) coords.x = BATCH_PROBE_STEP
            probe.addBatch(original.eventTime, coordinates, original.metaState)
            val xBasisX = probe.x
            val xBasisY = probe.y
            for (coords in coordinates) {
                coords.x = 0f
                coords.y = BATCH_PROBE_STEP
            }
            probe.addBatch(original.eventTime, coordinates, original.metaState)
            return batchReplayTransform(originX, originY, xBasisX, xBasisY, probe.x, probe.y)
        } finally {
            // These artificial basis points are never dispatched or stored in notes.
            probe.recycle()
        }
    }
}

private const val BATCH_PROBE_STEP = 1024f

/** Observable addBatch-to-local affine mapping; null denotes the identity. */
internal fun batchReplayTransform(
    originX: Float,
    originY: Float,
    xBasisX: Float,
    xBasisY: Float,
    yBasisX: Float,
    yBasisY: Float,
): Matrix? {
    val a = (xBasisX - originX) / BATCH_PROBE_STEP
    val b = (xBasisY - originY) / BATCH_PROBE_STEP
    val c = (yBasisX - originX) / BATCH_PROBE_STEP
    val d = (yBasisY - originY) / BATCH_PROBE_STEP
    if (a == 1f && b == 0f && c == 0f && d == 1f && originX == 0f && originY == 0f) {
        return null
    }
    return Matrix().apply {
        setValues(floatArrayOf(a, c, originX, b, d, originY, 0f, 0f, 1f))
    }
}
