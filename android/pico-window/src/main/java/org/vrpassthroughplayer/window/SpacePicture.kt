package org.vrpassthroughplayer.window

import android.app.Activity
import android.app.Application
import android.content.ContentProvider
import android.content.ContentValues
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.util.Log
import android.view.Surface
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.ComposeView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.setViewTreeLifecycleOwner
import androidx.savedstate.SavedStateRegistryController
import androidx.savedstate.SavedStateRegistryOwner
import androidx.savedstate.setViewTreeSavedStateRegistryOwner
import com.pico.spatial.core.container.SpatialViewContent
import com.pico.spatial.core.ecs.AttachmentPanelComponent
import com.pico.spatial.core.ecs.Entity
import com.pico.spatial.core.ecs.TransformComponent
import com.pico.spatial.core.ecs.VideoComponent
import com.pico.spatial.core.ecs.ViewCoordinateSpace
import com.pico.spatial.core.ecs.resource.BlendingMode
import com.pico.spatial.core.ecs.resource.MaterialCullingMode
import com.pico.spatial.core.ecs.resource.MeshResource
import com.pico.spatial.core.ecs.resource.SurfaceRenderTexture
import com.pico.spatial.core.ecs.resource.VideoMaterial
import com.pico.spatial.core.ecs.video.VideoDimensionMode
import com.pico.spatial.core.math.Vector3
import com.pico.spatial.core.platform.SpatialBuild
import com.pico.spatial.ui.foundation.content.SpatialView
import com.pico.spatial.ui.foundation.dsl.WindowContainer
import com.pico.spatial.ui.foundation.dsl.launch
import com.pico.spatial.ui.platform.resize.CaptionBarType
import java.util.function.Consumer
import kotlin.math.abs
import kotlin.math.roundToInt

private const val TAG = "Thru3DWindow"

/** Runs first in the window's process: PICO OS 6 looks the window's container up before the activity is created.
 *  Does nothing on other systems. The activity names the container in its manifest entry. */
class SpaceWindow : ContentProvider() {
    override fun onCreate(): Boolean {
        val app = context?.applicationContext as? Application ?: return true
        ready = try {
            if (Build.VERSION.SDK_INT >= 36 && SpatialBuild.isSpatialPlatform()) {
                app.launch { WindowContainer(id = CONTAINER, enableMaterialBackground = false, defaultCaptionBarType = CaptionBarType.Default) {} }
                app.registerActivityLifecycleCallbacks(Owners)
                true
            } else false
        } catch (error: Throwable) { Log.w(TAG, "3D window unavailable", error); false }
        return true
    }

    override fun query(uri: Uri, a: Array<String>?, b: String?, c: Array<String>?, d: String?) = null
    override fun getType(uri: Uri) = null
    override fun insert(uri: Uri, values: ContentValues?) = null
    override fun delete(uri: Uri, a: String?, b: Array<String>?) = 0
    override fun update(uri: Uri, values: ContentValues?, a: String?, b: Array<String>?) = 0

    companion object {
        const val CONTAINER = "Thru3DWindow"
        @JvmStatic @Volatile var ready = false
            private set
    }
}

/** The window is a plain activity; Compose wants to know its state. */
private class Owner : SavedStateRegistryOwner {
    val registry = LifecycleRegistry(this)
    private val saved = SavedStateRegistryController.create(this)
    override val lifecycle: Lifecycle get() = registry
    override val savedStateRegistry get() = saved.savedStateRegistry
    init { saved.performRestore(null) }
}

private object Owners : Application.ActivityLifecycleCallbacks {
    private val known = HashMap<Activity, Owner>()
    fun of(activity: Activity) = known.getOrPut(activity) { Owner() }
    private fun move(activity: Activity, event: Lifecycle.Event) = of(activity).registry.handleLifecycleEvent(event)
    override fun onActivityPreCreated(activity: Activity, state: Bundle?) = move(activity, Lifecycle.Event.ON_CREATE)
    override fun onActivityCreated(activity: Activity, state: Bundle?) {}
    override fun onActivityStarted(activity: Activity) = move(activity, Lifecycle.Event.ON_START)
    override fun onActivityResumed(activity: Activity) = move(activity, Lifecycle.Event.ON_RESUME)
    override fun onActivityPaused(activity: Activity) = move(activity, Lifecycle.Event.ON_PAUSE)
    override fun onActivityStopped(activity: Activity) = move(activity, Lifecycle.Event.ON_STOP)
    override fun onActivitySaveInstanceState(activity: Activity, state: Bundle) {}
    override fun onActivityDestroyed(activity: Activity) { move(activity, Lifecycle.Event.ON_DESTROY); known.remove(activity) }
}

/** A film's picture in a PICO OS 6 window, where the halves of what is drawn into its surface go to one eye each.
 *  Fills the window, with the picture at its shape in the middle and [layer] over all of it: what lies on the window
 *  itself is hidden by the picture, and a picture behind the window is cut off by the system.
 *  [changed] gets the surface, and null before it goes away. */
class SpacePicture(activity: Activity, private val layer: View, private val changed: Consumer<Surface?>) : FrameLayout(activity) {
    private val owner = Owners.of(activity)
    private val compose = ComposeView(activity)
    private var packing = VideoDimensionMode.MONO
    private var aspect = 16f / 9
    private var space: SpatialViewContent? = null
    private var frames: SurfaceRenderTexture? = null
    private var material: VideoMaterial? = null
    private var video: VideoComponent? = null
    private var entity: Entity? = null
    private var panel: Entity? = null
    private var meshed = 0f to 0f

