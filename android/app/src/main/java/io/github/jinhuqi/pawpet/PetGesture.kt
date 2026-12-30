package io.github.jinhuqi.pawpet

/** A cancelled touch must never count as a tap or complete a double-tap. */
internal class PetGesture {
    private enum class Phase { IDLE, PRESSED, DRAGGING, HELD }
    enum class Result { NONE, TAP, DOUBLE_TAP, DROP, CANCEL_DRAG }

    private var phase = Phase.IDLE
    private var lastTap: Long? = null
    val active get() = phase != Phase.IDLE
    val dragging get() = phase == Phase.DRAGGING

    fun begin() { phase = Phase.PRESSED }

    fun startDrag(): Boolean {
        if (phase != Phase.PRESSED) return false
        phase = Phase.DRAGGING
        return true
    }

    fun hold(): Boolean {
        if (phase != Phase.PRESSED) return false
        phase = Phase.HELD
        return true
    }

    fun finish(now: Long, cancelled: Boolean, allowDoubleTap: Boolean = true): Result {
        val previous = phase
        val priorTap = lastTap
        phase = Phase.IDLE
        lastTap = null
        if (previous == Phase.DRAGGING) return if (cancelled) Result.CANCEL_DRAG else Result.DROP
        if (cancelled || previous != Phase.PRESSED) return Result.NONE
        if (allowDoubleTap) {
            if (priorTap != null && now - priorTap in 0L..299L) return Result.DOUBLE_TAP
            lastTap = now
        }
        return Result.TAP
    }
}
