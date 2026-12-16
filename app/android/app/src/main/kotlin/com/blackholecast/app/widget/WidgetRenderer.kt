package com.blackholecast.app.widget

import android.app.ActivityManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.view.KeyEvent
import android.view.View
import android.widget.RemoteViews
import com.blackholecast.app.R

/**
 * Builds the RemoteViews of both widget sizes from what the Dart
 * `WidgetPublisher` stored (keys: `lib/data/widget/widget_publisher.dart`).
 * Nothing else is read: no feed URLs or tokens exist on this side.
 *
 * Colours come from the layouts' resources (values / values-night), so the
 * launcher re-resolves them when the system theme changes.
 */
object WidgetRenderer {
    private const val DEFAULT_SKIP_SECONDS = 30
    private const val MEDIA_BUTTON_RECEIVER = "com.ryanheise.audioservice.MediaButtonReceiver"
    private const val AUDIO_SERVICE = "com.ryanheise.audioservice.AudioService"

    /** The Dart publisher's progress throttle (`widgetProgressInterval`). */
    private const val PROGRESS_INTERVAL_MS = 15_000L

    /** A `playing` older than this is stale: the app that wrote it is gone. */
    const val MAX_PLAYING_AGE_MS = 2 * PROGRESS_INTERVAL_MS

    /**
     * Whether the stored state may be drawn as playing: it says so, it was
     * published recently (a playing app republishes at least every
     * [PROGRESS_INTERVAL_MS]) and the audio service is still running. After a
     * process death the stored `playing` would otherwise stay forever.
     */
    fun isPlaying(stored: Boolean, publishedAtMs: Long?, nowMs: Long, serviceRunning: Boolean): Boolean {
        if (!stored || publishedAtMs == null) return false
        val age = nowMs - publishedAtMs
        return age in 0..MAX_PLAYING_AGE_MS && serviceRunning
    }

    @Suppress("DEPRECATION")
    private fun audioServiceRunning(context: Context): Boolean = try {
        val manager = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        manager.getRunningServices(Int.MAX_VALUE).any {
            it.service.className == AUDIO_SERVICE && it.service.packageName == context.packageName
        }
    } catch (e: Exception) {
        false
    }

