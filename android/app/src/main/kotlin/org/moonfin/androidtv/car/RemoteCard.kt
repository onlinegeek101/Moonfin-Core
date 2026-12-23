package org.moonfin.androidtv.car

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface

/**
 * The remote's hero: the title's backdrop with the player bar drawn on it,
 * like the now-playing card in Apple's TV remote. Templates have no progress
 * bar of their own, so it's part of the picture.
 */
object RemoteCard {
    private const val W = 1280
    private const val H = 720

    fun render(hero: Bitmap?, positionMs: Long, durationMs: Long?, paused: Boolean): Bitmap {
        val out = Bitmap.createBitmap(W, H, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        if (hero != null) {
            // Cover: fill the card, crop the overflow evenly.
            val scale = maxOf(W.toFloat() / hero.width, H.toFloat() / hero.height)
            val w = hero.width * scale
            val h = hero.height * scale
            canvas.drawBitmap(hero, null, RectF((W - w) / 2, (H - h) / 2, (W + w) / 2, (H + h) / 2), paint)
        } else {
            paint.shader = LinearGradient(0f, 0f, W.toFloat(), H.toFloat(), 0xFF1C1F2E.toInt(), 0xFF3A224A.toInt(), Shader.TileMode.CLAMP)
            canvas.drawRect(0f, 0f, W.toFloat(), H.toFloat(), paint)
        }
        // Fade the bottom so the bar reads on any picture.
        paint.shader = LinearGradient(0f, H * 0.55f, 0f, H.toFloat(), 0x00000000, 0xD0000000.toInt(), Shader.TileMode.CLAMP)
        canvas.drawRect(0f, 0f, W.toFloat(), H.toFloat(), paint)
        paint.shader = null

        val left = 64f
        val right = W - 64f
        val barY = H - 92f
        val fraction = if (durationMs != null && durationMs > 0) (positionMs.toFloat() / durationMs).coerceIn(0f, 1f) else 0f
        paint.color = 0x55FFFFFF
        canvas.drawRoundRect(RectF(left, barY - 6, right, barY + 6), 6f, 6f, paint)
        paint.color = 0xFFFFFFFF.toInt()
        canvas.drawRoundRect(RectF(left, barY - 6, left + (right - left) * fraction, barY + 6), 6f, 6f, paint)

        paint.textSize = 40f
        paint.typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        paint.color = 0xE6FFFFFF.toInt()
        canvas.drawText(clock(positionMs), left, barY + 62, paint)
        if (durationMs != null && durationMs > 0) {
            val rest = "-" + clock(durationMs - positionMs)
            canvas.drawText(rest, right - paint.measureText(rest), barY + 62, paint)
        }
        if (paused) {
            // Two bars, top left, so a glance says it's paused.
            paint.color = 0xE6FFFFFF.toInt()
            canvas.drawRoundRect(RectF(left, 56f, left + 22, 136f), 6f, 6f, paint)
            canvas.drawRoundRect(RectF(left + 40, 56f, left + 62, 136f), 6f, 6f, paint)
        }
        return out
    }

    fun clock(ms: Long): String {
        val total = (ms.coerceAtLeast(0) / 1000)
        val h = total / 3600
        val m = (total % 3600) / 60
        val s = total % 60
        return if (h > 0) "%d:%02d:%02d".format(h, m, s) else "%d:%02d".format(m, s)
    }
}
