# Worker document verification: contract (Worker app, Provider app, admin panel)

What the Worker app (`spideli_worker/`) and the Provider app (`spideli_provider/`)
read and write for a worker's documents, and what the admin panel must do to stay
consistent with them.

The status rule lives in ONE pure file, identical in both apps (a unit test in each
app compares the two copies):

- `spideli_worker/lib/model/worker_verification_status.dart`
- `spideli_provider/lib/model/worker_verification_status.dart`

## 1. Collections

| Path | Holds | Written by |
|---|---|---|
| `documents/{typeId}` | the document types the admin configured | admin panel only |
| `settings/document_verification_settings.isWorkerVerification` | `true` = workers must be verified to get jobs | admin panel only |
| `documents_verify/{workerUid}` | the worker's uploaded documents (one record per worker) | Worker app (submit), Provider app (review), admin panel (review) |
| `providers_workers/{workerUid}.isDocumentVerify` | the synced "verified" flag | Provider app / admin panel (true or false), Worker app (false only) |
| Storage `workerDocument/{workerUid}/{millis}_{name}` | the image files | Worker app |

### 1.1 Required document types

A document is REQUIRED for workers when its `documents/{typeId}` row has
`type == "worker"` AND `enable == true`. Both apps query exactly that and check both
fields again on every row (a `driver`, `owner`, `vendor` or `provider` type never
becomes a worker document). An upload is matched to its type by
`documents_verify.documents[].documentId == documents/{typeId}` (the Firestore
document id). A type disabled later stops counting: its upload is kept but ignored.

Type fields read: `title`, `frontSide`, `backSide`, `expireAt` (bool: the document
has an expiry date), `enable`, `type`.

### 1.2 Record shape: `documents_verify/{workerUid}`

```json
{
  "id": "<workerUid>",
  "type": "worker",
  "documents": [
    {
      "documentId": "<documents/{typeId}>",
      "frontImage": "<Storage download URL, stored as returned>",
      "backImage": "<Storage download URL or ''>",
      "status": "uploaded | approved | rejected | expired",
      "expireAt": "<Timestamp, only when the type has expireAt == true>",
      "submittedAt": "<Timestamp of the (re)submission>",
      "rejectReason": "<text, only when status == rejected>",
      "reviewedAt": "<Timestamp>",
      "reviewedBy": "<uid of the reviewer>",
      "reviewedByRole": "provider | admin"
    }
  ]
}
```

- `type` is ALWAYS `"worker"`. The same `documents_verify` collection holds driver,
  owner, vendor and provider records; they are never mixed:
  - a record whose `type` is anything other than `"worker"` (or empty, for legacy
    records written before the type was stored) is never read as a worker's
    uploads, never counted for the jobs gate or the assignment filter, and never
    written by either app (the Worker app refuses the upload, the Provider app
    refuses the review);
  - both apps write `type: "worker"` with every write.
- One entry per `documentId` (the first entry of an id wins when reading; a submission
  replaces the entry in place and drops duplicates).
- Unknown keys in an entry (`number`, panel fields) are preserved by both apps.
- Reason keys read (first non-empty wins): `rejectReason`, `rejectionReason`,
  `rejectedReason`, `rejected_reason`, `reason`. The apps write `rejectReason`.
- Older keys still read: `expiryDate` (= `expireAt`), `uploadedAt` (= `submittedAt`).
- Image URLs are displayed exactly as stored (already percent-encoded; never
  re-encoded).

## 2. Statuses

### 2.1 One document

From its entry (`WorkerVerificationStatusRules.documentState`), in this order:

1. `status == "rejected"` → **Rejected** (even without a file)
2. no `frontImage` and no `backImage` (or no entry) → **Not submitted**
3. `status == "expired"`, or `expireAt` in the past (approved or not) → **Expired**
4. `status == "approved"` or `"verified"` → **Approved**
5. anything else sent (`uploaded`, `pending`, none) → **Pending review**

### 2.2 Overall status of a worker

Computed ONLY from the current statuses of ALL REQUIRED documents
(`WorkerVerificationStatusRules.overall`); used by every screen, the Worker app's jobs
gate and the Provider app's assignment filter:

