"""Check complete, decodable front/side pairs before staging a local preview."""
import argparse
import hashlib
import json
import shutil
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument('directory', type=Path, help='The all-lessons artifact directory')
args = parser.parse_args()
root = args.directory.resolve()
entries = json.loads((root / 'choreography/manifest.json').read_text())
entries.append({'motion': 'lowTouches', 'frames': 48, 'duration': 1.6})
ffprobe = shutil.which('ffprobe') or '/opt/homebrew/bin/ffprobe'
ffmpeg = shutil.which('ffmpeg') or '/opt/homebrew/bin/ffmpeg'
results = []
for entry in entries:
    motion = entry['motion']
    for angle in ['Front', 'Side']:
        name = f'{motion[0].upper()}{motion[1:]}{angle}.mp4'
        path = root / 'library' / name
        metadata = json.loads(subprocess.check_output([
            ffprobe, '-v', 'error', '-select_streams', 'v:0', '-show_entries',
            'stream=codec_name,width,height,nb_frames,r_frame_rate,duration',
            '-of', 'json', str(path)]))['streams'][0]
        assert metadata['codec_name'] == 'h264', name
        assert (metadata['width'], metadata['height']) == (600, 800), name
        assert metadata['r_frame_rate'] == '30/1', name
        assert int(metadata['nb_frames']) == entry['frames'], name
        assert abs(float(metadata['duration']) - entry['duration']) < .001, name
        subprocess.run([ffmpeg, '-v', 'error', '-xerror', '-i', str(path),
                        '-f', 'null', '-'], check=True)
        results.append({'file': name, **metadata, 'bytes': path.stat().st_size,
                        'sha256': hashlib.sha256(path.read_bytes()).hexdigest()})
assert len(results) == 24
report = {'purpose': 'Local trial evaluation; excluded from release bundles',
          'lessons': len(entries), 'videos': results}
(root / 'library-verification.json').write_text(json.dumps(report, indent=2))
print(f"Verified {len(entries)} lessons / {len(results)} videos; {sum(v['bytes'] for v in results) / 1_000_000:.2f} MB")
