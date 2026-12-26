"""Render muted-autoplay store previews and a separate portrait promo from simulator video."""
from __future__ import annotations

import argparse
import json
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build/store-preview"
PREVIEWS = ROOT / "fastlane/app-previews/en-US"
FPS = 30
# (destination, output size, area occupied by the live app)
OUTPUTS = {
    "iphone": (PREVIEWS / "iphone_67_1.mov", (886, 1920), (0, 0, 886, 1920)),
    "ipad": (PREVIEWS / "ipad_pro_3gen_129_1.mov", (1200, 1600), (0, 0, 1200, 1600)),
    "promo": (ROOT / "store/demo-videos/ads/monkeyboard-ios-ads.mp4", (1080, 1920), (216, 446, 648, 1408)),
}

# Frame budgets keep the same cuts on both devices despite variable simulator and test timing.
# The last sentence runs over three palette changes, with a single caption.
CUTS = [("symbols", 159), ("swipe", 117), ("correction", 159), ("layout", 135),
        ("cleanup", 141), ("day", 48), ("dusk", 45), ("night", 60)]
TOTAL = sum(length for _, length in CUTS)
INK = "#121417"


def chapters(pad):
    layout = (("Split keyboard", "Two thumbs. One keyboard.", "Pinch to join. Spread to split.") if pad else
              ("One-handed mode", "Hands full?", "Swipe the toolbar to shift the keys."))
    return [
        ("#7cff8a", "Symbols", "6 bananas for $3?", "Hold D for $ and M for ?"),
        ("#7de8da", "Swipe typing", "One coffee. One swipe.",
         "Swipe straight across the gap." if pad else "Slide through the letters. Lift to type."),
        ("#ffda70", "Autocorrect", "Nice misatkee.", "Space fixes it. Delete puts it back."),
        ("#9bdcff", *layout),
        ("#c4b3ff", "With MonkeyBoard Pro", "Friday. Wait. Thursday.", "Correct yourself as you dictate."),
        ("#7cff8a", "With MonkeyBoard Pro", "Ripe for a change?", "Pick separate colors for light and dark."),
    ]


def font(size, weight, text, width):
    """Match the heavy rounded type on the screenshot keycaps."""
    from PIL import ImageFont

    def rounded(points):
        face = ImageFont.truetype("/System/Library/Fonts/SFNSRounded.ttf", points)
        face.set_variation_by_name(weight)
        return face

    face = rounded(size)
    return rounded(int(size * min(1, width / face.getlength(text))))


def caption(chapter, width, promo):
    from PIL import Image, ImageDraw

    accent, label, headline, detail = chapter
    # Draw at a common size and downsample to antialias the outline and lip.
    w, h = 1800, 604
    image = Image.new("RGBA", (w, h))
    draw = ImageDraw.Draw(image)
    if not promo:
        draw.rounded_rectangle((0, 0, w - 1, h - 1), 100, fill=INK)
        draw.rounded_rectangle((12, 12, w - 13, h - 47), 88, fill=accent)
    for text, y, size, weight, color in [
        (label.upper(), 104, 70, "Heavy", accent if promo else "#08483e"),
        (headline, 272, 176, "Black", "white" if promo else INK),
        (detail, 452, 86, "Bold", "#e4f5f0" if promo else INK),
    ]:
        face = font(size, weight, text, w - 136)
        draw.text((w // 2, y), text, fill=color, font=face, anchor="mm")
    return image.resize((width, round(h * width / w)), Image.Resampling.LANCZOS)


def promo_frame(screen):
    """Keep the frame, wordmark and lighting exclusive to the portrait ad."""
    from PIL import Image, ImageDraw, ImageFilter

    size = OUTPUTS["promo"][1]
    canvas = Image.new("RGBA", size, "#081720")
    glow = Image.radial_gradient("L").point(lambda v: round(255 * (max(0, 1 - v / 180)) ** 2))
    for color, left, top in [("#198979", -1000, -940), ("#514280", 120, 80), ("#0a695d", -970, 890)]:
        canvas.paste(color, (left, top, left + 2000, top + 2000), glow.resize((2000, 2000)))
    x, y, w, h = screen
    shadow = Image.new("L", size)
    ImageDraw.Draw(shadow).rounded_rectangle((x - 12, y, x + w + 12, y + h + 32), 90, fill=210)
    canvas.paste("black", (0, 0, *size), shadow.filter(ImageFilter.GaussianBlur(42)))
    draw = ImageDraw.Draw(canvas)
    for inset, fill in [(11, "#627b7c"), (8, INK), (0, (0, 0, 0, 0))]:
        draw.rounded_rectangle((x - inset, y - inset, x + w - 1 + inset, y + h - 1 + inset),
                               84 + inset, fill=fill)
    logo = Image.open(ROOT / "App/Assets.xcassets/Mark.imageset/Mark.png").resize((76, 76), Image.Resampling.LANCZOS)
    face = font(54, "Heavy", "MonkeyBoard", 420)
    left = round((size[0] - face.getlength("MonkeyBoard") - 94) / 2)
    mask = Image.new("L", logo.size)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, 75, 75), 18, fill=255)
    canvas.paste(logo, (left, 38), mask)
    draw.text((left + 94, 76), "MonkeyBoard", font=face, anchor="lm", fill="white")
    return canvas


