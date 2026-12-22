#!/usr/bin/env python3
"""Fetches the Sound Studio's recordings from Freesound and prepares them for the app.

Every recording is CC0 (checked again here). For each source below the script downloads
Freesound's high-quality preview, then:

  bed   a continuous texture (rain, wind, a street). The steadiest stretch of `length`
        seconds is kept (no planes, no thunderclap in the rain), loudness-normalised to
        -24 LUFS, and stored as stereo AAC.
  shot  a single event (a bell, a drum hit, a car going by). Leading silence is trimmed,
        it's cut at `length` seconds with a short fade, peak-normalised, and stored as mono
        AAC. One recording can give several shots through `starts`: seconds, or
        (start, length) or (start, length, midi) when each differs. `midi` is the note it
        plays, for instruments the app retunes; without it the app estimates the pitch.
        `highpass` (Hz) removes the rumble under a recording that has none itself.

It writes sounds.json (what the app reads) and CREDITS.md. Swap a sound by changing its id
and running the script again:

    ~/.config/seseragi/freesound.key   your Freesound API key (freesound.org/apiv2/apply)
    assets/sounds/fetch-sounds.py      needs ffmpeg and afconvert (macOS)
    assets/sounds/fetch-sounds.py koto taiko   only these layers; the others stay as they are
"""

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.parse
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
KEY_FILE = Path.home() / ".config/seseragi/freesound.key"

