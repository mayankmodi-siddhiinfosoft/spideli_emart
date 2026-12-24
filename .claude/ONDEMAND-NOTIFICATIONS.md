# On-demand booking notifications — one contract for Customer, Provider, Worker

Client requirement (3 Oct 2026): every on-demand booking action notifies the
other party, immediately, exactly once, with consistent data, and tapping the
notification opens that booking.

Booking record: `provider_orders/{orderId}` (`OnProviderOrderModel`). Statuses
(already used by all three apps — do not add new ones): `Order Placed`,
`Order Accepted`, `Order Assigned`, `Order Ongoing`, `Order Completed`,
`Order Rejected`, `Order Cancelled`.

## Data payload (every on-demand push, all values strings)

| key | value |
|---|---|
| `type` | `provider_order` (the routing key all three apps already use) |
| `event` | the event code below |
| `orderId` | the booking id (`provider_orders` doc id) |
| `status` | the booking status after the action |
| `serviceId` / `serviceName` | the booked service (`order.provider.id` / title), when known |
| `customerId` / `providerId` / `workerId` | the parties, when known |
| `senderRole` | `customer` \| `provider` \| `worker` |

Never send nulls (drop the key). Each app's existing payload builder already
stringifies values.

## Recipient and token

Always pass the recipient's id so the sender reads the CURRENT token:
customer and provider from `users/{id}.fcmToken`, worker from
`providers_workers/{id}.fcmToken`; the token copied on the booking is only a
fallback. Channel by recipient app: customer `high_importance_channel`,
provider `01`, worker `01` (see `.claude/PUSH-CHANNELS.md`).

## Title / body