def overlay_frames(slot, width, height):
    from PIL import Image, ImageDraw

    promo = slot == "promo"
    beats = chapters(slot == "ipad")
    lengths = [frames for _, frames in CUTS[:5]] + [sum(n for _, n in CUTS[5:])]
    if len(beats) != len(lengths):
        raise ValueError("Each chapter needs a caption")
    for index, (chapter, length) in enumerate(zip(beats, lengths)):
        card = caption(chapter, width, promo)
        for frame in range(length):
            layer = Image.new("RGBA", (width, height))
            # Ease the caption in just above the keyboard and keep the typed result visible.
            enter = 1 - (1 - min(1, frame / 10)) ** 3
            leave = 1 if index == len(beats) - 1 else min(1, (length - frame) / 9)
            y = round((1 - enter) * 20)
            layer.paste(card, (0, y))
            layer.putalpha(layer.getchannel("A").point(lambda a: round(a * enter * leave)))
            draw = ImageDraw.Draw(layer)
            margin = width // 12
            stride = (width - margin * 2) / len(beats)
            for i, beat in enumerate(beats):
                x = round(margin + stride * i)
                end = round(margin + stride * (i + 1)) - 9
                bar = (x, height - 12, end, height - 3)
                draw.rounded_rectangle(bar, 5, fill="#84969572")
                fraction = 1 if i < index else (frame + 1) / length if i == index else 0
                if fraction > 0:
                    dark = index in (3, 4) or (index == 5 and frame >= CUTS[5][1])
                    color = beat[0] if promo or dark else "#14756c"
                    draw.rounded_rectangle((x, bar[1], x + max(1, round((end - x) * fraction)), bar[3]), 5, fill=color)
            yield layer.tobytes()


def probe(path):
    result = subprocess.check_output(["ffprobe", "-v", "error", "-show_streams", "-of", "json", path])
    return json.loads(result)["streams"]


def compose(slot, raw, temp):
    destination, (width, height), screen = OUTPUTS[slot]
    x, y, w, h = screen
    promo = slot == "promo"
    # Threaded rate control can change the encoded bytes on a second render of the same takes.
    command = ["ffmpeg", "-nostdin", "-loglevel", "error", "-filter_complex_threads", "1", "-y"]
    filters = []
    for i, (name, frames) in enumerate(CUTS):
        source = raw / f"{name}.mov"
        video = probe(source)[0]
        if (video["width"], video["height"]) != ((2064, 2752) if slot == "ipad" else (1320, 2868)):
            raise ValueError(f"Wrong device or orientation in {source}")
        command.extend(["-i", source])
        # Skip test-runner waits. Always leave time to see the completed text.
        duration = float(video["duration"])
        start = max(0, duration - 6.0) if name == "cleanup" else 0
        stop = duration - (0.35 if name == "night" else 0.85)
        if stop <= start:
            raise ValueError(f"Truncated recording: {source}")
        scale = frames / FPS / (stop - start)
        filters.append(
            f"[{i}:v]trim=start={start}:end={stop},setpts=(PTS-STARTPTS)*{scale},"
            f"fps={FPS},scale={w}:{h}:flags=lanczos,setsar=1,"
            f"tpad=stop_mode=clone:stop_duration=1,trim=end_frame={frames}[v{i}]"
        )
    streams = "".join(f"[v{i}]" for i in range(len(CUTS)))
    filters.append(f"{streams}concat=n={len(CUTS)}:v=1:a=0[app]")
    base = "app"
    layer_index = len(CUTS)
    if promo:
        art = temp / "frame.png"
        promo_frame(screen).save(art)
        command.extend(["-i", art])
        filters.append(f"[app]pad={width}:{height}:{x}:{y}[padded]")
        filters.append(f"[padded][{layer_index}:v]overlay[framed]")
        layer_index += 1
        base = "framed"
    cw, ch, top = {"iphone": (710, 308, 674), "ipad": (940, 392, 538), "promo": (904, 300, 108)}[slot]
    filters.append(f"[{base}][{layer_index}:v]overlay=x=(W-w)/2:y={top}:shortest=1[out]")
    target = temp / destination.name
    command += [
        "-f", "rawvideo", "-video_size", f"{cw}x{ch}", "-pixel_format", "rgba", "-framerate", str(FPS), "-i", "-",
        "-f", "lavfi", "-i", "anullsrc=channel_layout=stereo:sample_rate=48000",
        "-filter_complex", ";".join(filters), "-map", "[out]", "-map", f"{layer_index + 1}:a",
        "-t", str(TOTAL / FPS), "-c:v", "libx264", "-threads:v", "1", "-pix_fmt", "yuv420p", "-profile:v", "high",
        "-level:v", "4.0", "-crf", "15", "-maxrate", "12M", "-bufsize", "12M", "-r", str(FPS),
        "-c:a", "aac", "-b:a", "256k", "-movflags", "+faststart", target,
    ]
    with subprocess.Popen(command, stdin=subprocess.PIPE) as encoder:
        for frame in overlay_frames(slot, cw, ch):
            encoder.stdin.write(frame)
    if encoder.returncode:
        raise RuntimeError(f"Encoding {destination} failed")
    validate(slot, target)
    destination.parent.mkdir(parents=True, exist_ok=True)
    target.replace(destination)


