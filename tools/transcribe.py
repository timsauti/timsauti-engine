# Transcribes an audio file in the vault with faster-whisper (owner request, 24 Dec 2026: captions for a Cornerstone reel).
# Writes <file>.json with timed segments and the detected language next to the audio.
import json, sys
from faster_whisper import WhisperModel
f = sys.argv[1]
m = WhisperModel('medium', device='cpu', compute_type='int8')
segs, info = m.transcribe(f, vad_filter=True, word_timestamps=False, beam_size=5)
out = {'language': info.language, 'prob': round(info.language_probability, 2), 'segments': [{'start': round(s.start, 2), 'end': round(s.end, 2), 'text': s.text.strip()} for s in segs]}
json.dump(out, open(f + '.json', 'w'), ensure_ascii=False, indent=1)
print(out['language'], out['prob'], len(out['segments']))
