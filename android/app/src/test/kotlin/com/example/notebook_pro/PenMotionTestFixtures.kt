package com.example.notebook_pro

import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent

internal data class PenSample(
    val time: Long,
    val x: Float,
    val y: Float,
    val pressure: Float,
)

internal val bendSamples = listOf(
    PenSample(100L, 20f, 20f, 0.20f),
    PenSample(107L, 22f, 28f, 0.45f),
    PenSample(119L, 28f, 35f, 0.70f),
    PenSample(131L, 37f, 37f, 0.55f),
    PenSample(148L, 45f, 32f, 0.30f),
)

// Dense native arc with sparse delivered endpoints: no interpolation or mocked history.
internal val roundOSamples = listOf(
    PenSample(200L, 120f, 100f, 0.25f),
    PenSample(205L, 118f, 108f, 0.30f),
    PenSample(213L, 112f, 116f, 0.40f),
    PenSample(219L, 104f, 119f, 0.50f),
    PenSample(228L, 100f, 120f, 0.65f),
    PenSample(235L, 92f, 118f, 0.75f),
    PenSample(241L, 84f, 112f, 0.70f),
    PenSample(252L, 81f, 104f, 0.60f),
    PenSample(260L, 80f, 100f, 0.55f),
    PenSample(269L, 82f, 92f, 0.50f),
    PenSample(277L, 88f, 84f, 0.45f),
    PenSample(282L, 96f, 81f, 0.40f),
    PenSample(291L, 100f, 80f, 0.35f),
    PenSample(299L, 108f, 82f, 0.30f),
    PenSample(306L, 116f, 88f, 0.25f),
    PenSample(313L, 119f, 96f, 0.20f),
    PenSample(327L, 120f, 100f, 0.15f),
)

internal fun batchedPenEvent(
    samples: List<PenSample> = bendSamples,
    tools: IntArray = intArrayOf(MotionEvent.TOOL_TYPE_STYLUS),
    ids: IntArray = intArrayOf(7),
    action: Int = MotionEvent.ACTION_MOVE,
    source: Int = InputDevice.SOURCE_STYLUS,
): MotionEvent {
    require(samples.isNotEmpty() && tools.size == ids.size)
    val properties = Array(tools.size) { index ->
        MotionEvent.PointerProperties().apply {
            id = ids[index]
            toolType = tools[index]
        }
    }
    val first = samples.first()
    val event = MotionEvent.obtain(
        80L, first.time, MotionEvent.ACTION_MOVE, tools.size, properties,
        sampleCoordinates(first, tools.size), KeyEvent.META_SHIFT_ON,
        MotionEvent.BUTTON_STYLUS_PRIMARY or MotionEvent.BUTTON_STYLUS_SECONDARY,
        0.5f, 0.75f, 42, MotionEvent.EDGE_LEFT, source, MotionEvent.FLAG_WINDOW_IS_OBSCURED,
    )
    // The public SDK exposes only getActionButton. The real framework's hidden
    // setter is used in this test fixture so nonzero metadata is still verified.
    MotionEvent::class.java.getDeclaredMethod("setActionButton", Integer.TYPE)
        .invoke(event, MotionEvent.BUTTON_STYLUS_SECONDARY)
    for (sample in samples.drop(1)) {
        event.addBatch(sample.time, sampleCoordinates(sample, tools.size), KeyEvent.META_SHIFT_ON)
    }
    // addBatch is valid only on MOVE/HOVER_MOVE; terminal-action tests change the
    // real batched event afterward to model a final delivery carrying residual history.
    event.action = action
    return event
}

private fun sampleCoordinates(sample: PenSample, count: Int): Array<MotionEvent.PointerCoords> {
    return Array(count) { index ->
        MotionEvent.PointerCoords().apply {
            x = sample.x + index * 60f
            y = sample.y + index * 40f
            pressure = sample.pressure + index * 0.05f
            size = sample.pressure * 0.5f
            touchMajor = 3f + sample.pressure
            touchMinor = 2f + sample.pressure
            toolMajor = 4f + sample.pressure
            toolMinor = 1f + sample.pressure
            orientation = sample.pressure * 0.2f
            setAxisValue(MotionEvent.AXIS_TILT, sample.pressure * 0.4f)
            setAxisValue(MotionEvent.AXIS_DISTANCE, sample.pressure * 0.1f)
            setAxisValue(MotionEvent.AXIS_GENERIC_1, sample.pressure + 2f)
            setAxisValue(MotionEvent.AXIS_GENERIC_16, sample.pressure + 4f)
        }
    }
}

internal data class PointerSnapshot(val id: Int, val tool: Int, val axes: List<Float>)
internal data class SampleSnapshot(val time: Long, val pointers: List<PointerSnapshot>)
internal data class EventSnapshot(
    val action: Int,
    val downTime: Long,
    val samples: List<SampleSnapshot>,
    val source: Int,
    val deviceId: Int,
    val metaState: Int,
    val buttonState: Int,
    val actionButton: Int,
    val flags: Int,
    val edgeFlags: Int,
    val xPrecision: Float,
    val yPrecision: Float,
    val rawX: Float,
    val rawY: Float,
)

internal fun snapshot(event: MotionEvent): EventSnapshot {
    val samples = (0..event.historySize).map { sampleIndex ->
        val historical = sampleIndex < event.historySize
        SampleSnapshot(
            if (historical) event.getHistoricalEventTime(sampleIndex) else event.eventTime,
            (0 until event.pointerCount).map { pointerIndex ->
                PointerSnapshot(
                    event.getPointerId(pointerIndex), event.getToolType(pointerIndex),
                    (0..63).map { axis ->
                        if (historical) {
                            event.getHistoricalAxisValue(axis, pointerIndex, sampleIndex)
                        } else {
                            event.getAxisValue(axis, pointerIndex)
                        }
                    },
                )
            },
        )
    }
    return EventSnapshot(
        event.action, event.downTime, samples, event.source, event.deviceId,
        event.metaState, event.buttonState, event.actionButton, event.flags, event.edgeFlags,
        event.xPrecision, event.yPrecision, event.rawX, event.rawY,
    )
}
