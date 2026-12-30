package org.vrpassthroughplayer.plugin

import android.content.Context
import android.content.res.Configuration
import android.util.DisplayMetrics
import android.view.ContextThemeWrapper
import android.view.View
import android.view.WindowManager
import android.webkit.WebSettings
import android.webkit.WebView
import android.widget.FrameLayout
import kotlin.math.roundToInt

/** The VR texture is a virtual desktop, independent of the headset's 2D window and DPI. */
internal object WebLoginViewport {
    const val WIDTH = 1200
    const val HEIGHT = 720

    const val PHONE_WIDTH = 420
    const val PHONE_HEIGHT = 560

    class Geometry(host: Context, mobile: Boolean = false) {
        val cssWidth = if (mobile) PHONE_WIDTH else WIDTH
        val cssHeight = if (mobile) PHONE_HEIGHT else HEIGHT
        // WebView/Chromium uses the attached display's density, including on old PICO OS.
        // Resource overrides alone do not change its devicePixelRatio.
        private val metrics = DisplayMetrics().also {
            @Suppress("DEPRECATION")
            (host.getSystemService(Context.WINDOW_SERVICE) as WindowManager).defaultDisplay.getMetrics(it)
        }
        val density = metrics.density.coerceAtLeast(1f)
        val width = (cssWidth * density).roundToInt()
        val height = (cssHeight * density).roundToInt()
        fun touchX(u: Float) = u.coerceIn(0f, 1f) * (width - 1)
        fun touchY(v: Float) = v.coerceIn(0f, 1f) * (height - 1)
        fun logical(pixels: Int) = (pixels / density).roundToInt()
    }

    fun context(host: Context, mobile: Boolean = false): Context = ContextThemeWrapper(host, 0).apply {
        // Override only this view's resources; never change the Activity's XR configuration.
        applyOverrideConfiguration(Configuration().apply {
            fontScale = 1f
            screenWidthDp = if (mobile) PHONE_WIDTH else WIDTH
            screenHeightDp = if (mobile) PHONE_HEIGHT else HEIGHT
            smallestScreenWidthDp = minOf(screenWidthDp, screenHeightDp)
            orientation = if (mobile) Configuration.ORIENTATION_PORTRAIT else Configuration.ORIENTATION_LANDSCAPE
            screenLayout = (if (mobile) Configuration.SCREENLAYOUT_SIZE_NORMAL else Configuration.SCREENLAYOUT_SIZE_LARGE) or Configuration.SCREENLAYOUT_LONG_NO
        })
    }

    fun container(context: Context, geometry: Geometry): FrameLayout = object : FrameLayout(context) {
        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            // A vendor window/IME resize must not constrain the bitmap's web viewport.
            super.onMeasure(View.MeasureSpec.makeMeasureSpec(geometry.width, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(geometry.height, View.MeasureSpec.EXACTLY))
        }
    }

    fun configure(view: WebView, userAgent: String, mobile: Boolean = false) {
        view.settings.apply {
            javaScriptEnabled = true; domStorageEnabled = true
            allowFileAccess = false; allowContentAccess = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            cacheMode = WebSettings.LOAD_NO_CACHE
            userAgentString = if (mobile) {
                // Quest WebView advertises a tablet even in a portrait-sized view.
                val native = WebSettings.getDefaultUserAgent(view.context)
                if (native.contains("Mobile")) native else native.replace(" Safari/", " Mobile Safari/")
            } else userAgent
            textZoom = 100; layoutAlgorithm = WebSettings.LayoutAlgorithm.NORMAL
            // Keep the mobile form at native CSS scale, even on pages without a viewport tag.
            useWideViewPort = !mobile; loadWithOverviewMode = !mobile
            setSupportMultipleWindows(false); setSupportZoom(true)
            builtInZoomControls = true; displayZoomControls = false
        }
    }
}