    init {
        setBackgroundColor(Color.BLACK)
        for (view in listOf<View>(activity.window.decorView, this)) {
            view.setViewTreeLifecycleOwner(owner)
            view.setViewTreeSavedStateRegistryOwner(owner)
        }
        compose.setContent { SpatialView(modifier = Modifier.fillMaxSize(), initial = { content, _ -> open(content) }) }
        addView(compose, LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
    }

    /** 0 the whole picture to both eyes, 1 left and right half, 2 upper and lower half. */
    fun packed(layout: Int) {
        packing = when (layout) { 1 -> VideoDimensionMode.SIDE_BY_SIDE; 2 -> VideoDimensionMode.TOP_AND_DOWN; else -> VideoDimensionMode.MONO }
        material?.setDimensionMode(packing)
    }

    /** Width to height of what one eye sees. */
    fun shape(value: Double) {
        if (aspect == value.toFloat()) return
        aspect = value.toFloat()
        fit()
    }

    private fun open(content: SpatialViewContent) {
        try {
            space = content
            // One size for every layout: the picture fills it, and its place in the window has the film's shape.
            val texture = SurfaceRenderTexture(WIDTH, HEIGHT).also { it.toGlobal() }
            val paint = VideoMaterial(BlendingMode.OPAQUE, packing, MaterialCullingMode.BACK)
            paint.bindSurfaceRenderTexture(texture)
            val shown = VideoComponent(mesh() ?: MeshResource.createPlane(.01f, .01f, 0f), paint)
            entity = Entity().apply { components.set(shown) }.also(content::addEntity)
            panel = Entity().also(content::addEntity)
            place()
            frames = texture; material = paint; video = shown
            val surface = checkNotNull(texture.acquireSurface()) { "no surface" }
            changed.accept(surface)
            cover()
            Log.i(TAG, "3D picture ${width}x$height ${report()}")
        } catch (error: Exception) { Log.e(TAG, "3D picture failed", error) }
    }

    /** Where PICO's own video sample has them. The middle of the view, where a thing stands by itself, is 25 cm in
     *  front of the window: there the picture hid the system's handle below it. */
    private fun place() {
        val content = space ?: return
        val sheet = content.convertPosition(Vector3(0f, 0f, 0f), ViewCoordinateSpace.Local, content.localSpatialCoordinateSpace).z
        entity?.components?.get(TransformComponent::class.java)?.setPosition(Vector3(0f, 0f, sheet + PICTURE))
        panel?.components?.get(TransformComponent::class.java)?.setPosition(Vector3(0f, 0f, sheet + LAYER))
    }

    /** Puts [layer] over the whole window. A panel has a largest size: in a wider window it is a smaller one, enlarged. */
    private fun cover() {
        val panel = panel ?: return
        if (width <= 0 || height <= 0) return
        val enlarged = maxOf(1f, maxOf(width, height) / (LARGEST * resources.displayMetrics.density))
        uncover()
        panel.components.set(AttachmentPanelComponent((width / enlarged).roundToInt(), (height / enlarged).roundToInt()).apply { content = layer })
        panel.components.get(TransformComponent::class.java)?.setScaleVector(Vector3(enlarged, enlarged, enlarged))
    }

    private fun uncover() {
        panel?.components?.get(AttachmentPanelComponent::class.java)?.content = null
        (layer.parent as? ViewGroup)?.removeView(layer)
    }

    /** The picture's size in metres, as large as the window lets it be. */
    private fun measured(): Pair<Float, Float> {
        val content = space ?: return 0f to 0f
        val size = content.convertSize(Vector3(width.toFloat(), height.toFloat(), 0f), ViewCoordinateSpace.Local, content.localSpatialCoordinateSpace)
        val wide = minOf(abs(size.x), abs(size.y) * aspect)
        return wide to wide / aspect
    }

    private fun mesh(): MeshResource? {
        val size = measured()
        if (size.first <= 0f || size.second <= 0f || size == meshed) return null
        meshed = size
        return MeshResource.createPlane(size.first, size.second, 0f)
    }

    private fun fit() {
        if (video == null) return
        mesh()?.let { video?.setMesh(it); place() }
    }

    override fun onSizeChanged(width: Int, height: Int, oldWidth: Int, oldHeight: Int) {
        super.onSizeChanged(width, height, oldWidth, oldHeight)
        // The view under Compose takes its size right after this one.
        post { if (video != null) { fit(); cover() } }
    }

    override fun onDetachedFromWindow() {
        if (frames != null) changed.accept(null) // the player lets go first
        uncover()
        panel?.destroy()
        entity?.destroy()
        frames?.close()
        frames = null; material = null; video = null; entity = null; panel = null; space = null
        super.onDetachedFromWindow()
    }

    fun report(): String = "mode=${material?.getDimensionMode()} metres=$meshed z=${entity?.components?.get(TransformComponent::class.java)?.position?.z}" +
        " layer=${layer.width}x${layer.height} attached=${layer.isAttachedToWindow} bounds=${panel?.getVisualBounds(null, true, true)}"

    private companion object {
        const val WIDTH = 3840
        const val HEIGHT = 2160
        /** Metres in front of the window. */
        const val PICTURE = .006f
        const val LAYER = .024f
        /** Longest side of a panel, in dp. */
        const val LARGEST = 2048
    }
}
