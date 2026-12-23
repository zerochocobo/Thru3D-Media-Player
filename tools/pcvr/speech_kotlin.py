"""Reuse the headset's Japanese readings, speech-bubble segmentation and rules for voices of the user's own on Windows."""
import json
import os
from pathlib import Path

from isolation import ROOT, safe

PLUGIN = "android/player-plugin/src/main/java/org/vrpassthroughplayer/plugin/"
DIRECT = ["ComicJapaneseReading", "SubtitleNarrationText", "PersonalVoiceStore", "VoiceSpeechCandidates", "VoiceClonePolicy", "VoiceReferencePcm",
          "VoiceClonePreviewText"]
SHARED = [PLUGIN + "ComicNarrationSession.kt", "third_party/kuromoji/distribution.json"]
# The dictionary travels inside the services program.
IMAGE = ["-H:IncludeResources=com/atilika/kuromoji/ipadic/.*[.]bin"]


def jars():
    import vault
    home = Path(os.environ.get("GRADLE_USER_HOME", Path.home() / ".gradle")) / "caches/modules-2/files-2.1/com.atilika.kuromoji"
    found = []
    for item in json.loads(safe(ROOT / "third_party/kuromoji/distribution.json").read_text(encoding="utf8"))["modules"].values():
        name = item["url"].rsplit("/", 1)[1]
        places = [ROOT / "tmp/pcvr-toolchains" / name, *home.glob("*/*/*/" + name)]
        path = next((p for p in places if p.is_file() and vault.sha(p) == item["sha256"]), None)
        if path is None:
            raise ValueError("Missing Japanese dictionary: place " + item["url"] + " in tmp/pcvr-toolchains")
        found.append(path)
    return found


def assemble(part, prefix):
    """The text side of ComicNarrationSession. Its engine, buffers and output are the player's own here."""
    body = part("ComicNarrationSession", "        fun speechSegments(", None)
    return {"ComicNarrationSession": prefix + "import java.text.Normalizer\n\ninternal object ComicNarrationSession {\n" +
            body[:body.rindex("}")]}
