package com.example.notebook_pro

import android.view.MotionEvent
import io.flutter.embedding.android.AndroidTouchProcessor
import io.flutter.embedding.engine.renderer.FlutterRenderer
import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.mockito.Mockito
import org.mockito.stubbing.Answer
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Exercises the app's installed Flutter embedding, not a copied touch processor. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class StylusFlutterPacketTest {
    @Test
    fun currentEmbeddingDemonstratesLossFromRealAddBatchBendBeforeAdapter() {
        val original = batchedPenEvent()
        try {
            assertEquals(bendSamples.size - 1, original.historySize)
            val capture = PacketCapture()
            assertTrue(capture.processor.onTouchEvent(original))
            // Flutter 3.50.1 reads only the current sample. If the installed
            // embedding later fixes history, review this baseline expectation;
            // the repaired-path tests must still deliver each sample just once.
            assertEquals(listOf(expected(original, bendSamples.last())), capture.records)
        } finally {
            original.recycle()
        }
    }

    @Test
    fun repairedBendPacketContainsEveryNativePointTimePressureAndButtonOnce() {
        assertPacketReplay(bendSamples)
    }

    @Test
    fun repairedRoundOPacketKeepsTheWholeArcRatherThanOnlyCoincidentEndpoints() {
        assertPacketReplay(roundOSamples)
    }

    @Test
    fun eraserPacketsKeepInvertedStylusKindAndNativePointerIdentity() {
        val original = batchedPenEvent(tools = intArrayOf(MotionEvent.TOOL_TYPE_ERASER))
        try {
            val capture = PacketCapture()
            val dispatcher = StylusMotionDispatcher({ capture.processor.onTouchEvent(it) })
            assertTrue(dispatcher.dispatch(original))
            assertEquals(
                bendSamples.map { expected(original, it, tool = MotionEvent.TOOL_TYPE_ERASER) },
                capture.records,
            )
        } finally {
            original.recycle()
        }
    }

    @Test
    fun finalPenUpPacketFollowsHistoricalMovesWithoutExtraMoveOrDuplicateCurrent() {
        for (action in listOf(MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL)) {
            val original = batchedPenEvent(action = action)
            try {
                val capture = PacketCapture()
                val dispatcher = StylusMotionDispatcher({ capture.processor.onTouchEvent(it) })
                assertTrue(dispatcher.dispatch(original))
                val finalChange = if (action == MotionEvent.ACTION_UP) 6L else 0L
                assertEquals(
                    bendSamples.mapIndexed { index, sample ->
                        expected(original, sample,
                            change = if (index == bendSamples.lastIndex) finalChange else 5L)
                    },
                    capture.records,
                )
            } finally {
                original.recycle()
            }
        }
    }

    private fun assertPacketReplay(samples: List<PenSample>) {
        val original = batchedPenEvent(samples)
        try {
            val before = snapshot(original)
            val capture = PacketCapture()
            val dispatcher = StylusMotionDispatcher({ event ->
                assertEquals(0, event.historySize)
                capture.processor.onTouchEvent(event)
            })
            assertTrue(dispatcher.dispatch(original))
            assertEquals(samples.map { expected(original, it) }, capture.records)
            assertEquals(samples.size, capture.packetCount)
            assertEquals(before, snapshot(original))
        } finally {
            original.recycle()
        }
    }

    private fun expected(
        event: MotionEvent,
        sample: PenSample,
        tool: Int = MotionEvent.TOOL_TYPE_STYLUS,
        change: Long = 5L,
    ): PointerPacket {
        return PointerPacket(
            timeMicros = sample.time * 1000L,
            change = change,
            kind = if (tool == MotionEvent.TOOL_TYPE_ERASER) 3L else 2L,
            device = (event.getPointerId(0).toLong() shl 3) or tool.toLong(),
            x = sample.x.toDouble(),
            y = sample.y.toDouble(),
            buttons = if (tool == MotionEvent.TOOL_TYPE_ERASER) 0L
                else ((event.buttonState shr 4) and 0xF).toLong(),
            pressure = sample.pressure.toDouble(),
            orientation = (sample.pressure * 0.2f).toDouble(),
            tilt = if (tool == MotionEvent.TOOL_TYPE_ERASER) 0.0
                else (sample.pressure * 0.4f).toDouble(),
        )
    }

    private data class PointerPacket(
        val timeMicros: Long,
        val change: Long,
        val kind: Long,
        val device: Long,
        val x: Double,
        val y: Double,
        val buttons: Long,
        val pressure: Double,
        val orientation: Double,
        val tilt: Double,
    )

    private class PacketCapture {
        val records = mutableListOf<PointerPacket>()
        var packetCount = 0
            private set

        // Default-answer capture avoids Kotlin's nullable Mockito matchers and
        // constructs neither FlutterJNI nor a native Flutter engine/surface.
        private val renderer = Mockito.mock(FlutterRenderer::class.java, Answer<Any?> { call ->
            if (call.method.name == "dispatchPointerDataPacket") {
                packetCount++
                val packet = call.getArgument<ByteBuffer>(0).duplicate().order(ByteOrder.LITTLE_ENDIAN)
                val length = call.getArgument<Int>(1)
                // Field indices/width match the installed AndroidTouchProcessor
                // and pointer_data.cc (Flutter 3.50.1). Read while the packet is live.
                val recordBytes = 36 * java.lang.Long.BYTES
                assertEquals(0, length % recordBytes)
                var offset = 0
                while (offset < length) {
                    fun longField(index: Int) = packet.getLong(offset + index * java.lang.Long.BYTES)
                    fun doubleField(index: Int) = packet.getDouble(offset + index * java.lang.Long.BYTES)
                    records.add(
                        PointerPacket(
                            timeMicros = longField(1), change = longField(2), kind = longField(3),
                            device = longField(5), x = doubleField(7), y = doubleField(8),
                            buttons = longField(11), pressure = doubleField(14),
                            orientation = doubleField(24), tilt = doubleField(25),
                        ),
                    )
                    offset += recordBytes
                }
            }
            null
        })

        val processor = AndroidTouchProcessor(renderer, false)
    }
}