Every push's title and body come from its Firestore `dynamic_notification`
template (looked up by `type`; `subject` = title, `message` = body), sent
through each app's template path (`sendFcmMessage(templateType, ...)` →
`FireStoreUtils.getNotificationContent(type)`). No notification text is
written in the apps (client rule, 3 Oct 2026): no static, translated or
fallback title/body. **A missing template: nothing is sent**, in all three
apps (and the worker's push records nothing in the customer's Notification
Center). Until 15 Dec 2026 the customer and worker apps sent the
`getNotificationContent` stub instead ("setup notification" / "Notification
setup is pending", in the SENDER's language): client report 15 Dec 2026, a
worker completing a task sent "configurer les notifications / La
configuration des notifications est en attente" to the provider and the
customer. Do NOT write to Firestore templates from the apps.

Templates used: `booking_placed`, `service_cancelled`, `booking_paid`,
`extra_charges_paid`, `provider_accepted`, `provider_rejected`,
`provider_rejected_worker`, `provider_self_assigned`, `worker_assigned`,
`worker_assigned_customer`, `worker_changed_customer`, `worker_unassigned`,
`service_intransit`, `stop_time`, `service_charges`, `service_completed`,
`task_added`, `task_started`, `task_done`, `task_comment`, `task_payment_due`.

### Placeholders (15 Dec 2026)

Every booking and task push fills these `{placeholders}` in its template's
subject and message (`PushTemplateText.fill`, names case-insensitive), with
the same names and values whichever app sends it (customer
`OnDemandNotifier.valuesFor`, provider `BookingNotifier.valuesOf`, worker
`JobActions.pushValues`):

| Placeholder | Value |
|---|---|
| `{serviceName}` | the booked service's title (`order.provider.title`) |
| `{customerName}` | the customer's name (`order.author`) |
| `{providerName}` | the provider's name (`order.provider.authorName`) |
| `{bookingId}` | the booking number the three apps show after "#" (Booking ID, My bookings): the last 8 characters of the booking id (23 Dec 2026; builds of 15-22 Dec: the whole id) |
| `{orderId}` | the whole booking id (`provider_orders` document id) |
| `{taskTitle}` | the task's title (task events only) |
| `{taskPrice}` | the task's price in the booking's money, written as the sending app shows money, e.g. `12000 FCFA` (task_added, task_started, task_done, task_payment_due; builds from 23 Dec 2026) |

A value the booking does not have is replaced by nothing; a placeholder not in
this list (or not given for that event, e.g. `{taskPrice}` in task_comment)
stays as written. Builds before 15 Dec 2026 send the placeholders unfilled.

### Suggested templates and the rollout order

`.claude/seed_ondemand_templates.py` creates the missing ones (create-only:
an existing template is never changed; dry run unless `--apply`; `--emulator`
for the local emulator). The admin can reword them at any time.

It judges a template the way the apps do: they read the first template (by
document id) whose `type` is exactly the push's, and send nothing when it has
neither subject nor message. The script lists, for the admin to fix in Admin >
Dynamic Notifications, and does not create again: such a blank template;
several templates of one type (it names the one the apps use); and a type that
differs only by case or spaces (`Task_done`, `task_done `), which the apps
never read.

Builds before 15 Dec 2026 fill no placeholder: they send `{serviceName}` as
written. And older Customer and Worker builds keep sending the "setup
notification" stub for every template that does not exist. So, on live:

1. Now: the **plain** texts (the script's default): no placeholders, right on
   every build, and they end the stub push on phones not updated yet.
2. Once every phone has the new Customer, Provider and Worker apps:
   `--upgrade --apply` replaces each plain text that is still the script's own
   by its placeholder text (or the admin rewords them on the panel). Each
   write checks that the template has not changed since the script read it,
   so an edit the admin makes meanwhile is kept.

`--placeholders` creates the placeholder texts directly (new builds only).

| Template | To | Subject | Plain message | Message with placeholders |
|---|---|---|---|---|
| `booking_placed` | provider | New booking | You have a new booking. Open Bookings to accept or decline it. | {customerName} booked {serviceName}. Open Bookings to accept or decline it. |
| `service_cancelled` | provider, worker | Booking cancelled | The customer cancelled a booking. | {customerName} cancelled the {serviceName} booking. |
| `booking_paid` | provider, worker | Payment received | The customer made a payment on a booking. | {customerName} made a payment on the {serviceName} booking. |
| `extra_charges_paid` | provider, worker | Extra charges paid | The customer paid the extra charges of a booking. | {customerName} paid the extra charges of the {serviceName} booking. |
| `provider_accepted` | customer | Booking accepted | Your booking was accepted. | {providerName} accepted your {serviceName} booking. |
| `provider_rejected` | customer | Booking declined | Your booking was declined. | {providerName} declined your {serviceName} booking. |
| `provider_rejected_worker` | worker | Job cancelled | The provider cancelled a job assigned to you. | {providerName} cancelled the {serviceName} job for {customerName}. |
| `provider_self_assigned` | customer | Your provider is on it | Your provider will carry out your booking. | {providerName} will carry out your {serviceName} booking. |
| `worker_assigned` | worker | New job | You were assigned a new job. | {providerName} assigned you the {serviceName} job for {customerName}. |
| `worker_assigned_customer` | customer | Worker assigned | A worker was assigned to your booking. | A worker was assigned to your {serviceName} booking. |
| `worker_changed_customer` | customer | Worker changed | Another worker will carry out your booking. | Another worker will carry out your {serviceName} booking. |
| `worker_unassigned` | worker | Job removed | You were removed from a job. | {providerName} removed you from the {serviceName} job for {customerName}. |
| `service_intransit` | customer | Service started | Your booking has started. | Your {serviceName} booking has started. |
| `stop_time` | customer | Time stopped | The time of your booking was stopped. | The time of your {serviceName} booking was stopped. |
| `service_charges` | customer | Extra charges added | Extra charges were added to your booking. Please check and pay them. | Extra charges were added to your {serviceName} booking. Please check and pay them. |
| `service_completed` | customer | Service completed | Your booking is completed. | Your {serviceName} booking is completed. |
| `task_added` | customer, worker | New task | A task was added to a booking. | New task: {taskTitle} – booking #{bookingId} |
| `task_started` | customer, provider | Task started | A task of a booking has started. | Task started: {taskTitle} – booking #{bookingId} |
| `task_done` | customer, provider | Task completed | A task of a booking is done. | Task completed: {taskTitle} – booking #{bookingId} ({taskPrice}) |
| `task_comment` | customer, provider, worker | New comment on a task | There is a new comment on a task of a booking. | New comment on the task {taskTitle} – booking #{bookingId} |
| `task_payment_due` | customer | Task to pay | A task of your booking is done. Please pay for it. | Task to pay: {taskTitle} – booking #{bookingId} ({taskPrice}) |

French and English texts for the five task templates, and how to have both
with one template per type: `.qa/specs/APP-SPEC-F71-ANSWERS.md` (client point
71, 23 Dec 2026). The apps pick a template by `type` only, never by language.

`booking_paid` is also sent when the customer pays some of the tasks of a task
job (`OnDemandPaymentController._tasksPlan`): never word it "the booking is
paid".

The stub entries older Worker builds wrote in customers' Notification Centers
(`users/{uid}/notifications`, `source` `worker`, title "setup notification" or
"configurer les notifications") stay there: nothing removes them.

## Events

| # | Who acts | Action | event | Notify | Template |
|---|---|---|---|---|---|
| 1 | Customer | books (every booking path, incl. after payment) | `booking_placed` | Provider | `booking_placed` |
| 2 | Customer | cancels the booking | `booking_cancelled_by_customer` | Provider (and Worker if one is assigned) | `service_cancelled` |
| 3 | Provider | accepts | `provider_accepted` | Customer | `provider_accepted` |
| 4 | Provider | rejects / cancels | `provider_rejected` | Customer (and Worker if one was assigned) | Customer `provider_rejected`; Worker `provider_rejected_worker` |
| 5 | Provider | assigns a worker | `worker_assigned` | Worker | `worker_assigned` |
| 6 | Provider | assigns / changes the worker | `worker_assigned_customer` | Customer | `worker_assigned_customer` (booking had no worker) / `worker_changed_customer` (it had one) |
| 7 | Provider | removes a worker from the booking (reassign) | `worker_unassigned` | the previous Worker | `worker_unassigned` |
| 8 | Provider or Worker | starts the service | `service_intransit` | Customer | `service_intransit` |
| 9 | Provider or Worker | stops the time (hourly) | `stop_time` | Customer | `stop_time` |
| 10 | Provider or Worker | adds extra charges | `service_charges` | Customer | `service_charges` |
| 11 | Provider or Worker | completes | `service_completed` | Customer | `service_completed` |
| 12 | Worker | accepts the assigned job (the Worker app has NO such action today) | `worker_accepted` | Customer and Provider | none (not sent) |
| 13 | Worker | rejects / declines the assigned job (no such action today) | `worker_rejected` | Customer and Provider | none (not sent) |
| 14a | Provider | "Assign to myself" (Accepted → Assigned, no worker) | `provider_self_assigned` | Customer | `provider_self_assigned` |
| 14b | Customer | pays an hourly booking ("Pay Now", booking already exists) | `booking_paid` | Provider (and Worker if assigned) | `booking_paid` |
| 14c | Customer | pays extra charges | `extra_charges_paid` | Provider (and Worker if assigned) | `extra_charges_paid` |
| 14 | any | any other status change found in the code | an event code named after it | the other parties | its template (none: not sent; never app text) |
| 15 | Provider | adds a task to a job (client point 88) | `task_added` | Customer, and the task's worker (the booking's when it names none) | `task_added` |
| 15b | Provider or Worker | starts a task (in progress; client point 71) | `task_started` | Customer, and the Provider when the Worker starts it | `task_started` |
| 16 | Provider or Worker | marks a task done | `task_done` | Customer, and the Provider when the Worker marks it | `task_done` |
| 17 | Customer, Provider or Worker | comments on a task | `task_comment` | the other parties of the task: Customer, Provider, the task's worker (a worker writing on another worker's task tells that worker too) | `task_comment` |
| 18 | Provider or Worker | marks done a task not yet paid, on a job paid task by task | `task_payment_due` | Customer | `task_payment_due` |