    fun render(context: Context, prefs: SharedPreferences, large: Boolean): RemoteViews {
        val views = RemoteViews(
            context.packageName,
            if (large) R.layout.widget_large else R.layout.widget_compact,
        )
        val has = prefs.getBoolean("has_episode", false)
        val title = prefs.getString("title", null)

        views.setOnClickPendingIntent(R.id.widget_content, openApp(context))
        if (!has || title == null) {
            views.setTextViewText(R.id.widget_title, context.getString(R.string.widget_nothing_playing))
            views.setTextViewText(R.id.widget_subtitle, context.getString(R.string.widget_open_app))
            views.setImageViewResource(R.id.widget_artwork, R.drawable.ic_widget_podcast)
            views.setViewVisibility(R.id.widget_play, View.GONE)
            views.setViewVisibility(R.id.widget_skip, View.GONE)
            if (large) {
                views.setViewVisibility(R.id.widget_progress, View.GONE)
                views.setViewVisibility(R.id.widget_next, View.GONE)
            }
            return views
        }

        views.setTextViewText(R.id.widget_title, title)
        // A live station (D52): the station name over the stream's title, else
        // "Live"; play and pause only, no skip, progress or next episode.
        val live = prefs.getBoolean("live", false)
        val subtitle = prefs.getString("podcast", "") ?: ""
        views.setTextViewText(
            R.id.widget_subtitle,
            if (live && subtitle.isEmpty()) context.getString(R.string.widget_live) else subtitle,
        )
        bindArtwork(views, prefs.getString("artwork_path", null))

        val storedPlaying = prefs.getBoolean("playing", false)
        val playing = isPlaying(
            storedPlaying,
            number(prefs, "published_at_ms")?.toLong(),
            System.currentTimeMillis(),
            storedPlaying && audioServiceRunning(context),
        )
        views.setViewVisibility(R.id.widget_play, View.VISIBLE)
        views.setImageViewResource(
            R.id.widget_play_icon,
            if (playing) R.drawable.ic_widget_pause else R.drawable.ic_widget_play,
        )
        views.setContentDescription(
            R.id.widget_play,
            context.getString(if (playing) R.string.widget_pause else R.string.widget_play),
        )
        views.setOnClickPendingIntent(
            R.id.widget_play,
            mediaButton(context, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE),
        )

        if (live) {
            views.setViewVisibility(R.id.widget_skip, View.GONE)
        } else {
            // audio_service maps KEYCODE_MEDIA_FAST_FORWARD to the handler's
            // fastForward, which skips by the user's skip-forward seconds.
            val skip = number(prefs, "skip_forward_s")?.toInt() ?: DEFAULT_SKIP_SECONDS
            views.setViewVisibility(R.id.widget_skip, View.VISIBLE)
            views.setTextViewText(R.id.widget_skip_label, skip.toString())
            views.setContentDescription(
                R.id.widget_skip,
                context.getString(R.string.widget_skip_forward, skip),
            )
            views.setOnClickPendingIntent(
                R.id.widget_skip,
                mediaButton(context, KeyEvent.KEYCODE_MEDIA_FAST_FORWARD),
            )
        }

        if (large && live) {
            views.setViewVisibility(R.id.widget_progress, View.INVISIBLE)
            views.setViewVisibility(R.id.widget_next, View.GONE)
        } else if (large) {
            val duration = number(prefs, "duration_ms")?.toLong() ?: 0L
            val position = number(prefs, "position_ms")?.toLong() ?: 0L
            if (duration > 0) {
                val fraction = (position.toDouble() / duration).coerceIn(0.0, 1.0)
                views.setViewVisibility(R.id.widget_progress, View.VISIBLE)
                views.setProgressBar(R.id.widget_progress, 1000, (fraction * 1000).toInt(), false)
            } else {
                views.setViewVisibility(R.id.widget_progress, View.INVISIBLE)
            }
            val next = prefs.getString("next_title", null)
            if (next.isNullOrEmpty()) {
                views.setViewVisibility(R.id.widget_next, View.GONE)
            } else {
                views.setViewVisibility(R.id.widget_next, View.VISIBLE)
                views.setTextViewText(R.id.widget_next, context.getString(R.string.widget_up_next, next))
            }
        }
        return views
    }

    private fun number(prefs: SharedPreferences, key: String): Number? = prefs.all[key] as? Number

    private fun bindArtwork(views: RemoteViews, path: String?) {
        val bitmap = path?.let { rounded(BitmapFactory.decodeFile(it)) }
        if (bitmap != null) {
            views.setImageViewBitmap(R.id.widget_artwork, bitmap)
        } else {
            views.setImageViewResource(R.id.widget_artwork, R.drawable.ic_widget_podcast)
        }
    }

    /** The artwork file is at most 256 px; the corners are rounded here. */
    private fun rounded(source: Bitmap?): Bitmap? {
        if (source == null) return null
        val out = Bitmap.createBitmap(source.width, source.height, Bitmap.Config.ARGB_8888)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.shader = BitmapShader(source)
        val radius = minOf(source.width, source.height) * 0.14f
        Canvas(out).drawRoundRect(RectF(0f, 0f, source.width.toFloat(), source.height.toFloat()), radius, radius, paint)
        return out
    }

    @Suppress("FunctionName")
    private fun BitmapShader(bitmap: Bitmap) =
        android.graphics.BitmapShader(bitmap, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)

    private fun openApp(context: Context): PendingIntent {
        val intent = context.packageManager.getLaunchIntentForPackage(context.packageName)
            ?: Intent()
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
        return PendingIntent.getActivity(
            context, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    /** A media button press for audio_service's receiver (works without the app open). */
    private fun mediaButton(context: Context, keyCode: Int): PendingIntent {
        val intent = Intent(Intent.ACTION_MEDIA_BUTTON).apply {
            component = ComponentName(context.packageName, MEDIA_BUTTON_RECEIVER)
            putExtra(Intent.EXTRA_KEY_EVENT, KeyEvent(KeyEvent.ACTION_DOWN, keyCode))
        }
        return PendingIntent.getBroadcast(
            context, keyCode, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }
}
