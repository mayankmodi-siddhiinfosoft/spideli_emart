# Creates the missing `dynamic_notification` templates of on-demand bookings
# and their tasks (.claude/ONDEMAND-NOTIFICATIONS.md), in the live Firestore
# (project spideli-870b0) or, with --emulator, in the local emulator.
#
# Why (client report, 15 Dec 2026): when a worker completed a task, the
# provider and the customer got "configurer les notifications / La
# configuration des notifications est en attente": the placeholder older
# Customer and Worker builds send when the admin has no template for the push.
# Builds from 15 Dec 2026 on send nothing without a template, so each push
# needs its template to reach anyone.
#
# Two wordings:
#   plain (default)  no placeholders: right on EVERY build, old or new. It
#                    also ends the placeholder push on phones not updated yet.
#   --placeholders   names the service, the people and the task, e.g.
#                    'Task completed: Paint the kitchen – booking #A1b2C3d4
#                    (12000 FCFA)'. Only builds from 15 Dec 2026 on fill them:
#                    older builds send the {braces} as written, and {taskPrice}
#                    and the short {bookingId} need builds from 23 Dec 2026.
#                    Use it only once every phone has the new Customer,
#                    Provider and Worker apps.
# Placeholders (filled by every app that sends the template):
#   {serviceName}   the booked service's title
#   {customerName}  the customer's name
#   {providerName}  the provider's name
#   {bookingId}     the booking number the apps show after "#" (the last 8
#                   characters of the booking id; builds of 15-22 Dec 2026:
#                   the whole id)
#   {orderId}       the whole booking id
#   {taskTitle}     the task's title (task templates only)
#   {taskPrice}     the task's price in the booking's money, as the app shows
#                   it (task_added, task_started, task_done, task_payment_due)
# The texts are English, like the other templates. The admin can reword any of
# them (Admin > Dynamic Notifications) at any time: the apps read them at each
# push.
#
# CREATE-ONLY: a template type that already exists is skipped, never
# overwritten. "Exists" is judged as the apps judge it: they read the first
# template (by document id) whose type is exactly the push's, and send nothing
# when it has no subject and no message. Such a blank one, several of one
# type, or a type that differs only by case or spaces (which the apps never
# read) are listed for the admin to fix on the panel, not created again.
# --upgrade is the one change: it replaces a plain text that this script
# created, and only while it is unchanged (checked again at the write), by its
# placeholder text. DRY RUN by default; writes only with --apply.
#
#   python3 .claude/seed_ondemand_templates.py                                  # live: what it would create (plain)
#   python3 .claude/seed_ondemand_templates.py --apply                          # live: create them, plain
#   python3 .claude/seed_ondemand_templates.py --placeholders --apply           # live: create them with placeholders (new builds only)
#   python3 .claude/seed_ondemand_templates.py --upgrade --apply                # live: plain -> placeholders (new builds only)
#   python3 .claude/seed_ondemand_templates.py --emulator --placeholders --apply   # local emulator (127.0.0.1:8080)
import datetime
import json
import random
import string
import sys
import urllib.error
import urllib.parse
import urllib.request

APPLY = '--apply' in sys.argv
EMULATOR = '--emulator' in sys.argv
PLACEHOLDERS = '--placeholders' in sys.argv
UPGRADE = '--upgrade' in sys.argv
KEY = 'AIzaSyDzPw53B4IC7ghgwjSdng4FmBg860V9zPs'  # the apps' public web API key
PROJECT = 'spideli-870b0'
if EMULATOR:
    BASE = f'http://127.0.0.1:8080/v1/projects/{PROJECT}/databases/(default)/documents'
    HEADERS = {'Content-Type': 'application/json', 'Authorization': 'Bearer owner'}
    SUFFIX = ''
else:
    BASE = f'https://firestore.googleapis.com/v1/projects/{PROJECT}/databases/(default)/documents'
    HEADERS = {'Content-Type': 'application/json'}
    SUFFIX = f'key={KEY}'
SERVICE_TYPE = 'On Demand Service'

