package org.vrpassthroughplayer.plugin

import android.content.Context
import org.json.JSONObject
import java.io.File

internal object NarrationAssets {
    private val stores=java.util.concurrent.ConcurrentHashMap<String,PersonalVoiceStore>()
    fun prepareVad(app: Context,active: ()->Boolean): File {
        val manifest=app.assets.open("narration/vad_model.json").bufferedReader().use {JSONObject(it.readText())}
        val name=manifest.getString("directory");val root=File(app.filesDir,name).canonicalFile
        require(root.path.startsWith(app.filesDir.canonicalPath+File.separator))
        NarrationModels.ensure(root,manifest.getJSONObject("files"),{app.assets.open("$name/$it")},active,{})
        return File(root,"silero_vad.onnx")
    }
    /** Reading aloud and cloning are two downloads (i18n/narration_packs.json); "model_missing" without them. */
    fun prepare(app: Context, clone: Boolean=false, active: ()->Boolean, progress: (Long,Long)->Unit={_,_->}): File {
        val manifest=app.assets.open(if(clone)"narration/clone_model.json" else "narration/model.json").bufferedReader().use {JSONObject(it.readText())}
        val name=manifest.getString("directory");val root=File(app.filesDir,name).canonicalFile
        require(root.path.startsWith(app.filesDir.canonicalPath+File.separator))
        val files=manifest.getJSONObject("files");val total=files.keys().asSequence().sumOf {files.getJSONObject(it).getLong("bytes")};var checked=0L
        progress(0,total)
        NarrationModels.downloaded(root,files,active) {checked+=it;progress(checked,total)}
        return root
    }
    fun voices(app: Context): PersonalVoiceStore {
        val root=File(app.filesDir,"narration/voices").canonicalFile
        return stores.computeIfAbsent(root.path){PersonalVoiceStore(root)}
    }
}
