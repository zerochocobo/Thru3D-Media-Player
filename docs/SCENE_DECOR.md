# Scene decoration and caller-supplied models

0.19.2 adds Decoration on the global Scene menu. My objects copies compatible GLB/FBX models and JPG/PNG/WebP images into the app’s private library. Selecting an object places it in front of you and enables decoration mode. Grip picks it up by contact or ray; use the sticks to move/rotate or scale/tilt, A/X switches stick behavior, and B or the footer icon exits decoration mode. Layouts persist separately for each imported scene, panorama, black background and passthrough. Objects follow imported-scene movement and playback dimming.

Library model files can open as a scene or be placed in a supported current scene. Since 0.19.4, imported scenes use coarse size steps from 1/20× to 20× and a fine 50%–200% control, together spanning 1/40×–40×. A reset button restores the original size. Size is saved per scene, with scaling around the floor origin. Built-in cinema, beach and Wizard’s Attic do not support decoration so their playback budget remains available. Unity scene bundles are not props, and immersive viewing temporarily hides the decorated environment.

The menu shows object/scene/total triangle counts. Recommended performance counts are advisory; loading limits and item limits still apply, and accepted input is not a headset performance guarantee. Quest 3 observations do not establish Quest 2 or PICO acceptance. Caller-owned model textures, originals, cached resources, thumbnails and saved layouts are private runtime data, never part of public source. The tests generate their own simple fixtures; user test-model collections, design documents, device captures and full bundled scenery remain excluded. Supply your own licensed model/image files and the separately required assets in [EXTERNAL_RESOURCES.md](EXTERNAL_RESOURCES.md).

## 0.19.8 model viewer and hands

Choose View for a compatible static GLB/FBX model or open it from My Items. One model is shown at a time with its bounding dimensions, size presets (actual, 1:10, 1:100, handheld), a human-height reference, texture/neutral display and viewing controls. File units determine dimensions. The default line-drawn space is a background, not a model wireframe renderer. Only panorama-style backgrounds are offered for the viewer.

Compatible hand tracking supports near/ray pinch grabs and two-hand scaling/rotation in the viewer and decoration. Viewing a file stores an app-private recent copy; unkept recent copies are capped at 10 / 1 GiB, separately from Add to My Items. Clearing those copies does not delete the original file. The product experience includes Star-Lantern Owl, supplied separately with the experience archive; no model, Blender master, photograph or sample collection is exported.

## 0.19.9 Gaussian splats

The viewer accepts static PLY (including packed/compressed PLY), SOG, SPZ and SPLAT files from compatible local, SMB and cloud sources. These are viewed as points with covariance/opacity/DC color, not triangle models or walkable imported scenes. Source files are limited to 128 MiB; view budgets sample larger sets (300,000 points at the headset high tier, 120,000 at the low tier, 1.2 million on desktop). Sorting is shared by head direction and projection is per eye. The White Bear Store example and all user splat files remain excluded experience/runtime assets.

The raster projection and asynchronous sorting adapt ReconWorldLab’s MIT GDGS source at revision c22024b33a24e06d8629c654825fabd0485b2dba. Preserve its [full MIT license](../app/godot/addons/gdgs/LICENSE). Thru3D’s adapter supplies the model transform and head-direction ordering; retaining the upstream notice does not change the project GPL license. This is third-party dependency attribution, not a claim of a new external PR contribution.

## 0.19.10 GLB actions

The viewer plays compatible skeletal GLB animation clips, with action selection, loop/shuffle, scrubbing/reset and speed 0.2×–4× (default 1×), plus a 10:1 size preset. Decoration remembers an action per placed copy and restores it per scene. This does not add FBX animation, physics simulation or animated Gaussian splats. User models/animation clips and all example media remain external; existing GDGS/DA360 and importer licenses remain separate.

## 0.19.11 GLB joint poses

Compatible GLB skeletons support controller/pinch joint dragging, adjustment sliders and reset. Multiple named poses are stored locally per model, and each placed decoration keeps its own placement pose. This does not rewrite the original GLB, create a skeleton, or author new animation clips; existing model-format and animation limits remain.

## 0.19.12 model controls and experience assets

The viewer removes its blue hover outline and adds an interaction lock that persists across model changes and clears on exit. One-hand pinch toggles menus or drags horizontally to rotate; two hands move/scale, while one-hand pickup requires actual proximity to the model bounds. Remote one-hand pickup is no longer used in the viewer. Decoration retains its outline, with the same improved bounds for proximity.

The product's original Studio Mannequin experience model has editable joints and wave/march-in-place/one-foot-balance animations. The GLB, thumbnail and experience archive remain separately supplied assets; they are not added to this public source export. Existing joint-pose/animation format limits remain.