Rules: one push per recipient per action (a screen and a list that both offer
the action must not both send); a failed push never blocks or undoes the
action; the action's Firestore write happens first, the push after.

## Tap behaviour

| App | Opens |
|---|---|
| Customer | the on-demand booking details screen for `orderId` |
| Provider | the booking details screen for `orderId` |
| Worker | the job details screen for `orderId` (or the job list if it was unassigned) |

Works from foreground (local notification tap), background
(`onMessageOpenedApp`) and terminated (`getInitialMessage`, opened after the
app's start-up navigation); a missing/invalid `orderId` opens the bookings
list and never crashes.

A task push (`event` task_added, task_started, task_done, task_comment or
task_payment_due) opens the same screen scrolled to its Tasks section (client
point 71). In the Worker app it opens the job also for a worker who does one
of its tasks without being the job's worker (not the job list).

## Notes (3 Oct 2026, implementation)

- Provider declining a booking also tells an assigned worker, with the
  `provider_rejected_worker` template (`provider_rejected` is worded for the
  customer); the `event` stays `provider_rejected`. Reassignment pushes also
  carry `previousWorkerId`.
- A push that arrives without a title/body is displayed as each app always
  did (the worker shows nothing for a data-only push); no app text is
  substituted.
- Provider sends go through `spideli_provider/lib/services/booking_notifier.dart`
  (one call per action, 30 s de-duplication); customer through
  `customer/lib/service/on_demand_notifier.dart`; worker through
  `spideli_worker/lib/ui/booking_list/job_actions.dart` `JobActions.notifyCustomer`.
- Task pushes (2 Nov 2026) are not de-duplicated, so two comments in a row are
  two pushes. Their templates are the panel's to add: until then nothing is
  sent (true in every app since 15 Dec 2026; the worker sent the stub before).
- Fixed: the customer's cancel flow used to send the `booking_placed`
  template ("New Booking Received") to the provider.
- 23 Dec 2026 (client point 71, `.qa/specs/APP-SPEC-F71-TASK-NOTIFICATIONS.md`):
  `task_started` added (Provider `TaskDetailScreen._start`, Worker
  `TaskDetailScreen._start`, after the write, like `task_done`);
  `{bookingId}` is now the short number the apps show and `{taskPrice}` was
  added; task pushes open the Tasks section.
