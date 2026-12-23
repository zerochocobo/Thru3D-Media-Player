package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject

/** Text side of reading a speech bubble aloud: the headset's pieces, readings and length budgets. */
internal object WindowsSpeech {
    fun comic(q: JSONObject): JSONObject {
        val language = q.getString("language")
        require(language in NarrationPolicy.languages)
        return pieces(q.getString("text"), language, q.getString("voice"), WindowsVoices.codes(q))
    }

    /** Codes travel once beside the pieces: a voice of the user's own is thousands of numbers. */
    fun pieces(text: String, language: String, voice: String, codes: JSONArray?): JSONObject {
        val cues = JSONArray()
        for (piece in ComicNarrationSession.speechSegments(text, language)) {
            val tries = JSONArray()
            val attempts = NarrationPolicy.attempts(false)
            attempts.forEachIndexed { i, attempt ->
                // A piece the voice never ends is cut at its budget instead of silencing the bubble.
                tries.put(JSONObject().put("skip", attempt.randomSkip).put("precision", attempt.precision)
                    .put("keep", i == attempts.lastIndex)
                    .put("frames", NarrationPolicy.generationFrameBudget(piece, language, 0.0, attempt.minimumFrames)))
            }
            cues.put(JSONObject().put("voice", voice).put("text", piece).put("attempts", tries))
        }
        return JSONObject().put("cues", cues).also { if (codes != null) it.put("codes", codes) }
    }
}
