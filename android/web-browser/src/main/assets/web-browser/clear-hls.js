/* A complete, unencrypted HLS leaf made of independently addressed segments. */
const Thru3DClearHls = (() => {
  const maxBytes = 768 * 1024;

  function leaf(text, segmentAddress) {
    if (typeof text !== 'string' || text.length > maxBytes) return null;
    const lines = text.trim().split(/\r?\n/).map(line => line.trim()).filter(Boolean);
    if (lines[0] !== '#EXTM3U' || lines.at(-1) !== '#EXT-X-ENDLIST') return null;
    const segments = new Set();
    let duration = 0, part = 0;
    for (const line of lines.slice(1,-1)) {
      if (line.startsWith('#EXTINF:')) {
        if (part !== 0) return null;
        part = Number(line.slice(8).split(',',1)[0]);
        if (!Number.isFinite(part) || part <= 0 || part > 120) return null;
      } else if (line.startsWith('#')) {
        if (/^#EXT-X-(?:STREAM-INF|KEY|SESSION-KEY|MAP|BYTERANGE|DISCONTINUITY|GAP|DEFINE|PART|PRELOAD-HINT|ENDLIST)/.test(line)) return null;
      } else {
        const segment = segmentAddress(line);
        if (part === 0 || !segment || segments.has(segment) || segments.size >= 2048) return null;
        segments.add(segment);
        duration += part;
        part = 0;
      }
    }
    return part === 0 && duration > 0 && duration <= 172800 ? {duration,segments} : null;
  }

  return {leaf,maxBytes};
})();