# (type, who gets it, subject, message with placeholders, plain message): the
# rows of .claude/ONDEMAND-NOTIFICATIONS.md "Events". Each text must be right
# for every recipient in "who gets it".
TEMPLATES = [
    ('booking_placed', 'provider', 'New booking',
     '{customerName} booked {serviceName}. Open Bookings to accept or decline it.',
     'You have a new booking. Open Bookings to accept or decline it.'),
    ('service_cancelled', 'provider, worker', 'Booking cancelled',
     '{customerName} cancelled the {serviceName} booking.',
     'The customer cancelled a booking.'),
    # Also sent when the customer pays some of the tasks of a task job: never
    # "the booking is paid".
    ('booking_paid', 'provider, worker', 'Payment received',
     '{customerName} made a payment on the {serviceName} booking.',
     'The customer made a payment on a booking.'),
    ('extra_charges_paid', 'provider, worker', 'Extra charges paid',
     '{customerName} paid the extra charges of the {serviceName} booking.',
     'The customer paid the extra charges of a booking.'),
    ('provider_accepted', 'customer', 'Booking accepted',
     '{providerName} accepted your {serviceName} booking.',
     'Your booking was accepted.'),
    ('provider_rejected', 'customer', 'Booking declined',
     '{providerName} declined your {serviceName} booking.',
     'Your booking was declined.'),
    ('provider_rejected_worker', 'worker', 'Job cancelled',
     '{providerName} cancelled the {serviceName} job for {customerName}.',
     'The provider cancelled a job assigned to you.'),
    ('provider_self_assigned', 'customer', 'Your provider is on it',
     '{providerName} will carry out your {serviceName} booking.',
     'Your provider will carry out your booking.'),
    ('worker_assigned', 'worker', 'New job',
     '{providerName} assigned you the {serviceName} job for {customerName}.',
     'You were assigned a new job.'),
    ('worker_assigned_customer', 'customer', 'Worker assigned',
     'A worker was assigned to your {serviceName} booking.',
     'A worker was assigned to your booking.'),
    ('worker_changed_customer', 'customer', 'Worker changed',
     'Another worker will carry out your {serviceName} booking.',
     'Another worker will carry out your booking.'),
    ('worker_unassigned', 'worker', 'Job removed',
     '{providerName} removed you from the {serviceName} job for {customerName}.',
     'You were removed from a job.'),
    ('service_intransit', 'customer', 'Service started',
     'Your {serviceName} booking has started.',
     'Your booking has started.'),
    ('stop_time', 'customer', 'Time stopped',
     'The time of your {serviceName} booking was stopped.',
     'The time of your booking was stopped.'),
    ('service_charges', 'customer', 'Extra charges added',
     'Extra charges were added to your {serviceName} booking. Please check and pay them.',
     'Extra charges were added to your booking. Please check and pay them.'),
    ('service_completed', 'customer', 'Service completed',
     'Your {serviceName} booking is completed.',
     'Your booking is completed.'),
    # Tasks (client points 88 and 71): each names the task and the booking
    # number, a completed or payable one its price. Never to the person who
    # acted (a worker who completes a task is not told).
    ('task_added', 'customer, worker', 'New task',
     'New task: {taskTitle} – booking #{bookingId}',
     'A task was added to a booking.'),
    ('task_started', 'customer, provider', 'Task started',
     'Task started: {taskTitle} – booking #{bookingId}',
     'A task of a booking has started.'),
    ('task_done', 'customer, provider', 'Task completed',
     'Task completed: {taskTitle} – booking #{bookingId} ({taskPrice})',
     'A task of a booking is done.'),
    ('task_comment', 'customer, provider, worker', 'New comment on a task',
     'New comment on the task {taskTitle} – booking #{bookingId}',
     'There is a new comment on a task of a booking.'),
    ('task_payment_due', 'customer', 'Task to pay',
     'Task to pay: {taskTitle} – booking #{bookingId} ({taskPrice})',
     'A task of your booking is done. Please pay for it.'),
]

# Subjects this script used before for the same plain text: --upgrade still
# knows such a template as its own.
OLD_SUBJECTS = {'task_done': 'Task done'}


def url(path, query=''):
    parts = [q for q in (query, SUFFIX) if q]
    return f'{BASE}/{path}' + ('?' + '&'.join(parts) if parts else '')


def request(method, target, body=None):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(target, data=data, headers=HEADERS, method=method)
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, json.load(r)
    except urllib.error.HTTPError as e:
        return e.code, json.load(e)


