#!/usr/bin/env python3
"""Zip each language's flashcard audio into one downloadable pack.

The app used to BUNDLE every language's audio — 84 MB compressed, shipped to
every device, so a user who only wanted Thai still downloaded Swahili and
Hebrew. Now the app ships with none of it and fetches `<mtCode>.zip` per language
on first run or on purchase (see app/lib/pipeline/adapters/pack_audio_store.dart).

This produces the exact tree to upload:

    dist/audio_packs/
        th.zip  ru.zip  en.zip  ...
        manifest.json     <- sizes + clip counts, for a store//download UI

Usage:
    python tools/build_audio_packs.py            # all languages
    python tools/build_audio_packs.py th ro pa   # just these

Then upload dist/audio_packs/ to the host configured in PackAudioStore.baseUrl.
"""
import json
import os
import sys
import zipfile

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(HERE, 'app', 'assets', 'lang_packs', 'audio')
OUT = os.path.join(HERE, 'dist', 'audio_packs')


def build(langs=None):
    if not os.path.isdir(SRC):
        sys.exit(f'No audio at {SRC}')
    os.makedirs(OUT, exist_ok=True)
    todo = sorted(langs or os.listdir(SRC))
    manifest = {}
    total = 0
    for mt in todo:
        d = os.path.join(SRC, mt)
        if not os.path.isdir(d):
            print(f'  {mt}: no such language folder — skipped')
            continue
        clips = [f for f in os.listdir(d) if f.endswith('.mp3')]
        if not clips:
            print(f'  {mt}: no clips — skipped')
            continue
        zpath = os.path.join(OUT, f'{mt}.zip')
        # MP3 is already compressed; STORED keeps packing fast and the size the
        # same, and makes extraction on a phone essentially free.
        with zipfile.ZipFile(zpath, 'w', zipfile.ZIP_STORED) as z:
            for c in clips:
                z.write(os.path.join(d, c), arcname=c)
        size = os.path.getsize(zpath)
        total += size
        manifest[mt] = {'clips': len(clips), 'bytes': size}
        print(f'  {mt:5} {len(clips):>4} clips  {size/1048576:6.2f} MB')

    with open(os.path.join(OUT, 'manifest.json'), 'w', encoding='utf-8') as f:
        json.dump(manifest, f, indent=2, sort_keys=True)

    # The app bundles a copy so the picker can say "Thai — 4.2 MB" BEFORE
    # downloading anything. A few hundred bytes, versus a network round-trip on
    # a screen the user opens constantly.
    if langs is None:
        asset = os.path.join(HERE, 'app', 'assets', 'lang_packs',
                             'audio_manifest.json')
        with open(asset, 'w', encoding='utf-8') as f:
            json.dump(manifest, f, separators=(',', ':'), sort_keys=True)
        print(f'wrote bundled manifest -> {asset}')
    else:
        print('partial run — bundled app manifest NOT rewritten '
              '(it would drop the languages you skipped)')

    print(f'\n{len(manifest)} packs, {total/1048576:.1f} MB total -> {OUT}')
    if manifest:
        avg = total / len(manifest) / 1048576
        print(f'average pack: {avg:.1f} MB  (what ONE user actually downloads)')


if __name__ == '__main__':
    build(sys.argv[1:] or None)
