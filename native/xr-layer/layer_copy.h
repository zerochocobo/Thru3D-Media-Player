// What frame interpolation (frame_interp.cpp) uses of the layer copy (layer_copy.cpp). Copy thread only,
// with its EGL context current.
#pragma once
#include <jni.h>
#include <android/hardware_buffer.h>
#include <GLES3/gl3.h>

namespace layer_copy {
/** The buffer as an external texture; each buffer is wrapped once and kept. 0 when that fails. */
GLuint texture(AHardwareBuffer* buffer);
/** A linked program, or 0 (the reason is logged). */
GLuint linked(const char* vertex, const char* fragment);
/** Draw a complete GL_TEXTURE_2D from the copy context with the decoder path's picture settings. */
bool blit_interpolated(JNIEnv* env, GLuint texture, jint width, jint height, jint out_width, jint out_height,
                       jboolean flip, jboolean quality, jfloat sharpen, jfloatArray window, jfloatArray grade,
                       jfloat denoise_step, jfloat denoise_tolerance);
}

namespace frame_interp {
/** The layer copy's GL objects, before the copy thread's context goes. */
void release();

// MPV's tone-mapped frames or 2D->3D's stereo pairs (one or two eyes across a GL_RGBA8
// texture), on Godot's render thread with its context current. The GL state touched is put back.
/** Keeps a copy of the pair [texture] under [id] (the four pairs pushed last are kept) and estimates the
 * motion from the pair kept as [before_id] (-1: none) to it. False when this GL cannot interpolate. */
bool pair_push(GLuint texture, int width, int height, jlong id, jlong before_id, int eyes);
/** pair_push in parts, for a caller that draws the pair into its copy itself: the texture kept under
 * [id] (0: this GL cannot interpolate), then the motion once it is drawn; pair_forget drops a copy
 * that could not be drawn. */
GLuint pair_slot(int width, int height, jlong id, int eyes);
int pair_eyes();
bool pair_estimate(jlong id, jlong before_id);
void pair_forget(jlong id);
/** pair_picture drawn straight into [image], an sRGB texture of the pairs' size (a picture layer's). */
float pair_show(GLuint image, jlong before_id, jlong after_id, float phase); // actual phase drawn, or -1 on failure
/** A texture of the pairs' size holding the picture [phase] (0..1) of the way from one kept pair to
 * another: a pair's own copy at 0 or 1 or where the motion is missing. 0 when neither pair is kept. */
GLuint pair_picture(jlong before_id, jlong after_id, float& phase); // updates phase when a source texture is returned
/** Frees the copies and everything made for them. */
void pair_release();
}