def template_docs():
    """Every dynamic_notification document, in document-id order: the order in
    which the apps' query (type == X, no orderBy) returns them; they use the
    first. Each: id, type (as stored: the apps' match is exact), subject,
    message, updateTime."""
    docs, token = [], ''
    while True:
        status, body = request('GET', url('dynamic_notification', 'pageSize=300' + (f'&pageToken={urllib.parse.quote(token)}' if token else '')))
        if status != 200:
            sys.exit(f'Could not read dynamic_notification: {body}')
        for d in body.get('documents', []):
            f = d.get('fields', {})

            def text(k):
                return f.get(k, {}).get('stringValue') or ''

            docs.append({'name': d['name'], 'id': d['name'].split('/')[-1], 'type': text('type'), 'subject': text('subject').strip(),
                         'message': text('message').strip(), 'updateTime': d.get('updateTime', '')})
        token = body.get('nextPageToken', '')
        if not token:
            return sorted(docs, key=lambda d: d['id'])


def create(doc_id, data):
    fields = {k: ({'timestampValue': v.strftime('%Y-%m-%dT%H:%M:%S.%fZ')} if isinstance(v, datetime.datetime) else {'stringValue': v}) for k, v in data.items()}
    status, body = request('POST', url('dynamic_notification', f'documentId={urllib.parse.quote(doc_id)}'), {'fields': fields})
    return 'created' if status == 200 else f'FAILED ({status}): {body.get("error", {}).get("message", body)}'


def set_message(doc, message):
    # One write whose precondition is the template's updateTime, so an admin's
    # edit made since the read is never overwritten. The precondition goes in
    # a commit's body: the emulator ignored it as a PATCH query parameter.
    write = {'update': {'name': doc['name'], 'fields': {'message': {'stringValue': message}}},
             'updateMask': {'fieldPaths': ['message']},
             'currentDocument': {'updateTime': doc['updateTime']} if doc['updateTime'] else {'exists': True}}
    status, body = request('POST', f'{BASE}:commit' + (f'?{SUFFIX}' if SUFFIX else ''), {'writes': [write]})
    if status == 200:
        return 'upgraded'
    error = body.get('error', {})
    if error.get('status') == 'FAILED_PRECONDITION':
        return 'changed since it was read, left as it is'
    return f'FAILED ({status}): {error.get("message", body)}'


now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
mode = 'UPGRADE plain -> placeholders' if UPGRADE else ('placeholders' if PLACEHOLDERS else 'plain')
print(('EMULATOR ' if EMULATOR else 'LIVE ') + mode + (' APPLY' if APPLY else ' DRY RUN (add --apply to write)'))
docs = template_docs()
for type_, to, subject, message, plain in TEMPLATES:
    mine = [d for d in docs if d['type'] == type_]  # what the apps' query finds, in its order
    used = mine[0] if mine else None  # the one the apps use
    several = f' ({len(mine)} templates of this type: the apps use {used["id"]}, the first by document id)' if len(mine) > 1 else ''
    near = [d['type'] for d in docs if d['type'] != type_ and d['type'].strip().lower() == type_.lower()]
    near_note = f'; {", ".join(repr(t) for t in near)} is close, but the apps never read it: correct its type in Admin > Dynamic Notifications' if near else ''
    if UPGRADE:
        if not mine:
            print(f' - {type_}: no template yet (create it first){near_note}')
        elif len(mine) > 1:
            print(f' - {type_}: {len(mine)} templates of this type, left as they are')
        elif used['subject'] in (subject, OLD_SUBJECTS.get(type_)) and used['message'] == plain:
            print(f' - {type_}:', set_message(used, message) if APPLY else f'would become: {message}')
        else:
            print(f' - {type_}: not the plain text of this script, left as it is')
        continue
    if used and (used['subject'] or used['message']):
        print(f' - {type_}: already exists, skipped{several}')
        continue
    if used:
        print(f' - {type_}: the apps use template {used["id"]}, which has no subject and no message: fill it in Admin > Dynamic Notifications (not created again){several}')
        continue
    if near:
        print(f' - {type_}: no template of exactly this type{near_note} (not created, so that its text is not doubled)')
        continue
    doc_id = ''.join(random.choice(string.ascii_letters + string.digits) for _ in range(20))
    data = {'id': doc_id, 'type': type_, 'subject': subject, 'message': message if PLACEHOLDERS else plain, 'service_type': SERVICE_TYPE, 'createdAt': now}
    print(f' - {type_} (to the {to}):', create(doc_id, data) if APPLY else f'would create: {subject} / {data["message"]}')
