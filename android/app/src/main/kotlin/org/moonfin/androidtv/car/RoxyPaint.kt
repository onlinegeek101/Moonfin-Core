package org.moonfin.androidtv.car

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.text.TextUtils
import androidx.core.content.res.ResourcesCompat
import org.moonfin.androidtv.R

/**
 * Roxy's look on the car screen, drawn by hand: burgundy, gold and cream
 * over full-bleed artwork, DM Serif Display for titles and Inter for the
 * rest (both under the SIL Open Font License, bundled in res/font). All
 * sizes are in design units: the content area is 600 tall, as in the
 * mockups, and the width is whatever the screen gives.
 */
class RoxyPaint(context: Context) {
    val display: Typeface = font(context, R.font.roxy_display, Typeface.SERIF)
    val medium: Typeface = font(context, R.font.roxy_inter_medium, Typeface.DEFAULT)
    val semibold: Typeface = font(context, R.font.roxy_inter_semibold, Typeface.DEFAULT_BOLD)
    val bold: Typeface = font(context, R.font.roxy_inter_bold, Typeface.DEFAULT_BOLD)

    private val fill = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val text = TextPaint(Paint.ANTI_ALIAS_FLAG)

    private fun font(context: Context, id: Int, fallback: Typeface): Typeface =
        runCatching { ResourcesCompat.getFont(context, id) }.getOrNull() ?: fallback

    fun rect(c: Canvas, r: RectF, color: Int, radius: Float = 0f) {
        fill.shader = null
        fill.style = Paint.Style.FILL
        fill.color = color
        if (radius > 0) c.drawRoundRect(r, radius, radius, fill) else c.drawRect(r, fill)
    }

    fun stroke(c: Canvas, r: RectF, color: Int, width: Float, radius: Float) {
        fill.shader = null
        fill.style = Paint.Style.STROKE
        fill.strokeWidth = width
        fill.color = color
        c.drawRoundRect(r, radius, radius, fill)
        fill.style = Paint.Style.FILL
    }

    fun circle(c: Canvas, cx: Float, cy: Float, r: Float, color: Int) {
        fill.shader = null
        fill.color = color
        c.drawCircle(cx, cy, r, fill)
    }

    /** A vertical or horizontal fade from [from] to [to] across [r]. */
    fun fade(c: Canvas, r: RectF, from: Int, to: Int, horizontal: Boolean, start: Float = 0f, end: Float = 1f) {
        fill.shader = if (horizontal) {
            LinearGradient(r.left + r.width() * start, 0f, r.left + r.width() * end, 0f, from, to, Shader.TileMode.CLAMP)
        } else {
            LinearGradient(0f, r.top + r.height() * start, 0f, r.top + r.height() * end, from, to, Shader.TileMode.CLAMP)
        }
        c.drawRect(r, fill)
        fill.shader = null
    }

    /** [bitmap] filling [r] like CSS object-fit: cover, clipped to [radius]. */
    fun cover(c: Canvas, bitmap: Bitmap?, r: RectF, radius: Float = 0f, alignY: Float = 0.5f, placeholder: Int = BURGUNDY_DEEP) {
        c.save()
        if (radius > 0) c.clipPath(Path().apply { addRoundRect(r, radius, radius, Path.Direction.CW) }) else c.clipRect(r)
        if (bitmap == null) {
            rect(c, r, placeholder)
        } else {
            val scale = maxOf(r.width() / bitmap.width, r.height() / bitmap.height)
            val w = bitmap.width * scale
            val h = bitmap.height * scale
            val left = r.left + (r.width() - w) / 2
            val top = r.top + (r.height() - h) * alignY
            fill.shader = null
            fill.alpha = 255
            c.drawBitmap(bitmap, null, RectF(left, top, left + w, top + h), fill)
        }
        c.restore()
    }

    /** [bitmap] fitted inside [r] (CSS contain), anchored left and bottom. Returns its drawn box. */
    fun contain(c: Canvas, bitmap: Bitmap, r: RectF, alignX: Float = 0f, alignY: Float = 1f): RectF {
        val scale = minOf(r.width() / bitmap.width, r.height() / bitmap.height)
        val w = bitmap.width * scale
        val h = bitmap.height * scale
        val left = r.left + (r.width() - w) * alignX
        val top = r.top + (r.height() - h) * alignY
        val box = RectF(left, top, left + w, top + h)
        fill.shader = null
        c.drawBitmap(bitmap, null, box, fill)
        return box
    }

    fun paint(size: Float, face: Typeface, color: Int, spacing: Float = 0f): TextPaint {
        text.textSize = size
        text.typeface = face
        text.color = color
        text.letterSpacing = spacing / size
        text.setShadowLayer(0f, 0f, 0f, 0)
        return text
    }

    /** One line of text at baseline [y], cut with an ellipsis to [maxWidth]. Returns its width. */
    fun line(c: Canvas, s: String, x: Float, y: Float, p: TextPaint, maxWidth: Float = Float.MAX_VALUE, shadow: Boolean = false): Float {
        val shown = if (maxWidth < Float.MAX_VALUE) TextUtils.ellipsize(s, p, maxWidth, TextUtils.TruncateAt.END).toString() else s
        if (shadow) p.setShadowLayer(8f, 0f, 1f, 0x99000000.toInt())
        c.drawText(shown, x, y, p)
        p.setShadowLayer(0f, 0f, 0f, 0)
        return p.measureText(shown)
    }

    /** Wrapped text from [top], at most [maxLines]. Returns its height. */
    fun block(c: Canvas, s: String, x: Float, top: Float, width: Float, p: TextPaint, maxLines: Int, lineSpacing: Float = 1.45f): Float {
        val layout = StaticLayout.Builder.obtain(s, 0, s.length, p, width.toInt().coerceAtLeast(1))
            .setAlignment(Layout.Alignment.ALIGN_NORMAL)
            .setLineSpacing(0f, lineSpacing)
            .setMaxLines(maxLines)
            .setEllipsize(TextUtils.TruncateAt.END)
            .build()
        c.save()
        c.translate(x, top)
        layout.draw(c)
        c.restore()
        return layout.height.toFloat()
    }

    companion object {
        const val INK = 0xFF120509.toInt()
        const val BURGUNDY = 0xFF5C0E20.toInt()
        const val BURGUNDY_LIGHT = 0xFF74162B.toInt()
        const val BURGUNDY_DEEP = 0xFF3A0714.toInt()
        const val GOLD = 0xFFD4A24C.toInt()
        const val CREAM = 0xFFF8E9C4.toInt()
        const val SOFT = 0xFFE9DDC0.toInt()
        const val GLASS = 0x29F8E9C4
        const val GREEN = 0xFF7FD3A0.toInt()

        fun alpha(color: Int, a: Float): Int = (color and 0x00FFFFFF) or ((a * 255).toInt().coerceIn(0, 255) shl 24)
    }
}