# layer, kind, tags, Freesound id, options
SOURCES = [
    # Rain: density blends light into heavy.
    ("rain", "bed", ["light"], 200273, {}),
    ("rain", "bed", ["light"], 200271, {}),
    ("rain", "bed", ["light"], 607070, {}),
    ("rain", "bed", ["light"], 56308, {}),
    ("rain", "bed", ["heavy"], 56311, {}),
    ("rain", "bed", ["heavy"], 255900, {}),
    ("rain", "bed", ["heavy"], 188655, {}),
    # Thunder: the Closeness slider picks between these.
    ("thunder", "shot", ["distant"], 581124, {"length": 12}),
    ("thunder", "shot", ["distant"], 581125, {"length": 20}),
    ("thunder", "shot", ["distant"], 581122, {"length": 25}),
    ("thunder", "shot", ["distant"], 486557, {"length": 20}),
    ("thunder", "shot", ["distant"], 778374, {"length": 22}),
    ("thunder", "shot", ["close"], 505113, {"length": 11}),
    ("thunder", "shot", ["close"], 534023, {"length": 13}),
    ("thunder", "shot", ["close"], 521096, {"length": 25}),
    ("thunder", "shot", ["close"], 567945, {"length": 15}),
    ("thunder", "shot", ["close"], 2689, {"length": 15}),
    # Wind.
    ("wind", "bed", ["light"], 459977, {}),
    ("wind", "bed", ["light"], 181801, {}),
    ("wind", "bed", ["heavy"], 459981, {}),
    ("wind", "bed", ["heavy"], 390740, {}),
    # Ocean.
    ("ocean", "bed", ["light"], 352356, {}),
    ("ocean", "bed", ["light"], 376795, {}),
    ("ocean", "bed", ["heavy"], 241824, {}),
    ("ocean", "bed", ["heavy"], 412308, {}),
    # Stream.
    ("stream", "bed", ["light"], 446019, {}),
    ("stream", "bed", ["light"], 236981, {}),
    ("stream", "bed", ["heavy"], 433589, {}),
    ("stream", "bed", ["heavy"], 191360, {}),
    # Campfire.
    ("fire", "bed", ["light"], 350757, {}),
    ("fire", "bed", ["light"], 729396, {}),
    ("fire", "bed", ["heavy"], 563766, {}),
    ("fire", "bed", ["heavy"], 414482, {}),
    ("fire", "bed", ["heavy"], 204348, {}),
    # Falling leaves: rustles scattered by density, over leaves blowing along.
    ("leaves", "shot", [], 362253, {"length": 6, "starts": [0, 5]}),
    ("leaves", "shot", [], 443065, {"length": 6}),
    ("leaves", "shot", [], 437356, {"length": 8}),
    ("leaves", "shot", [], 117884, {"length": 6, "starts": [2, 10, 18]}),
    ("leaves", "bed", ["heavy"], 457318, {}),
    # Birds: a bird or two, up to a full dawn chorus.
    ("birds", "bed", ["light"], 462136, {"length": 30}),
    ("birds", "bed", ["light"], 466172, {}),
    ("birds", "bed", ["light"], 853671, {}),
    ("birds", "bed", ["heavy"], 463903, {}),
    ("birds", "bed", ["heavy"], 573080, {}),
    # Crickets.
    ("crickets", "bed", ["light"], 522298, {}),
    ("crickets", "bed", ["light"], 333221, {}),
    ("crickets", "bed", ["heavy"], 328293, {}),
    # Wind chimes: real chimes, untuned, so they ignore the key.
    ("windChimes", "bed", ["light"], 437335, {}),
    ("windChimes", "bed", ["light"], 398495, {"length": 25}),
    ("windChimes", "bed", ["heavy"], 437337, {}),
    ("windChimes", "bed", ["heavy"], 196712, {}),
    # Bells and bowls: retuned to the key by the app.
    ("bells", "shot", [], 131348, {"length": 8}),
    ("bells", "shot", [], 668647, {"length": 13}),
    ("bells", "shot", [], 94024, {"length": 6}),
    ("bells", "shot", [], 397352, {"length": 20}),
    ("singingBowl", "shot", [], 271370, {"length": 7}),
    ("singingBowl", "shot", [], 707797, {"length": 9}),
    ("singingBowl", "shot", [], 879800, {"length": 12}),
    ("singingBowl", "shot", [], 240934, {"length": 12}),
    ("singingBowl", "shot", [], 202017, {"length": 20}),
    # Guitar: single nylon-string notes, retuned to the scale by the app.
    *[("guitar", "shot", [], i, {"length": 6}) for i in range(785484, 785495)],
    # Hand drums.
    ("drums", "shot", ["low"], 345629, {"length": 2}),
    ("drums", "shot", ["low"], 345634, {"length": 2}),
    ("drums", "shot", ["low"], 345636, {"length": 2}),
    ("drums", "shot", ["low"], 54020, {"length": 1.5}),
    ("drums", "shot", ["high"], 158969, {"length": 1}),
    ("drums", "shot", ["high"], 158968, {"length": 1}),
    ("drums", "shot", ["high"], 54022, {"length": 1}),
    ("drums", "shot", ["high"], 219157, {"length": 1}),
    ("drums", "shot", ["shaker"], 199823, {"length": 1}),
    ("drums", "shot", ["shaker"], 199822, {"length": 1}),
    # City: a quiet night street up to a busy one, with cars and the odd horn.
    ("city", "bed", ["light"], 330427, {}),
    ("city", "bed", ["light"], 454072, {}),
    ("city", "bed", ["heavy"], 36734, {}),
    ("city", "bed", ["heavy"], 110310, {}),
    ("city", "bed", ["heavy"], 462494, {}),
    ("city", "shot", ["car"], 171447, {"length": 6}),
    ("city", "shot", ["car"], 465397, {"length": 10}),
    ("city", "shot", ["car"], 462862, {"length": 6}),
    ("city", "shot", ["car"], 176215, {"length": 12}),
    ("city", "shot", ["horn"], 434878, {"length": 2}),
    ("city", "shot", ["horn"], 423990, {"length": 2}),
    ("city", "shot", ["horn"], 436589, {"length": 2}),
    # Japan. Pedestrian signals: piyo-piyo for one direction, kakkou for the other.
    ("crossing", "shot", ["piyo"], 841809, {"starts": [(0.1, 0.35)], "highpass": 700}),
    ("crossing", "shot", ["kakkou"], 841810, {"starts": [(0.2, 0.75)], "highpass": 500}),
    # Railway crossing (fumikiri): bells, a train, and the gate opening again.
    ("railCrossing", "shot", [], 872621, {"starts": [(6, 44)]}),
    ("railCrossing", "shot", [], 490524, {"starts": [(1, 34)]}),
    # Station: waiting trains and announcements, ticket gates, signals and a passing Shinkansen.
    ("station", "bed", ["light"], 364854, {}),
    ("station", "bed", ["heavy"], 136417, {}),
    ("station", "bed", ["heavy"], 361913, {"start": 150}),
    ("station", "shot", ["gate"], 364877, {"starts": [(0.25, 1.6)]}),
    ("station", "shot", ["signal"], 364879, {"starts": [(10, 6)], "highpass": 500}),
    ("station", "shot", ["train"], 17204, {"starts": [(2, 17)]}),
    ("station", "shot", ["train"], 17205, {"starts": [(1.5, 17)]}),
    # Cicadas in Tokyo, from one tree to a shrine full of them.
    ("cicadas", "bed", ["light"], 483360, {}),
    ("cicadas", "bed", ["light"], 79086, {}),
    ("cicadas", "bed", ["heavy"], 321589, {}),
    ("cicadas", "bed", ["heavy"], 670520, {"length": 32}),
    # Uguisu, the Japanese bush warbler: hoo-hokekyo.
    ("uguisu", "shot", [], 524526, {"starts": [(0.6, 1.5), (11.5, 1.1), (28.6, 1.5), (54.2, 1.1)], "highpass": 1000}),
    # Furin, the glass bell that hangs outside in summer.
    ("furin", "shot", [], 501168, {"starts": [(0.4, 2.3, 108.5)], "highpass": 2500}),
    # Shishi-odoshi: water filling a bamboo pipe until it tips and knocks.
    ("shishiOdoshi", "bed", ["light"], 107226, {}),
    ("shishiOdoshi", "shot", [], 588244, {"length": 2.9}),
    # Shrine and temple: footsteps on gravel, bells on a rope, coins, a gong, a chanting monk.
    ("shrine", "bed", ["light"], 22098, {}),
    ("shrine", "bed", ["heavy"], 473792, {"length": 30}),
    ("shrine", "shot", ["mokugyo"], 607215, {"length": 1}),
    ("shrine", "shot", ["bell"], 364846, {"starts": [(7.3, 4.5), (15.4, 5.7)]}),
    ("shrine", "shot", ["coins"], 364848, {"length": 1}),
    ("shrine", "shot", ["gong"], 364847, {"starts": [(26.75, 8), (72.6, 8)]}),
    ("shrine", "shot", ["chant"], 473790, {"starts": [(0, 25)]}),
    # Koto and shamisen: single plucks picked out of improvisations, chosen for having no other
    # string ringing along (retuning a note only works when it is one note).
    ("koto", "shot", [], 364807, {"starts": [
        (631.471, 2, 50.45), (609.211, 1.3, 55.51), (451.521, 3.2, 57.60), (501.106, 2.6, 62.34),
        (228.716, 1.3, 67.53), (373.641, 2.1, 70.30), (3.701, 2.6, 75.35)]}),
    ("koto", "shot", [], 365215, {"starts": [
        (411.486, 3.3, 63.54), (374.876, 3.3, 67.64), (155.336, 3, 69.46), (30.051, 3, 74.51),
        (181.946, 1.4, 79.21), (18.506, 3.3, 81.45)]}),
    ("shamisen", "shot", [], 365262, {"starts": [
        (284.881, 2.2, 49.74), (435.261, 1.1, 52.35), (164.096, 1.3, 59.40), (311.34, 1, 61.72),
        (323.58, 2, 63.30), (57.171, 1.2, 66.94), (338.716, 1.1, 69.67)]}),
    # Shakuhachi: long tones out of one solo.
    ("shakuhachi", "shot", [], 486487, {"highpass": 250, "starts": [
        (216.7, 2, 62.61), (53.95, 1.6, 66.62), (181.95, 2.9, 69.73), (260.5, 5, 69.52), (157.05, 2.4, 71.96),
        (227.95, 1.7, 73.82), (36.106, 2.2, 76.63), (231.646, 1.6, 76.83), (235.97, 2.3, 81.75)]}),
    # Taiko: the drum, and the rim (ka).
    ("taiko", "shot", ["don"], 624844, {"starts": [(74.72, 3.2), (53.82, 2.1)]}),
    ("taiko", "shot", ["ka"], 386888, {"length": 0.5}),
    # Matsuri: drums and flutes, and a crowd carrying a portable shrine through Asakusa.
    ("matsuri", "bed", ["light"], 315888, {"start": 24}),
    ("matsuri", "bed", ["heavy"], 315903, {}),
    # Footsteps: single steps the app turns into people walking by, over a crowd.
    ("footsteps", "shot", ["pavement"], 637556, {"starts": [(s, 0.5) for s in (0.66, 1.33, 1.96, 2.47, 3.07, 3.65, 4.28, 4.88)]}),
    *[("footsteps", "shot", ["gravel"], i, {"length": 0.7}) for i in range(384871, 384881)],
    ("footsteps", "bed", ["pavement"], 31791, {"start": 40}),
    ("footsteps", "bed", ["gravel"], 473792, {"length": 30}),
    # Tokyo streets: Shinagawa after one at night, up to Hiroo, Shibuya crossing and rush hour.
    ("tokyoStreets", "bed", ["light"], 42195, {}),
    ("tokyoStreets", "bed", ["heavy"], 315898, {}),
    ("tokyoStreets", "bed", ["heavy"], 31791, {}),
    ("tokyoStreets", "bed", ["heavy"], 75271, {}),
    # Old Kyoto: a quiet evening, people strolling (in Nara), and the nightingale floor of Toji-in.
    ("oldKyoto", "bed", ["light"], 390306, {"start": 2, "length": 36}),
    ("oldKyoto", "bed", ["heavy"], 785162, {}),
    ("oldKyoto", "shot", ["floor"], 46193, {"starts": [(1.2, 8), (9.5, 9.5)], "highpass": 200}),
    # New York: the busy stretches on purpose, not the steadiest ones.
    ("newYork", "bed", ["light"], 553915, {"length": 35}),
    ("newYork", "bed", ["light"], 451069, {}),
    ("newYork", "bed", ["heavy"], 424404, {"start": 62}),
    ("newYork", "bed", ["heavy"], 78512, {"start": 48}),
    ("newYork", "bed", ["heavy"], 451080, {"start": 14}),
    ("newYork", "bed", ["heavy"], 639703, {"start": 30}),
    ("newYork", "bed", ["heavy"], 451045, {"start": 95}),
    ("newYork", "shot", ["horn"], 759088, {"starts": [(2.2, 1.9)], "highpass": 250}),
    ("newYork", "shot", ["horn"], 553149, {"starts": [(4.5, 0.5)], "highpass": 250}),
    ("newYork", "shot", ["horn"], 553150, {"starts": [(2.25, 0.45)], "highpass": 250}),
    ("newYork", "shot", ["siren"], 445344, {"starts": [(0, 38)], "highpass": 250}),
    ("newYork", "shot", ["siren"], 393661, {"starts": [(0, 17)], "highpass": 250}),
    ("newYork", "shot", ["siren"], 393668, {"starts": [(3, 15)], "highpass": 250}),
]

