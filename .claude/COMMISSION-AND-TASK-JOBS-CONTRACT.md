# Admin Product & Service Commission, and task jobs

Client points 87 and 88, built to the web team's final specs of 3 Nov 2026 (all the
client's answers in, live in the web panels). Each rule lives in one pure file,
mirrored between apps and kept identical by
`customer/test/product_service_commission_test.dart` ("the mirrored copies").

| Rule file | Apps |
|---|---|
| `product_service_commission.dart` | customer, vendor, driver (`lib/services`), spideli_provider, spideli_worker |
| `task_job_rules.dart` | customer, spideli_provider, spideli_worker |

## The commission (point 87)

A second admin commission, paid by the store or provider out of their earnings.
The customer's price never changes. `adminCommission` keeps meaning the current
one, which stores' customers pay in the price and providers pay from their wallet.

- Set on `sections`, `vendors` and `users` as `productServiceCommission`
  `{ enable, type, commission }`; off is `{ enable: false, type: null, commission: 0 }`.
  Master switch: `settings/AdminProductServiceCommission { isEnabled }`; missing or
  not true means none. The store's or provider's own setting wins over the section's.
- **Placing records the rule only:** `productServiceCommissionType`
  (`percentage`, `fixed` or null) and `productServiceCommissionValue` (0 when none),
  from the Customer app and the website. Never the amount.
- **Crediting takes the amount**, in the credit's own transaction, and writes it on
  the order as `productServiceCommission`:
  - percentage of the base; fixed x each item ordered (the sum of
    `products[].quantity`, a booking's `quantity`, 1 for an hourly booking);
    rounded to cents, never more than the base;
  - above 0 on the order already: a panel took it, nothing happens;
  - an order that records no rule is not charged, whatever is set now.
- The base is what the store or provider earns on the items: on a store order
  `subTotal / (1 + adminCommission%) - discounts`, on a booking
  `price x quantity - discount`, on an hourly booking the total at the credit less
  the discount. No tax, delivery, tip, packaging, platform fee or extra charges.
- It moves with `wallet/pscommission_{orderId}` (`transactionUser` `vendor` or
  `provider`, `payment_method` `Wallet`, `isTopUp: false`). A store refund reverses
  the net credit, so it goes back too.

A customer who cancels a booking after Accept is refunded by their own app, which
may not write the provider's balance (`walletSameOrPayer` in the rules). The
Provider app takes the credit back and returns both commissions when the provider
opens the app or their wallet, once (`ProviderCreditReversal`, marker
`providerCreditReversed`). Only cancellations by the customer from 3 Nov 2026 on.

Crediting code: Store `FireStoreUtils.restaurantVendorWalletSet`, Driver
`VendorWalletService.creditStoreForCompletedOrder`, Provider and Worker
`FireStoreUtils.providerWalletSet` and `creditCompletedBooking`.

## Task jobs (point 88)

`providers_services/{id}.tasksEnabled` is the provider's choice per service
("Use tasks for this service"). A booking of such a service gets `hasTasks: true`
when placed, or at the provider's first task write; it shows the tasks either way.
Tasks are `provider_orders/{id}/tasks/{taskId}`, comments `.../comments/{commentId}`,
files in Storage under `images/tasks/{bookingId}/{taskId}/`. A booking without
`hasTasks` of a service without `tasksEnabled` is ordinary, read as before.

- Tasks change in Order Placed, Accepted, Assigned and Ongoing; after that they are
  read only. Every task write moves `tasksTotal`, `tasksDone` and `tasksCount` in
  the same transaction (`TaskJob.fieldsAfterWrite`).
- **The tasks' total is added to the service's price.** The service is paid as it
  always is: at booking, or with Pay Now for an hourly service (its clock stays).
  The tasks are paid apart, at their price, with no tax.
- `taskPayment` is the provider's choice, locked once a task is paid. `per_task`:
  every task done and unpaid, at any time. `end` or missing: every unpaid task once
  all are done. Only while Accepted, Assigned or Ongoing (`TaskJob.payable`).
- A payment marks each task `paid`, `paidAt` and moves `tasksPaid` by their price in
  one transaction, with the wallet debit and its row (note `Booking tasks debited`)
  for a wallet payment. A task already paid is skipped; the amount is read again
  when the payment starts.
- No completion while `tasksTotal - tasksPaid > 0` (`TaskJob.completionProblem`), in
  the Provider and Worker apps as in the panels.
- A task has its own `workerId`, chosen from all the provider's workers. A worker
  sees a job when they are the booking's worker or the worker of any of its tasks
  (`TaskJobService.taskJobsOf`), and marks and adds files only to their own task
  (`TaskJob.isWorkersTask`; a task naming none is the booking's worker's).
- The side that completes the booking credits the tasks with the booking's
  completion credit (`TaskSettlement`, `_creditTasks`, once, marker `tasksCredited`,
  row note `Booking tasks`).

Decisions of ours where the spec is silent, passed on to the web team:

- Tasks carry no current admin commission, as extra charges do not.
- A percentage commission is taken on the tasks' price at that credit, added to
  `productServiceCommission`, with its row `wallet/pscommission_tasks_{bookingId}`.
  A fixed commission is for each service: tasks add nothing.
- A task also records `paidMethod`, so a task paid in cash stays out of the
  provider's credit and of a cancel's refund, though the commission is still on it.

Who may do what is in `firestore.rules.draft`; tests in
`finance/rules-test/test/task_jobs.test.js`. Pushes:
`.claude/ONDEMAND-NOTIFICATIONS.md` rows 15-18. Live Firestore rules must let the
provider's workers read a job's tasks before the Worker app can list a job where
they do one task only.
