#!/usr/bin/env python3
"""F82 (23 Dec 2026): one banner in several places (local emulators only).

Banners of the Shop section (odqa_shop, made by seed_ondemand.py), as the
admin now saves them: `positions` (the ticks) and `position` (the first one).

    qa_f82_two    Top + Bottom up                  opens the store odqa_store
    qa_f82_three  Middle + Bottom left + Bottom down   no link
    qa_f82_old    older banner: only position "bottom_right"
    qa_f82_bare   older banner: neither field (counts as Top)

Pictures: labelled PNGs written to .qa/emu/f82_pictures/ and served from the
Mac on port 8098:
    python3 -m http.server 8098 --directory .qa/emu/f82_pictures
    adb reverse tcp:8098 tcp:8098

Run ./start.sh, seed.py and seed_ondemand.py first, then:
    python3 seed_f82_banners.py on       the four banners (and the pictures)
    python3 seed_f82_banners.py untick   qa_f82_two loses Top (spec 5.3)
    python3 seed_f82_banners.py off      deletes the four banners
"""
import os
import sys

from seed import FS, NOW, call, put

SECTION = 'odqa_shop'
STORE = 'odqa_store'
IMG = 'http://127.0.0.1:8098'
PICTURES = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '.qa', 'emu', 'f82_pictures')
IDS = ('qa_f82_two', 'qa_f82_three', 'qa_f82_old', 'qa_f82_bare')


def pictures():
    try:
        from PIL import Image, ImageDraw, ImageFont
    except ImportError:
        print('Pillow missing: put f82_two.png, f82_three.png, f82_old.png and f82_bare.png in', PICTURES)
        return
    os.makedirs(PICTURES, exist_ok=True)
    for name, label, colour in (('f82_two', 'F82 TWO: Top + Bottom up', '#0A84FF'), ('f82_three', 'F82 THREE: Middle + Left + Down', '#34C759'),
                                ('f82_old', 'F82 OLD: Bottom right only', '#FF9500'), ('f82_bare', 'F82 BARE: no position', '#AF52DE')):
        image = Image.new('RGB', (1000, 400), colour)
        ImageDraw.Draw(image).text((40, 160), label, fill='white', font=ImageFont.load_default(size=56))
        image.save(os.path.join(PICTURES, f'{name}.png'))


def banner(id_, photo, order, positions=None, position=None, store=None):
    data = {'id': id_, 'title': photo.replace('_', ' '), 'set_order': order, 'photo': f'{IMG}/{photo}.png', 'web_banner': '', 'is_publish': True,
            'sectionId': SECTION, 'redirect_type': 'store' if store else '', 'redirect_id': store or '', 'createdAt': NOW}
    if positions is not None:
        data['positions'] = positions
        data['position'] = positions[0]
    elif position is not None:
        data['position'] = position
    put(f'banner_items/{id_}', data)


mode = sys.argv[1] if len(sys.argv) > 1 else ''
if mode == 'on':
    pictures()
    banner('qa_f82_two', 'f82_two', 1, positions=['top', 'bottom_up'], store=STORE)
    banner('qa_f82_three', 'f82_three', 2, positions=['middle', 'bottom_left', 'bottom_down'])
    banner('qa_f82_old', 'f82_old', 3, position='bottom_right')
    banner('qa_f82_bare', 'f82_bare', 4)
    print('ok: 4 banners in', SECTION, '- serve', os.path.normpath(PICTURES), 'on port 8098')
elif mode == 'untick':
    banner('qa_f82_two', 'f82_two', 1, positions=['bottom_up'], store=STORE)
    print('ok: qa_f82_two is Bottom up only')
elif mode == 'off':
    for id_ in IDS:
        call('DELETE', f'{FS}/banner_items/{id_}')
    print('ok: 4 banners deleted')
else:
    raise SystemExit(__doc__)
