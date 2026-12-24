# Transcribes an audio file in the vault with faster-whisper (owner request, 24 Dec 2026: captions for a Cornerstone reel).
# Writes <file>.json with timed segments and the detected language next to the audio.
import json, sys, subprocess
import numpy as np
from faster_whisper import WhisperModel
f = sys.argv[1]
m = WhisperModel('medium', device='cpu', compute_type='int8')
import wave
raw = wave.open(f).readframes(10 ** 9) if f.endswith('.wav') else subprocess.run(['ffmpeg', '-v', 'error', '-i', f, '-ac', '1', '-ar', '16000', '-f', 's16le', '-'], capture_output=True, check=True).stdout   # send a 16 kHz mono wav: the runner has no ffmpeg
audio = np.frombuffer(raw, np.int16).astype(np.float32) / 32768.0
segs, info = m.transcribe(audio, vad_filter=True, word_timestamps=False, beam_size=5)
out = {'language': info.language, 'prob': round(info.language_probability, 2), 'segments': [{'start': round(s.start, 2), 'end': round(s.end, 2), 'text': s.text.strip()} for s in segs]}
json.dump(out, open(f + '.json', 'w'), ensure_ascii=False, indent=1)
print(out['language'], out['prob'], len(out['segments']))