| Overall | Rule |
|---|---|
| **Action required** (shown as "Action required") | any required document Rejected or Expired. Never Verified then, whatever `isDocumentVerify` says. |
| **Verified** | every required document uploaded AND Approved |
| **Not submitted** | no required document uploaded |
| **Pending** | otherwise: some required documents not uploaded yet, or uploaded / resubmitted and not reviewed yet |

`providers_workers.isDocumentVerify` is NOT enough to be Verified: flag `true` with a
required document Pending, Not submitted, Rejected or Expired is NOT Verified (UI and
jobs gate). The flag counts only:

- when the platform switched verification off
  (`isWorkerVerification != true` and the setting was read): flag `true` and nothing
  Rejected / Expired → Verified (display only; the gate is open anyway);
- when the admin configured no required worker type at all: flag `true` → Verified,
  otherwise Not submitted.

### 2.3 Jobs gate (Worker app) and assignment filter (Provider app)

`WorkerVerificationStatusRules.canReceiveJobs`:

- verification off → always;
- the setting not read yet → treated as ON;
- required types read and there are none → open (nothing can be uploaded);
- required types could not be read → closed;
- otherwise → only when the overall status is **Verified**.

The Worker app hides active jobs, blocks starting a job and going online.

Provider app, "Assign worker" (the ONLY path that writes `provider_orders.workerId`;
used for the first assignment and for reassignment, from the booking list and from
booking details; there is no auto-assign; "Assign to Myself" assigns the provider,
not a worker):

