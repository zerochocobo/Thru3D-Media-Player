package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class AudioValidationTest {
    @Test fun onlyDecodedAudioWithDurationCanEnterTheLibrary() {
        assertNull(AudioValidation.fromStatus(JSONObject().put("state", "loading")))
        val state = JSONObject().put("state", "ready").put("duration", 0)
        assertEquals(AudioValidation.INVALID, AudioValidation.fromStatus(state))
        state.put("duration", 2.0)
        assertEquals(AudioValidation.PLAYABLE, AudioValidation.fromStatus(state))
        assertEquals(AudioValidation.INVALID, AudioValidation.fromStatus(state.put("state", "ended")))
    }

    @Test fun confirmedRejectionDoesNotLabelTheFileAsDamaged() {
        val state = JSONObject().put("state", "failed").put("audio_failure", JSONObject())
        assertEquals(AudioValidation.INVALID, AudioValidation.fromStatus(state))
        state.getJSONObject("audio_failure").put("reason", "ambisonic")
        assertEquals(AudioValidation.UNSUPPORTED_LAYOUT, AudioValidation.fromStatus(state))
    }
}
