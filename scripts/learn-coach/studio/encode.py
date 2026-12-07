"""Package the rendered PNG frames for iPhone, with optional lossless QuickTime masters."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import struct
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('frames', type=Path)
parser.add_argument('move')
parser.add_argument('destination', type=Path)
parser.add_argument('--masters', type=Path, help='Also store the original PNG frames as QuickTime movies here.')
args = parser.parse_args()
stem = args.move[:1].upper() + args.move[1:] + 'Studio'
folder = args.frames
metadata = folder/'timing.json'
count = json.loads(metadata.read_text())['frameCount']
args.destination.mkdir(parents=True, exist_ok=True)
if args.masters:
    args.masters.mkdir(parents=True, exist_ok=True)


def stream_info(file):
    return json.loads(subprocess.check_output([
        'ffprobe', '-v', 'error', '-select_streams', 'v:0', '-show_streams', '-of', 'json', file
    ]))['streams'][0]


def png_size(file):
    with file.open('rb') as image:
        header = image.read(24)
    if header[:8] != b'\x89PNG\r\n\x1a\n' or header[12:16] != b'IHDR':
        raise ValueError(f'Invalid PNG frame {file}')
    return struct.unpack('>II', header[16:24])


for camera, angle in [('FrontThreeQuarter', 'Front'), ('BootSide', 'Side')]:
    frames = [folder/f'{camera}-{f:02}.png' for f in range(1, count+1)]
    assert all(frame.is_file() for frame in frames)
    dimensions = png_size(frames[0])
    if any(png_size(frame) != dimensions for frame in frames[1:]):
        raise ValueError(f'Mixed render sizes for {camera}')
    source_args = ['ffmpeg', '-v', 'error', '-y', '-framerate', '30', '-start_number', '1',
                   '-i', str(folder/f'{camera}-%02d.png'), '-frames:v', str(count), '-an']
    if dimensions == (1200, 1600):
        codec = 'hevc'
        # Blender writes display-referred sRGB. Preserve that transfer function
        # and signal the RGB-to-YUV matrix so the player can reverse it.
        color_filter = ('scale=out_color_matrix=bt709:out_range=tv,format=yuv420p10le,'
                        'setparams=range=limited:color_primaries=bt709:color_trc=iec61966-2-1:colorspace=bt709')
        encoding = ['-vf', color_filter,
                    '-c:v', 'libx265', '-preset', 'medium', '-crf', '15', '-tag:v', 'hvc1',
                    '-color_primaries', 'bt709', '-color_trc', 'iec61966-2-1', '-colorspace', 'bt709',
                    '-color_range', 'tv', '-x265-params', 'pools=4:frame-threads=2:log-level=error:colorprim=1:transfer=13:colormatrix=1']
    elif dimensions == (600, 800):
        codec = 'h264'
        encoding = ['-c:v', 'libx264', '-preset', 'slow', '-crf', '18', '-pix_fmt', 'yuv420p']
    else:
        raise ValueError(f'Unexpected render size {dimensions} for {camera}')
    output = folder/f'{stem}{angle}.mp4'
    flags = '+faststart+write_colr' if codec == 'hevc' else '+faststart'
    subprocess.run(source_args + encoding + ['-movflags', flags, output], check=True)
    stream = stream_info(output)
    if codec == 'hevc':
        assert (stream['codec_tag_string'], stream['pix_fmt']) == ('hvc1', 'yuv420p10le')
        assert (stream['color_space'], stream['color_transfer'], stream['color_primaries']) == ('bt709', 'iec61966-2-1', 'bt709')
    assert (stream['width'], stream['height']) == dimensions
    assert (stream['nb_frames'], stream['avg_frame_rate'], stream['codec_name']) == (str(count), '30/1', codec)
    subprocess.run(['ffmpeg', '-v', 'error', '-xerror', '-i', output, '-f', 'null', '-'], check=True)

    if args.masters:
        master = args.masters/f'{stem}{angle}.mov'
        subprocess.run(source_args + ['-c:v', 'copy', '-movflags', '+faststart', master], check=True)
        hashes = subprocess.check_output(['ffprobe', '-v', 'error', '-select_streams', 'v:0',
                                          '-show_packets', '-show_data_hash', 'sha256',
                                          '-show_entries', 'packet=data_hash', '-of', 'json', master])
        packed = [p['data_hash'] for p in json.loads(hashes)['packets']]
        assert packed == ['SHA256:'+hashlib.sha256(frame.read_bytes()).hexdigest() for frame in frames]

for angle in ['Front', 'Side']:
    output = folder/f'{stem}{angle}.mp4'
    shutil.copyfile(output, args.destination/output.name)
shutil.copyfile(metadata, args.destination/(stem+'.json'))
