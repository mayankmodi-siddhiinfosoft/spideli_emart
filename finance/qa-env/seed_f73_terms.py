#!/usr/bin/env python3
"""F73 on a phone (local emulators only). Run after seed_f31_f38.py.
  F73  lending: the borrower's terms of F38 (2-15 % a year, 1-6
       installments, at most 6 months, 7 days between installments), with
       durations of 1, 3 and 6 months or a day on the calendar, and the rate
       charged a year over the loan's duration or once on the amount (1-25 %)
       (APP-SPEC-F73-LOAN-DURATION-AND-INTEREST-TYPE, field names as the admin
       panel saves them).

  python3 seed_f73_terms.py              both types, durations and Custom
  python3 seed_f73_terms.py once         once on the amount only (no choice shown)
  python3 seed_f73_terms.py list         only the listed durations (no Custom)
  python3 seed_f73_terms.py f38          back to F38 alone (no F73 field)"""
import sys

from seed import FS, call, enc

F38 = {'enabled': True, 'minInterestPercent': 2, 'maxInterestPercent': 15, 'maxInstallments': 6, 'maxMonths': 6, 'minDaysBetween': 7}
F73 = {**F38, 'durationMonths': [1, 3, 6], 'durationsOnly': False, 'interestTypes': ['per_duration', 'one_time'], 'minOneTimePercent': 1, 'maxOneTimePercent': 25}
mode = sys.argv[1] if len(sys.argv) > 1 else 'both'
terms = {
    'both': F73,
    'once': {**F73, 'interestTypes': ['one_time']},
    'list': {**F73, 'durationsOnly': True},
    'f38': F38,
}[mode]
# borrowerTerms replaced whole: the other lending settings stay as they are.
call('PATCH', f'{FS}/finance_settings/qa_douala_lending?updateMask.fieldPaths=borrowerTerms', {'fields': {'borrowerTerms': enc(terms)}})
print(f'ok: F73 borrower terms ({mode}) on finance_settings/qa_douala_lending')
