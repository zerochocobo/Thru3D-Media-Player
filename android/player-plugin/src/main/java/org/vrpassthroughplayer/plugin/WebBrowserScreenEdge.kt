package org.vrpassthroughplayer.plugin

import android.opengl.GLES30

/** Passthrough only. OpenXR reads straight alpha from the page, leaving text and video RGB
 * untouched. The producer's crop uses the same top-left convention as the OpenXR subimage. */
internal class WebBrowserScreenEdge private constructor(private val values: FloatArray) {
    val enabled get() = this !== OFF

    fun bind(program: Int) {
        GLES30.glUniform4fv(GLES30.glGetUniformLocation(program, "screen_edge"), 1, values, 0)
        GLES30.glUniform4fv(GLES30.glGetUniformLocation(program, "edge_crop"), 1, values, 4)
    }

    companion object {
        val OFF = WebBrowserScreenEdge(floatArrayOf(0f, 0f, 0f, 0f, 0f, 0f, 1f, 1f))

        fun from(values: FloatArray): WebBrowserScreenEdge {
            if (values.size != 8 || values.any { !it.isFinite() } || values[0] <= 0f || values[1] <= 0f ||
                (values[2] <= 0f && values[3] <= 0f) || values[6] <= 0f || values[7] <= 0f) return OFF
            return WebBrowserScreenEdge(values.copyOf())
        }

        // Same short-side signed distance as res://shaders/screen_edge.gdshaderinc.
        const val GLSL = """
uniform vec4 screen_edge, edge_crop;
float screen_coverage(vec2 page_uv) {
    if (screen_edge.z <= 0.0 && screen_edge.w <= 0.0) return 1.0;
    vec2 uv = (page_uv - edge_crop.xy) / edge_crop.zw;
    vec2 q = screen_edge.z - min(uv, 1.0 - uv) * screen_edge.xy;
    float d = screen_edge.z - length(max(q, vec2(0.0))) - min(max(q.x, q.y), 0.0);
    if (screen_edge.w > 0.0) return smoothstep(0.0, screen_edge.w, d);
    return clamp(d / max(fwidth(d), 0.00001) + 0.5, 0.0, 1.0);
}
"""
    }
}