- the list shows every online worker of the provider; a worker who is not eligible is
  greyed out with the reason ("Documents missing", "Pending review", "Documents
  rejected", "Documents not checked") and cannot be selected;
- pressing Assign re-validates AT THAT MOMENT, in one Firestore transaction
  (`WorkerVerificationService.assignWorker`): it re-reads
  `providers_workers/{workerId}` (must be the provider's own worker),
  `settings/document_verification_settings` and the worker's LIVE
  `documents_verify/{workerId}` record, checks them against the required types read
  from the server just before (not a cached list), and writes the order
  (`workerId`, `status: "Order Assigned"`) in the same transaction only when the
  overall status is Verified (or verification is off / no required type). Otherwise
  nothing is written and the provider sees why (missing / pending review /
  rejected or expired / not checked). `isDocumentVerify` alone never allows it.
- The admin panel, if it assigns workers to bookings, must apply the same check.

## 3. Flag sync: `providers_workers/{workerUid}.isDocumentVerify`

Recalculated on every change, in the same Firestore transaction as the change:

| Change | Who | Documents write | Flag write |
|---|---|---|---|
| Worker submits a document for the first time | Worker app | entry added, `status: "uploaded"`, `submittedAt` | `false` when the worker is not Verified afterwards and the flag is not already `false` |
| Worker resubmits (after rejection / expiry, or any re-upload) | Worker app | entry replaced in place: `status: "uploaded"` (never auto-approved), `submittedAt` new, `rejectReason` and every other reason key, `reviewedAt`, `reviewedBy`, `reviewedByRole` and the old `expireAt` removed | as above: lowered to `false` (the worker may LOWER, never RAISE, their own flag) |
| Provider approves one document | Provider app | entry `status: "approved"`, reasons removed, `reviewedAt/By/ByRole` | recalculated: `true` exactly when every required document is then approved, else `false`; written only when it changes |
| Provider rejects one document (reason mandatory) | Provider app | entry `status: "rejected"`, `rejectReason`, `reviewedAt/By/ByRole` | recalculated (a rejected required document → `false`) |
| Provider "Approve all uploaded" | Provider app | every REQUIRED entry that is Pending review → approved (rejected / expired / missing ones untouched) | recalculated (`true` only when nothing is missing) |
| Admin approves / rejects | admin panel | same entry fields (`reviewedByRole: "admin"`) | **must** recalculate the same way |

Provider guard: the review transaction re-reads `providers_workers/{workerUid}` and
refuses unless its `providerId` is the signed-in provider (only its own workers), and
refuses a `documents_verify` record of another type.

## 4. What the admin panel must do

1. Read worker records with `type == "worker"` only; write `type: "worker"`.
2. Approve: `status: "approved"`, remove every reason key, set `reviewedAt`,
   `reviewedBy`, `reviewedByRole: "admin"`.
3. Reject: `status: "rejected"`, `rejectReason` (mandatory), same review fields.
4. After every approve / reject, in the same transaction or batch, set
   `providers_workers/{workerUid}.isDocumentVerify` to the recalculated value (true
   exactly when every required, enabled `worker` type has an approved, unexpired,
   uploaded entry). Never set it `true` on its own: the apps ignore a `true` flag
   while a required document is not approved (when verification is on).
5. Show the overall status with the four values above (same rule, section 2.2).
6. When a document type is enabled / disabled, the overall status of every worker
   changes immediately in the apps (they listen live). The panel should recalculate
   the flag of the affected workers (or accept that the flag lags until the next
   review: the apps do not depend on it while verification is on).

## 5. Firestore rules (written in `firestore.rules.draft`, client point 111)

Tested on the emulator by `finance/rules-test/test/verified_badge_documents.test.js`
(see its README, "Verified badge (client point 111)", for the measured cost).

- `providers_workers/{uid}.isDocumentVerify` (the worker's green badge)
  - the worker (self) may only lower it (`workerSelfOk`, `notRaised`): the Worker
    app's submit writes `false` in the same transaction;
  - the worker's own provider (`worksForMe`: role `provider`, `providerId == uid`)
    sets it `true` or `false` (`workerProviderEditOk`): the Provider app's review
    transaction;
  - anyone else never changes it (`workerOtherEditOk`, `sameFlag`); the admin may.
  The rules do not recompute the flag from the documents: the apps ignore a `true`
  flag while a required document is not approved (section 2.2).
- `documents_verify/{id}` (every holder type: worker, driver, company owner, store
  owner, provider)
  - **get**: the holder (`id == uid`), the worker's provider (`providers_workers/{id}`
    exists and `worksForMe`) on a record of stored `type: "worker"`, the driver's
    fleet owner (caller `isFleetOwner()` and `users/{id}.ownerId == uid`) on a
    `type: "driver"` or untyped (legacy Driver app) record, the admin. A record not
    written yet reads as missing (404) for them. The type check is there because the
    link can be forged: a provider may create `providers_workers/{X}` for a driver,
    store owner or provider (no worker doc yet), a fleet owner `users/{X}` for a
    worker (no users doc); such a link then reads and reviews nothing (it can still
    create an empty record of its type for an account with no record yet).
  - **list** (queries): **admin only**. A list rule cannot read each result's
    `providers_workers` / `users` document, so a `where(FieldPath.documentId,
    whereIn: ...)` query by a provider is refused: **the Provider app must read its
    workers' records per document** (`get` / `snapshots` of
    `documents_verify/{workerId}`), never with `whereIn` queries.
  - **create / update by the holder** (`dvHolderWriteOk`): `id` is its own uid, at
    most **12** entries, and no self-approval: every entry whose status is not
    exactly `uploaded` or `rejected` (case-sensitive; `""`, `pending`, `approved`,
    `verified` and a missing status all count) must be the old record's entry at the
    same index with the same decision fields (`status`, `documentId`, `frontImage`,
    `number`, `expiryDate`, `expiry_date` unchanged; `backImage` / `expireAt` only
    added), or identical to an old entry anywhere. So a new record holds no approved
    entry, an uploaded / rejected entry turned `approved` (or `verified`, any case)
    is refused, and so is an approved entry whose images, `documentId`, `number` or
    expiry changed. Known residual: an approved entry without `backImage` /
    `expireAt` may gain one (the admin closes it by saving `expireAt` on such
    entries). Keeping the other entries as stored (the Worker app's `mergeUpload`,
    the Store app's `withEntry`) always passes.
  - **create / update by a reviewer** (`dvReviewOk`): the worker's provider for a
    `type: "worker"` record, the fleet owner for a `type: "driver"` record; the
    stored `type` must be the same (the fleet owner: also untyped), or no record
    yet, and only `id`, `type`, `documents` are written (the review transactions'
    `mergeFields`).
  - the admin writes any record; **delete**: the holder or the admin.
- Storage `workerDocument/{uid}/**`: write by `uid` only; read by the worker, the
  worker's provider and admins (storage rules, not in this draft).

## 6. Pushes (unchanged)

`worker_document_submitted` (to the provider), `worker_document_approved`,
`worker_documents_verified`, `worker_document_rejected` (to the worker): see
`.claude/PUSH-CHANNELS.md`.
