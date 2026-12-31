#!/usr/bin/env python3
"""Make the short GIFs of the app guides from the guide pictures: website/static/img/guide/<asset>/<lang>/<name>.gif,
with <name>-still.png for people who asked for less motion. Every frame is a captured picture; only the pointer is
drawn, at the place docs/user-guide/callouts.json gives for the step.
"""
import argparse
import json
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageEnhance

sys.path.insert(0, str(Path(__file__).parent))
import app_guides as guides

IMAGES = guides.ROOT / 'website/static/img/guide'
CHOOSE = '{Choose files…|Choose a document|Add files}'
STORIES = {  # scene, the place that is pressed (or None), seconds
    'sign': [('sign-empty', CHOOSE, 1.6), ('sign', '#sign-button', 1.8), ('pin', '#pin-sign', 1.6),
             ('progress', None, 1.2), ('success', None, 3)],
    'verify': [('verify-empty', '{Choose files…|Choose a document|Choose a file|Choose file|Add files}', 1.6),
               ('verify', '#signer', 2.2), ('verify-details', None, 3)],
    'pin': [('pin-change', '#pin-change-button', 2.6), ('pin-changed', None, 3)],
    'phone': [('phone-scan', None, 2.2), ('phone-code', None, 2.2), ('sign-phone', None, 2.6)],
}


def pointer(frame, spot, radius, strength):
    layer = Image.new('RGBA', frame.size)
    x, y = spot
    ImageDraw.Draw(layer).ellipse((x - radius, y - radius, x + radius, y + radius), fill=(182, 40, 22, strength),
                                  outline=(182, 40, 22, 255), width=3)
    return Image.alpha_composite(frame.convert('RGBA'), layer).convert('RGB')


def place(picture, size, under):
    """The picture on the canvas; a small window lies over the dimmed main window. Returns (frame, box)."""
    full = picture.width / picture.height
    small = under is not None and (abs(full - size[0] / size[1]) > .02 or picture.width < under.width * .9)
    limit = (size[0] * .52, size[1] * .82) if small else size
    scale = min(limit[0] / picture.width, limit[1] / picture.height)
    fitted = picture.resize((round(picture.width * scale), round(picture.height * scale)), Image.LANCZOS)
    left, top = (size[0] - fitted.width) // 2, (size[1] - fitted.height) // 2
    if small:
        frame = ImageEnhance.Brightness(under.resize(size, Image.LANCZOS)).enhance(.62)
        fitted_box = (left - 1, top - 1, left + fitted.width + 1, top + fitted.height + 1)
        ImageDraw.Draw(frame).rounded_rectangle(fitted_box, 10, fill='white')
        mask = Image.new('L', fitted.size)
        ImageDraw.Draw(mask).rounded_rectangle((0, 0, *fitted.size), 10, fill=255)
        frame.paste(fitted, (left, top), mask)
    else:
        frame = Image.new('RGB', size, 'white')
        frame.paste(fitted, (left, top))
    return frame, (left, top, fitted.width, fitted.height)


def animate(asset, lang, name, callouts):
    folder = IMAGES / asset / lang
    story = [step for step in STORIES[name] if (folder / f'{step[0]}.png').exists()]
    if len(story) < 2 or (name == 'phone' and story[-1][0] != 'sign-phone'):  # Phones have no page about it.
        return None
    pictures = {scene: Image.open(folder / f'{scene}.png').convert('RGB') for scene, _, _ in story}
    main = next((folder / f'{scene}.png' for scene in ('sign', 'verify') if (folder / f'{scene}.png').exists()
                 and scene in (name, 'sign')), None)
    under = Image.open(main).convert('RGB') if main else None
    base = under or next(iter(pictures.values()))
    portrait = base.height > base.width
    size = (360, round(360 * base.height / base.width)) if portrait else (900, round(900 * base.height / base.width))
    frames, times = [], []
    for scene, spot, seconds in story:
        frame, (left, top, width, height) = place(pictures[scene], size, under)
        frames.append(frame)
        times.append(int(seconds * 1000))
        box = callouts.get(f'{asset}/{lang}/{scene}', {}).get(spot) if spot else None
        if box:
            at = (left + (box[0] + box[2] / 2) * width / 100, top + (box[1] + box[3] / 2) * height / 100)
            for radius, strength, duration in ((18, 60, 450), (11, 150, 200)):
                frames.append(pointer(frame, at, radius, strength))
                times.append(duration)
    # One palette for every frame keeps unchanged areas unchanged, so the file stays small.
    strip = Image.new('RGB', (size[0], size[1] * len(frames)))
    for index, frame in enumerate(frames):
        strip.paste(frame, (0, index * size[1]))
    # Small coloured marks (a green tick, a red cross) would lose to the many greys: give them a share of the palette.
    vivid = [pixel for pixel in strip.resize((strip.width // 3, strip.height // 3), Image.NEAREST).getdata()
             if max(pixel) - min(pixel) > 70]
    if vivid:
        extra = Image.new('RGB', (strip.width, strip.height // 2))
        kinds = sorted({(r // 12 * 12, g // 12 * 12, b // 12 * 12) for r, g, b in vivid})
        extra.putdata([kinds[index * len(kinds) // (extra.width * extra.height)] for index in range(extra.width * extra.height)])
        sample = Image.new('RGB', (strip.width, strip.height + extra.height))
        sample.paste(strip, (0, 0))
        sample.paste(extra, (0, strip.height))
        strip = sample
    palette = strip.quantize(255, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
    flat = [frame.quantize(palette=palette, dither=Image.Dither.NONE) for frame in frames]
    target = folder / f'{name}.gif'
    flat[0].save(target, save_all=True, append_images=flat[1:], duration=times, loop=0, optimize=False, disposal=1)
    flat[1 if name == 'sign' and len(flat) > 1 else 0].save(folder / f'{name}-still.png', optimize=True)
    return target


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--asset', nargs='+', default=[asset for _, asset, _ in guides.PLATFORMS.values()])
    options = parser.parse_args()
    callouts = json.loads((guides.ROOT / 'docs/user-guide/callouts.json').read_text())
    for asset in options.asset:
        for lang in guides.LOCALES:
            for name in STORIES:
                if target := animate(asset, lang, name, callouts):
                    print(target.relative_to(IMAGES), target.stat().st_size // 1024, 'KB')


if __name__ == '__main__':
    main()