BED_LENGTH = 40  # seconds
BED_LOUDNESS = -24  # LUFS
SHOT_PEAK = -1  # dBFS


def api(path, **params):
    params["token"] = KEY
    url = f"https://freesound.org/apiv2/{path}?{urllib.parse.urlencode(params)}"
    with urllib.request.urlopen(url) as response:
        return json.load(response)


def run(*args):
    return subprocess.run(args, check=True, capture_output=True, text=True)


def duration(path):
    out = run("ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(path)).stdout
    return float(out.strip())


def loudness_per_second(path):
    """Momentary loudness every 0.5 s, from ffmpeg's EBU R128 meter (it reports every 0.1 s)."""
    out = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", str(path), "-af",
         "ebur128=metadata=1,ametadata=print:key=lavfi.r128.M:file=-", "-f", "null", "-"],
        capture_output=True, text=True,
    ).stdout
    values = [float(v) for v in re.findall(r"lavfi\.r128\.M=(-?[\d.]+)", out)]
    return values[::5]


def steadiest_window(path, length):
    """Start of the `length`-second stretch whose loudest moment sticks out least: avoids the
    plane, the car or the thunderclap in an otherwise even recording."""
    total = duration(path)
    if total <= length + 1:
        return 0.0, max(total - 0.2, 1)
    levels = loudness_per_second(path)
    window = int(length * 2)
    best, best_start = None, 0.0
    margin = min(4, int((len(levels) - window) / 2))  # skip handling noise at either end
    for start in range(max(margin, 0), max(len(levels) - window - margin, 1)):
        chunk = sorted(levels[start:start + window])
        if not chunk:
            continue
        spike = chunk[-1] - chunk[len(chunk) // 2]
        if best is None or spike < best:
            best, best_start = spike, start / 2
    return best_start, length


def to_aac(wav, destination, bitrate):
    destination.parent.mkdir(parents=True, exist_ok=True)
    run("afconvert", "-f", "m4af", "-d", "aac", "-b", str(bitrate), str(wav), str(destination))


def make_bed(source, destination, length, start=None):
    if start is None:
        start, length = steadiest_window(source, length)
    with tempfile.TemporaryDirectory() as tmp:
        cut = Path(tmp) / "cut.wav"
        run("ffmpeg", "-y", "-v", "error", "-ss", f"{start}", "-t", f"{length}", "-i", str(source),
            "-ac", "2", "-ar", "44100", str(cut))
        stats = subprocess.run(
            ["ffmpeg", "-i", str(cut), "-af", f"loudnorm=I={BED_LOUDNESS}:TP=-2:LRA=20:print_format=json", "-f", "null", "-"],
            capture_output=True, text=True,
        ).stderr
        measured = json.loads(stats[stats.rindex("{"):stats.rindex("}") + 1])
        normalised = Path(tmp) / "bed.wav"
        run("ffmpeg", "-y", "-v", "error", "-i", str(cut), "-af",
            f"loudnorm=I={BED_LOUDNESS}:TP=-2:LRA=20:linear=true"
            f":measured_I={measured['input_i']}:measured_TP={measured['input_tp']}"
            f":measured_LRA={measured['input_lra']}:measured_thresh={measured['input_thresh']}",
            "-ar", "44100", str(normalised))
        to_aac(normalised, destination, 128000)
    return start, length


def max_volume(path, *args):
    out = subprocess.run(["ffmpeg", *args, "-i", str(path), "-af", "volumedetect", "-f", "null", "-"],
                         capture_output=True, text=True).stderr
    match = re.search(r"max_volume:\s*(-?[\d.]+) dB", out)
    return float(match.group(1)) if match else None


def make_shot(source, destination, start, length, highpass=None):
    # Silence is relative to the recording: anything 35 dB below its loudest moment.
    peak = max_volume(source, "-ss", f"{start}", "-t", f"{length + 2}")
    threshold = (peak if peak is not None else 0) - 35
    with tempfile.TemporaryDirectory() as tmp:
        cut = Path(tmp) / "cut.wav"
        run("ffmpeg", "-y", "-v", "error", "-ss", f"{start}", "-i", str(source), "-af",
            (f"highpass=f={highpass}:p=2,highpass=f={highpass}:p=2," if highpass else "") +
            f"silenceremove=start_periods=1:start_threshold={threshold}dB:start_silence=0.005,"
            f"atrim=duration={length},areverse,afade=t=in:d={min(0.08, length / 4)},areverse",
            "-ac", "1", "-ar", "44100", str(cut))
        level = max_volume(cut)
        if level is None:
            sys.exit(f"{source.name} from {start}s came out empty")
        normalised = Path(tmp) / "shot.wav"
        run("ffmpeg", "-y", "-v", "error", "-i", str(cut), "-af", f"volume={SHOT_PEAK - level}dB", str(normalised))
        to_aac(normalised, destination, 96000)
        return duration(normalised)


def slug(text):
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")[:40]


def main():
    global KEY
    if not KEY_FILE.exists():
        sys.exit(f"Put your Freesound API key in {KEY_FILE}")
    KEY = KEY_FILE.read_text().strip()
    for tool in ("ffmpeg", "ffprobe", "afconvert"):
        if not shutil.which(tool):
            sys.exit(f"{tool} is needed")

    layers = {source[0] for source in SOURCES}
    wanted = set(sys.argv[1:]) or layers
    if wanted - layers:
        sys.exit(f"No such layer: {', '.join(sorted(wanted - layers))}. Layers: {', '.join(sorted(layers))}")
    kept = []
    if wanted != layers:
        kept = [e for e in json.loads((HERE / "sounds.json").read_text())["sounds"] if e["layer"] not in wanted]

    ids = sorted({source[3] for source in SOURCES if source[0] in wanted})
    meta = {}
    for i in range(0, len(ids), 50):
        chunk = ids[i:i + 50]
        result = api("search/text/", query="", filter="id:(" + " OR ".join(map(str, chunk)) + ")", page_size=50,
                     fields="id,name,username,license,url,previews")
        meta.update({s["id"]: s for s in result["results"]})

    downloads = HERE / ".downloads"
    downloads.mkdir(exist_ok=True)
    for layer in wanted:
        shutil.rmtree(HERE / layer, ignore_errors=True)

    manifest = []
    for layer, kind, tags, sound_id, options in SOURCES:
        if layer not in wanted:
            manifest += [e for e in kept if e["layer"] == layer and e["source"]["id"] == sound_id and e not in manifest]
            continue
        info = meta.get(sound_id)
        if info is None:
            sys.exit(f"Freesound has no sound {sound_id}")
        if "zero" not in info["license"]:
            sys.exit(f"{sound_id} {info['name']} isn't CC0: {info['license']}")
        original = downloads / f"{sound_id}.ogg"
        if not original.exists():
            urllib.request.urlretrieve(info["previews"]["preview-hq-ogg"], original)

        name = slug(info["name"].rsplit(".", 1)[0])
        credit = {"id": sound_id, "name": info["name"], "author": info["username"], "url": info["url"], "license": "CC0"}
        if kind == "bed":
            file = f"{layer}/{name}-{sound_id}.m4a"
            start, length = make_bed(original, HERE / file, options.get("length", BED_LENGTH), options.get("start"))
            manifest.append({"file": file, "layer": layer, "kind": kind, "tags": tags, "source": credit})
            print(f"bed   {file}  from {start:.1f}s, {length:.0f}s")
        else:
            for index, start in enumerate(options.get("starts", [0])):
                start, length, midi = (*start, None)[:3] if isinstance(start, tuple) else (start, options.get("length", 10), None)
                suffix = f"-{index + 1}" if "starts" in options else ""
                file = f"{layer}/{name}-{sound_id}{suffix}.m4a"
                length = make_shot(original, HERE / file, start, length, options.get("highpass"))
                entry = {"file": file, "layer": layer, "kind": kind, "tags": tags, "source": credit}
                manifest.append(entry if midi is None else {**entry, "midi": midi})
                print(f"shot  {file}  {length:.1f}s")

    (HERE / "sounds.json").write_text(json.dumps({"sounds": manifest}, indent=1) + "\n")

    lines = [
        "# Sound credits",
        "",
        "The Sound Studio's recordings come from [Freesound](https://freesound.org). All of them are",
        "[CC0](https://creativecommons.org/publicdomain/zero/1.0/): free to use without credit. Thank you",
        "anyway to everyone who recorded them and gave them away.",
        "",
        "| Layer | Recording | By |",
        "|---|---|---|",
    ]
    seen = set()
    for entry in manifest:
        source = entry["source"]
        if source["id"] in seen:
            continue
        seen.add(source["id"])
        title = source["name"].replace("|", "/")
        lines.append(f"| {entry['layer']} | [{title}]({source['url']}) | {source['author']} |")
    (HERE / "CREDITS.md").write_text("\n".join(lines) + "\n")
    print(f"{len(manifest)} sounds from {len(seen)} recordings")


if __name__ == "__main__":
    main()
