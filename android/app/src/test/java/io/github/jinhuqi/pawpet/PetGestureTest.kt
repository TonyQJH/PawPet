package io.github.jinhuqi.pawpet

import io.github.jinhuqi.pawpet.PetGesture.Result
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PetGestureTest {
    private val gesture = PetGesture()

    @Test fun cancellationClearsTapAndPendingHold() {
        gesture.begin()
        assertEquals(Result.TAP, gesture.finish(1000, false))
        gesture.begin()
        assertEquals(Result.NONE, gesture.finish(1100, true))
        assertFalse(gesture.hold())
        assertEquals(Result.NONE, gesture.finish(1120, false))
        gesture.begin()
        assertEquals(Result.TAP, gesture.finish(1200, false))
        gesture.begin()
        assertEquals(Result.DOUBLE_TAP, gesture.finish(1450, false))
    }

    @Test fun interruptedDragEndsOnceAndNeverSnaps() {
        gesture.begin()
        assertTrue(gesture.startDrag())
        assertFalse(gesture.hold())
        assertEquals(Result.CANCEL_DRAG, gesture.finish(1000, true))
        assertFalse(gesture.active)
        assertEquals(Result.NONE, gesture.finish(1100, false))
        gesture.begin()
        assertTrue(gesture.startDrag())
        assertEquals(Result.DROP, gesture.finish(1200, false))
    }

    @Test fun longPressAndEdgePopDoNotCountTowardFeeding() {
        gesture.begin()
        assertTrue(gesture.hold())
        assertFalse(gesture.startDrag())
        assertEquals(Result.NONE, gesture.finish(1000, false))
        gesture.begin()
        assertEquals(Result.TAP, gesture.finish(1050, false, allowDoubleTap = false))
        gesture.begin()
        assertEquals(Result.TAP, gesture.finish(1100, false))
    }
}
