package org.vrpassthroughplayer.plugin

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.view.View

/** What the subtitle shows now: lines of text, or a picture and where it belongs in the video's picture (0 to 1). */
internal class WindowCaption(val text: String = "", val picture: Bitmap? = null, val place: RectF = RectF())

/** Lies over the video's picture. In 3D it is one flat layer that both eyes see. */
internal class WindowCaptionView(context: Context) : View(context) {
    var caption = WindowCaption()
        set(value) { field = value; layout = null; invalidate() }
    private var layout: StaticLayout? = null
    private val pen = TextPaint(Paint.ANTI_ALIAS_FLAG).apply { typeface = Typeface.DEFAULT_BOLD; strokeJoin = Paint.Join.ROUND }
    private val smooth = Paint(Paint.FILTER_BITMAP_FLAG)
    private val target = RectF()

    override fun onSizeChanged(width: Int, height: Int, oldWidth: Int, oldHeight: Int) { layout = null }

    override fun onDraw(canvas: Canvas) {
        caption.picture?.let {
            val place = caption.place
            target.set(place.left * width, place.top * height, place.right * width, place.bottom * height)
            canvas.drawBitmap(it, null, target, smooth)
        }
        if (caption.text.isEmpty() || width == 0) return
        val text = layout ?: build().also { layout = it }
        canvas.save()
        canvas.translate((width - text.width) / 2f, height * (1 - MARGIN) - text.height)
        pen.style = Paint.Style.STROKE
        pen.strokeWidth = pen.textSize * 0.16f
        pen.color = Color.BLACK
        text.draw(canvas)
        pen.style = Paint.Style.FILL
        pen.color = Color.WHITE
        text.draw(canvas)
        canvas.restore()
    }

    /** A cue of many lines, as signs on screen can make, gets smaller instead of leaving the picture. */
    private fun build(): StaticLayout {
        var size = minOf(height * SIZE, width * SIZE)
        while (true) {
            pen.textSize = size
            val made = StaticLayout.Builder.obtain(caption.text, 0, caption.text.length, pen, (width * 0.92f).toInt().coerceAtLeast(1))
                .setAlignment(Layout.Alignment.ALIGN_CENTER).build()
            if (made.height <= height * 0.8f || size < height * 0.02f) return made
            size *= 0.85f
        }
    }

    private companion object { const val SIZE = 0.055f; const val MARGIN = 0.05f }
}
