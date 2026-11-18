#!/usr/bin/env python3
"""The F7 Finance banners test (local emulators only): the Tontine, Loan and
Investment sections as on live (inactive, flags only), a region in another
country (India, QA), and banners as the admin writes them (banner_items,
no link). Pictures: labelled PNGs served from the Mac at
http://127.0.0.1:8099/ (adb reverse tcp:8099). Run after seed.py.

Finance home: Top x3 (set_order 2, 1, and "3" as text), Middle, Bottom Left +
Bottom Right, Bottom Down, Bottom, an unknown position (goes to the top),
an unpublished one and an India-only one (both hidden).
Tontine: Top. Loan: Middle. Investment: Bottom."""
from seed import NOW, put

IMG = 'http://127.0.0.1:8099'
SECTIONS = {'qa_sec_tontine': ('Tontine', 'tontine-service'), 'qa_sec_loan': ('Loan', 'loan-service'), 'qa_sec_investment': ('Investment', 'investment-service')}
for sid, (name, flag) in SECTIONS.items():
    put(f'sections/{sid}', {'id': sid, 'name': name, 'serviceType': f'{name} Service', 'serviceTypeFlag': flag, 'serviceGroup': 'finance', 'isActive': False, 'order': '9', 'regionIds': ['qa_douala']})
put('regions/qa_india', {'id': 'qa_india', 'name': 'India (QA)', 'code': 'IN', 'countryCode': 'IN', 'currencyId': 'qa_inr', 'zoneIds': [], 'publish': True, 'financeEnabled': True})
put('currencies/qa_inr', {'id': 'qa_inr', 'code': 'INR', 'name': 'Indian rupee', 'symbol': '₹', 'decimal_degits': 2, 'isActive': False, 'symbolAtRight': False})


def banner(id_, section, position, photo, order, publish=True, regions=None):
    put(f'banner_items/{id_}', {'id': id_, 'title': photo.replace('_', ' '), 'set_order': order, 'photo': f'{IMG}/{photo}.png', 'web_banner': '', 'is_publish': publish,
                                'position': position, 'sectionId': section, 'redirect_type': '', 'redirect_id': '', **({'regionIds': regions} if regions is not None else {}), 'createdAt': NOW})


banner('qa_b_top2', 'finance', 'top', 'home_top_2', 2)
banner('qa_b_top1', 'finance', 'top', 'home_top_1', 1, regions=['qa_douala'])
banner('qa_b_top3', 'finance', 'top', 'home_top_3', '3')
banner('qa_b_mid', 'finance', 'middle', 'home_middle', 1)
banner('qa_b_left', 'finance', 'bottom_left', 'home_left', 1)
banner('qa_b_right', 'finance', 'bottom_right', 'home_right', 1)
banner('qa_b_down', 'finance', 'bottom_down', 'home_down', 1)
banner('qa_b_bottom', 'finance', 'bottom', 'home_bottom', 1)
banner('qa_b_side', 'finance', 'side', 'home_side', 9)
banner('qa_b_unpub', 'finance', 'top', 'hidden_unpub', 0, publish=False)
banner('qa_b_india', 'finance', 'top', 'hidden_india', 0, regions=['qa_india'])
banner('qa_b_tontine', 'qa_sec_tontine', 'top', 'tontine_top', 1)
banner('qa_b_loan', 'qa_sec_loan', 'middle', 'loan_middle', 1)
banner('qa_b_inv', 'qa_sec_investment', 'bottom', 'investment_bottom', 1)
print('ok: 3 sections, region qa_india, 14 banners')
