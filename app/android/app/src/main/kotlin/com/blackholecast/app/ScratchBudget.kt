package com.blackholecast.app

import java.io.IOException

/**
 * The room incoming audio may take in the scratch folder, shared by every
 * copy in the process (a share and a watched-folder scan copy on different
 * threads, so the limit is one object, not one per worker). Pure Kotlin, unit
 * tested on the JVM.
 *
 * A copy [reserve]s its declared size (one [chunk] when the provider declares
 * none) before writing, [grow]s the reservation as it counts bytes, and
 * [release]s it when it ends, successfully or not (the finished file then counts
 * as settled, through [settledBytes], until Dart imports and deletes it).
 * Settled bytes plus every reservation never pass [maxStaged].
 *
 * A refusal is [TooLarge]: `transient` when only the shared room is missing (a
 * later attempt may fit), permanent when the file alone is over [maxFile] or
 * [maxStaged].
 */
class ScratchBudget(
    val maxFile: Long,
    val maxStaged: Long,
    private val chunk: Long = 1024L * 1024,
    private val settledBytes: () -> Long,
) {
    class TooLarge(val transient: Boolean) : IOException("too large")

    private val reserved = HashMap<String, Long>()

    @Synchronized
    fun reserve(key: String, declared: Long?) {
        // A missing or invalid (negative) size is unknown, never credit.
        val size = if (declared == null || declared < 0) chunk else declared
        if (size > maxFile || size > maxStaged) throw TooLarge(false)
        if (settledBytes() + totalReserved() + size > maxStaged) throw TooLarge(true)
        reserved[key] = size
    }

    /** The copy has counted [counted] bytes: make the reservation cover them. */
    @Synchronized
    fun grow(key: String, counted: Long) {
        if (counted > maxFile || counted > maxStaged) throw TooLarge(false)
        val current = reserved[key] ?: 0L
        if (counted <= current) return
        val size = minOf(maxFile, maxStaged, counted + chunk).coerceAtLeast(counted)
        if (settledBytes() + totalReserved() - current + size > maxStaged) throw TooLarge(true)
        reserved[key] = size
    }

    @Synchronized
    fun release(key: String) {
        reserved.remove(key)
    }

    @Synchronized
    fun isReserved(key: String): Boolean = reserved.containsKey(key)

    @Synchronized
    fun reservedFor(key: String): Long = reserved[key] ?: 0L

    @Synchronized
    fun totalReserved(): Long = reserved.values.sum()
}
