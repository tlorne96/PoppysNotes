package com.example.notebook_pro

import android.graphics.Matrix
import android.view.InputDevice
import android.view.MotionEvent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class StylusMotionDispatcherTest {
    @Test
    fun addBatchBendPreservesEveryCoordinateAxisPressureAndTimestampExactlyOnce() {
        assertReplay(batchedPenEvent())
    }

    @Test
    fun addBatchRoundOWithCoincidentEndpointsKeepsAllIntermediateNativeSamples() {
        val original = batchedPenEvent(roundOSamples)
        assertEquals(roundOSamples.size - 1, original.historySize)
        assertEquals(original.getHistoricalX(0), original.x, 0f)
        assertEquals(original.getHistoricalY(0), original.y, 0f)
        assertReplay(original)
    }

    @Test
    fun eraserUsesSameLosslessContactPath() {
        assertReplay(batchedPenEvent(tools = intArrayOf(MotionEvent.TOOL_TYPE_ERASER)))
    }

    @Test
    fun mixedFingerAndPenKeepBothOriginalIdsPropertiesAxesAndSource() {
        assertReplay(
            batchedPenEvent(
                tools = intArrayOf(MotionEvent.TOOL_TYPE_FINGER, MotionEvent.TOOL_TYPE_STYLUS),
                ids = intArrayOf(3, 19),
                source = InputDevice.SOURCE_TOUCHSCREEN,
            ),
        )
    }

    @Test
    fun mixedPenAndEraserKeepNonSequentialIdsAndButtonState() {
        assertReplay(
            batchedPenEvent(
                tools = intArrayOf(MotionEvent.TOOL_TYPE_STYLUS, MotionEvent.TOOL_TYPE_ERASER),
                ids = intArrayOf(23, 2),
            ),
        )
    }

    @Test
    fun finalUpKeepsRealActionAfterHistoricalMovesEvenAtZeroPressure() {
        assertReplay(
            batchedPenEvent(
                bendSamples.dropLast(1) + bendSamples.last().copy(pressure = 0f),
                action = MotionEvent.ACTION_UP,
            ),
        )
    }

    @Test
    fun penPointerUpKeepsRealActionIndexAndAllPreviousContactPointers() {
        assertReplay(
            batchedPenEvent(
                tools = intArrayOf(MotionEvent.TOOL_TYPE_FINGER, MotionEvent.TOOL_TYPE_STYLUS),
                ids = intArrayOf(3, 19),
                action = MotionEvent.ACTION_POINTER_UP or
                    (1 shl MotionEvent.ACTION_POINTER_INDEX_SHIFT),
            ),
        )
    }

    @Test
    fun unrelatedFingerPointerUpIsNotConvertedIntoCurrentPenMovement() {
        assertReplay(
            batchedPenEvent(
                tools = intArrayOf(MotionEvent.TOOL_TYPE_FINGER, MotionEvent.TOOL_TYPE_STYLUS),
                ids = intArrayOf(3, 19),
                action = MotionEvent.ACTION_POINTER_UP,
            ),
        )
    }

    @Test
    fun cancellationReplaysResidualHistoryThenCancelsOnceWithoutInventingUp() {
        assertReplay(batchedPenEvent(action = MotionEvent.ACTION_CANCEL))
    }

    @Test
    fun offsetLocalCoordinatesAndOriginalRawOffsetsArePreserved() {
        val original = batchedPenEvent()
        original.offsetLocation(37f, -19f)
        assertReplay(original)
    }

    @Test
    fun transformedLocalCoordinatesAreNotTransformedTwice() {
        val original = batchedPenEvent()
        val matrix = Matrix().apply { setScale(2f, 3f) }
        original.transform(matrix)
        // Read this original batch, not independently transformed one-point
        // events: Robolectric's legacy transform preserves only the current raw
        // point and changes historical raw offsets. That is not Android 14's
        // affine native implementation, and is not a valid single-event oracle.
        val nativePtr = MotionEvent::class.java.getDeclaredField("mNativePtr").apply {
            isAccessible = true
        }.getLong(original)
        val rawAxis = MotionEvent::class.java.getDeclaredMethod(
            "nativeGetRawAxisValue", java.lang.Long.TYPE, Integer.TYPE, Integer.TYPE, Integer.TYPE,
        ).apply { isAccessible = true }
        val rawSamples = (0 until original.historySize).map { history ->
            Pair(
                rawAxis.invoke(null, nativePtr, MotionEvent.AXIS_X, 0, history) as Float,
                rawAxis.invoke(null, nativePtr, MotionEvent.AXIS_Y, 0, history) as Float,
            )
        } + Pair(original.rawX, original.rawY)
        assertReplay(original, rawSamples)
    }

    @Test
    fun translationOnlyBatchMappingRequiresNoNormalizationMatrix() {
        assertEquals(null, batchReplayTransform(0f, 0f, 1024f, 0f, 0f, 1024f))
    }

    @Test
    fun androidAffineScaleBatchMappingNormalizesThenRestoresLocalCoordinates() {
        // T(raw)=(2x+5,3y-7); native addBatch subtracts t=(5,-7).
        // Its observable input-to-local mapping B is (2x-5,3y+14).
        val forward = batchReplayTransform(-5f, 14f, 2043f, 14f, -5f, 3086f)!!
        val inverse = Matrix()
        assertTrue(forward.invert(inverse))
        val local = floatArrayOf(45f, 53f)
        inverse.mapPoints(local)
        // Matrix inversion includes 1/3: allow float rounding in this math-only
        // check, not sample loss. The real replay/packet comparisons stay exact.
        assertEquals(25f, local[0], 0.00001f) // rawX + native translation
        assertEquals(13f, local[1], 0.00001f) // rawY + native translation
        forward.mapPoints(local)
        assertEquals(45f, local[0], 0.00001f)
        assertEquals(53f, local[1], 0.00001f)
    }

    @Test
    fun androidQuarterTurnBatchMappingNormalizesWithoutDoubleRotation() {
        // T(raw)=(-y+7,x+11); B(input)=(-y+18,x+4).
        val forward = batchReplayTransform(18f, 4f, 18f, 1028f, -1006f, 4f)!!
        val inverse = Matrix()
        assertTrue(forward.invert(inverse))
        val local = floatArrayOf(-13f, 31f)
        inverse.mapPoints(local)
        assertEquals(27f, local[0], 0f)
        assertEquals(31f, local[1], 0f)
        forward.mapPoints(local)
        assertEquals(-13f, local[0], 0f)
        assertEquals(31f, local[1], 0f)
    }

    @Test
    fun historyAwareDownstreamAlsoSeesEachSampleOnlyOnce() {
        val original = batchedPenEvent(roundOSamples)
        try {
            val expected = snapshot(original).samples
            val received = mutableListOf<SampleSnapshot>()
            val dispatcher = StylusMotionDispatcher({ delivered ->
                // Model a future embedding/platform view that reads all history.
                received.addAll(snapshot(delivered).samples)
                true
            })
            assertTrue(dispatcher.dispatch(original))
            assertEquals(expected, received)
        } finally {
            original.recycle()
        }
    }

    @Test
    fun historyFreePenEventUsesSameObjectAndOriginalResult() {
        assertOriginalPath(batchedPenEvent(listOf(bendSamples.last())), handled = false)
    }

    @Test
    fun fingerOnlyBatchedEventIsUnchangedAndStillContainsHistory() {
        assertOriginalPath(batchedPenEvent(tools = intArrayOf(MotionEvent.TOOL_TYPE_FINGER)))
    }

    @Test
    fun mouseBatchedEventIsUnchanged() {
        assertOriginalPath(
            batchedPenEvent(
                tools = intArrayOf(MotionEvent.TOOL_TYPE_MOUSE), source = InputDevice.SOURCE_MOUSE,
            ),
        )
    }

    @Test
    fun penHoverHistoryAndScrollRemainOnOriginalPath() {
        for (action in listOf(MotionEvent.ACTION_HOVER_MOVE, MotionEvent.ACTION_SCROLL)) {
            assertOriginalPath(batchedPenEvent(action = action))
        }
    }

    @Test
    fun pointerDownDoesNotFabricateMovesForNewlyContactingPointer() {
        assertOriginalPath(
            batchedPenEvent(
                tools = intArrayOf(MotionEvent.TOOL_TYPE_FINGER, MotionEvent.TOOL_TYPE_STYLUS),
                ids = intArrayOf(3, 19),
                action = MotionEvent.ACTION_POINTER_DOWN or
                    (1 shl MotionEvent.ACTION_POINTER_INDEX_SHIFT),
            ),
        )
    }

    @Test
    fun unbufferedDispatchRequestedOnlyForPenDownIncludingMixedPointerDown() {
        val requestedActions = mutableListOf<Int>()
        val deliveredActions = mutableListOf<Int>()
        val order = mutableListOf<String>()
        val dispatcher = StylusMotionDispatcher(
            dispatchTouchEvent = {
                deliveredActions.add(it.action)
                order.add("dispatch")
                true
            },
            requestUnbufferedDispatch = {
                requestedActions.add(it.action)
                order.add("request")
            },
        )
        val penDown = batchedPenEvent(listOf(bendSamples.first()), action = MotionEvent.ACTION_DOWN)
        val eraserDown = batchedPenEvent(
            listOf(bendSamples.first()), tools = intArrayOf(MotionEvent.TOOL_TYPE_ERASER),
            action = MotionEvent.ACTION_DOWN,
        )
        val mixedPenDown = batchedPenEvent(
            listOf(bendSamples.first()),
            tools = intArrayOf(MotionEvent.TOOL_TYPE_FINGER, MotionEvent.TOOL_TYPE_STYLUS),
            ids = intArrayOf(3, 19),
            action = MotionEvent.ACTION_POINTER_DOWN or
                (1 shl MotionEvent.ACTION_POINTER_INDEX_SHIFT),
        )
        val fingerDown = batchedPenEvent(
            listOf(bendSamples.first()), tools = intArrayOf(MotionEvent.TOOL_TYPE_FINGER),
            action = MotionEvent.ACTION_DOWN,
        )
        val unrelatedFingerDown = batchedPenEvent(
            listOf(bendSamples.first()),
            tools = intArrayOf(MotionEvent.TOOL_TYPE_STYLUS, MotionEvent.TOOL_TYPE_FINGER),
            ids = intArrayOf(7, 3),
            action = MotionEvent.ACTION_POINTER_DOWN or
                (1 shl MotionEvent.ACTION_POINTER_INDEX_SHIFT),
        )
        val penMove = batchedPenEvent(listOf(bendSamples.last()))
        val events = listOf(penDown, eraserDown, mixedPenDown, fingerDown, unrelatedFingerDown, penMove)
        try {
            events.forEach { assertTrue(dispatcher.dispatch(it)) }
            assertEquals(listOf(penDown.action, eraserDown.action, mixedPenDown.action), requestedActions)
            assertEquals(events.map { it.action }, deliveredActions)
            assertEquals(
                listOf("request", "dispatch", "request", "dispatch", "request", "dispatch",
                    "dispatch", "dispatch", "dispatch"),
                order,
            )
        } finally {
            events.forEach { it.recycle() }
        }
    }

    @Test
    fun dispatchNeverShortCircuitsAndReturnsHandledIfAnySampleWasHandled() {
        val original = batchedPenEvent()
        try {
            var calls = 0
            val dispatcher = StylusMotionDispatcher({
                calls++
                calls == 1
            })
            assertTrue(dispatcher.dispatch(original))
            assertEquals(bendSamples.size, calls)
        } finally {
            original.recycle()
        }
    }

    @Test
    fun allUnhandledSamplesReturnFalseButAreAllDelivered() {
        val original = batchedPenEvent()
        try {
            var calls = 0
            val dispatcher = StylusMotionDispatcher({ calls++; false })
            assertFalse(dispatcher.dispatch(original))
            assertEquals(bendSamples.size, calls)
        } finally {
            original.recycle()
        }
    }

    @Test
    fun synthesizedEventsAreRecycledAfterSuccessfulDispatchNotTheOriginal() {
        val original = batchedPenEvent()
        try {
            val before = snapshot(original)
            val delivered = mutableListOf<MotionEvent>()
            StylusMotionDispatcher({
                assertNotSame(original, it)
                delivered.add(it)
                true
            }).dispatch(original)
            assertEquals(bendSamples.size, delivered.size)
            delivered.forEach(::assertRecycled)
            assertEquals(before, snapshot(original))
        } finally {
            original.recycle()
        }
    }

    @Test
    fun historicalDispatchFailureRecyclesSyntheticAndLeavesOriginalUntouched() {
        assertFailureRecycles(failAt = 2)
    }

    @Test
    fun currentDispatchFailureRecyclesSyntheticAndLeavesOriginalUntouched() {
        assertFailureRecycles(failAt = bendSamples.size)
    }

    @Test
    fun failureOnOriginalFastPathNeverRecyclesCallerEvent() {
        val original = batchedPenEvent(listOf(bendSamples.first()))
        try {
            val before = snapshot(original)
            val failure = IllegalStateException("view failure")
            val thrown = assertThrows(IllegalStateException::class.java) {
                StylusMotionDispatcher({ throw failure }).dispatch(original)
            }
            assertSame(failure, thrown)
            assertEquals(before, snapshot(original))
        } finally {
            original.recycle()
        }
    }

    private fun assertReplay(
        original: MotionEvent,
        rawSamples: List<Pair<Float, Float>>? = null,
    ) {
        try {
            val before = snapshot(original)
            assertTrue(original.historySize > 0)
            val received = mutableListOf<EventSnapshot>()
            val dispatcher = StylusMotionDispatcher({ event ->
                assertNotSame(original, event)
                assertEquals(0, event.historySize)
                received.add(snapshot(event))
                true
            })
            assertTrue(dispatcher.dispatch(original))
            assertEquals(before.samples.size, received.size)
            assertEquals(before.samples, received.map { it.samples.single() })
            assertEquals(
                List(before.samples.size - 1) { MotionEvent.ACTION_MOVE } + before.action,
                received.map { it.action },
            )
            received.forEachIndexed { index, delivered ->
                // Compare every piece of event-level metadata, allowing only the
                // intended sample/time/action and corresponding raw-coordinate change.
                assertEquals(
                    before.copy(
                        action = delivered.action, samples = delivered.samples,
                        rawX = delivered.rawX, rawY = delivered.rawY,
                    ),
                    delivered,
                )
                val originalCurrent = before.samples.last().pointers.first().axes
                val current = delivered.samples.single().pointers.first().axes
                if (rawSamples != null) {
                    assertEquals(rawSamples[index].first, delivered.rawX, 0f)
                    assertEquals(rawSamples[index].second, delivered.rawY, 0f)
                } else {
                    assertEquals(before.rawX - originalCurrent[MotionEvent.AXIS_X],
                        delivered.rawX - current[MotionEvent.AXIS_X], 0f)
                    assertEquals(before.rawY - originalCurrent[MotionEvent.AXIS_Y],
                        delivered.rawY - current[MotionEvent.AXIS_Y], 0f)
                }
            }
            assertEquals(before, snapshot(original))
        } finally {
            original.recycle()
        }
    }

    private fun assertOriginalPath(original: MotionEvent, handled: Boolean = true) {
        try {
            val before = snapshot(original)
            var calls = 0
            val dispatcher = StylusMotionDispatcher({ delivered ->
                calls++
                assertSame(original, delivered)
                assertEquals(before, snapshot(delivered))
                handled
            })
            assertEquals(handled, dispatcher.dispatch(original))
            assertEquals(1, calls)
            assertEquals(before, snapshot(original))
        } finally {
            original.recycle()
        }
    }

    private fun assertFailureRecycles(failAt: Int) {
        val original = batchedPenEvent()
        try {
            val before = snapshot(original)
            val delivered = mutableListOf<MotionEvent>()
            val failure = IllegalStateException("view failure")
            val dispatcher = StylusMotionDispatcher({ event ->
                delivered.add(event)
                if (delivered.size == failAt) throw failure
                true
            })
            val thrown = assertThrows(IllegalStateException::class.java) {
                dispatcher.dispatch(original)
            }
            assertSame(failure, thrown)
            assertEquals(failAt, delivered.size)
            delivered.forEach(::assertRecycled)
            assertEquals(before, snapshot(original))
        } finally {
            original.recycle()
        }
    }

    private fun assertRecycled(event: MotionEvent) {
        // Android InputEvent rejects a second recycle; this checks the real
        // synthesized object, without mocking MotionEvent or taking ownership.
        assertThrows(RuntimeException::class.java) { event.recycle() }
    }
}