def validate(slot, path):
    _, size, (x, y, w, h) = OUTPUTS[slot]
    streams = probe(path)
    if [stream["codec_type"] for stream in streams] != ["video", "audio"]:
        raise ValueError(f"Expected one video and one audio stream: {path}")
    video, audio = streams
    duration = float(video["duration"])
    if ((video["width"], video["height"]) != size or video["codec_name"] != "h264"
            or video["profile"] != "High" or video["level"] > 40
            or video["pix_fmt"] != "yuv420p" or video["avg_frame_rate"] != "30/1"
            or int(video["nb_frames"]) != TOTAL or not 15 <= duration <= 30):
        raise ValueError(f"Invalid dimensions, codec or frame count: {path}")
    if (audio["codec_name"] != "aac" or audio["channels"] != 2 or audio["sample_rate"] != "48000"
            or abs(float(audio["duration"]) - duration) > 0.05):
        raise ValueError(f"Missing or invalid stereo audio: {path}")
    # Sample the keyboard only. Captions, the progress bar and the blinking caret
    # must not make a frozen scene pass. Ignore the first and last samples at a cut.
    thumb = 160 * 64
    data = subprocess.check_output([
        "ffmpeg", "-v", "error", "-xerror", "-i", path, "-vf",
        f"fps=10,crop={w}:{h//4}:{x}:{y+h*3//4},scale=160:64,format=gray",
        "-f", "rawvideo", "-",
    ])
    if len(data) != TOTAL // 3 * thumb:
        raise ValueError(f"Incomplete video in {path}")
    offset = 0
    for scene, length in CUTS:
        end = offset + length // 3
        samples = [data[i * thumb:(i + 1) * thumb] for i in range(offset + 1, end - 1)]
        changes = [sum(abs(a - b) > 18 for a, b in zip(first, second))
                   for first, second in zip(samples, samples[1:])]
        if sum(change >= 10 for change in changes) < 2:
            raise ValueError(f"No keyboard action in {scene} in {path.name}: {changes}")
        offset = end
    print(f"Verified {path.name} ({size[0]} × {size[1]}, {duration:.1f}s, 30 fps, H.264, stereo AAC)", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Only check existing videos")
    parser.add_argument("slots", nargs="*", help="iphone, ipad, promo (default all)")
    args = parser.parse_args()
    if not args.check:
        BUILD.mkdir(parents=True, exist_ok=True)
    for slot in args.slots or OUTPUTS:
        if slot not in OUTPUTS:
            parser.error(f"Unknown slot {slot}")
        if args.check:
            validate(slot, OUTPUTS[slot][0])
        else:
            with tempfile.TemporaryDirectory(dir=BUILD) as folder:
                compose(slot, BUILD / "raw" / ("ipad" if slot == "ipad" else "iphone"), Path(folder))


if __name__ == "__main__":
    main()
