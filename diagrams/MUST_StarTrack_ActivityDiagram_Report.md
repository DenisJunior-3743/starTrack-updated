# MUST StarTrack — Activity Diagram Report: Local-First Processing Lifecycle

> **Figure Reference:** `MUST_StarTrack_Activity_LocalFirst`

---

## 1. Overview

This activity diagram illustrates the **Local-First Processing Lifecycle** — the fundamental pattern that governs how every user action in MUST StarTrack is handled from the moment a user interacts with the interface through to the final synchronisation with cloud services. The diagram is structured as a swimlane chart, with each lane representing a distinct system participant. This pattern applies uniformly across all write operations in the system: creating posts, sending messages, submitting applications, updating profiles, rating students, and more.

The four swimlane participants are:

| Swimlane | Role |
|---|---|
| **User** | Initiates the action and receives immediate feedback |
| **App UI / Cubit** | Validates input, manages state, and emits UI updates |
| **Local Data Layer** | Persists data to SQLite and enqueues the sync job |
| **Sync Engine** | Processes the sync queue and communicates with cloud services |

---

## 2. Activity Flow Description

### Phase 1 — User Action Initiation
**Swimlane: User**

The lifecycle begins when the user performs any write action within the app — this includes creating or liking a post, sending a message, submitting a collaboration request, applying for an opportunity, rating a student, or updating a profile. The user triggers this by interacting with the UI (tapping a button, submitting a form, etc.).

---

### Phase 2 — Input Validation
**Swimlane: App UI / Cubit**

Before any data is written, the active Cubit validates the input and checks permissions:

- **Input validation** — required fields are present, character limits respected, file sizes within bounds
- **Permission check** — the user's current role (Student, Lecturer, Admin) is confirmed to be authorised for the requested operation via the RBAC rules cached in `AuthCubit`

If validation fails, the Cubit emits an error state and the action is not written to the database. If validation passes, execution continues to the Local Data Layer.

---

### Phase 3 — Local Persistence
**Swimlane: Local Data Layer**

This is the most critical phase of the local-first pattern. Two operations are performed atomically:

1. **Persist to SQLite via DAO** — The action's data is written immediately to the relevant table in the local SQLite database through the appropriate Data Access Object (e.g., `PostDao`, `MessageDao`, `ApplicationDao`). The record is assigned a UUID primary key and a `sync_status` of `pending`.

2. **Create sync_queue record** — A corresponding entry is inserted into the `sync_queue` table. This record contains the operation type (create, update, delete), the target Firestore collection, the serialised payload, a retry count initialised to zero, and the scheduled retry time.

These two writes happen before any network call is attempted. This guarantees the data is safe on the device regardless of what happens next.

---

### Phase 4 — Immediate User Feedback
**Swimlane: User**

As soon as the SQLite write completes, the Cubit emits a success state and the UI updates immediately. From the user's perspective, the action has succeeded — they see their new post in the feed, their message in the chat thread, or their application in the list. **There is no loading spinner, no waiting for a network round trip.** This is the defining user experience benefit of the local-first pattern.

---

### Phase 5 — Sync Queue Processing
**Swimlane: Sync Engine**

The Sync Engine runs as a background service (`SyncService`) and monitors both connectivity state and the sync queue continuously.

#### Decision: Connected and Authenticated?

| Condition | Path |
|---|---|
| **Yes** — device has an active internet connection and a valid Firebase Auth session token | The Sync Engine picks queued jobs in FIFO order and begins processing |
| **No** — device is offline or the session has expired | The Sync Engine enters a waiting state, listening for a connectivity change or a new authentication event. All queued data remains safely in SQLite until the condition is met. |

#### When Connected — Push to Cloud

For each queued job, the Sync Engine serialises the payload and pushes it to the appropriate Firebase service (Firestore for data records, Firebase Storage for media files, Firebase Auth for token-dependent operations).

#### Decision: Push Successful?

| Condition | Path |
|---|---|
| **Yes** — the Firestore write or Storage upload is acknowledged | The Sync Engine updates the original SQLite record's `sync_status` from `pending` to `synced`. The job is removed from the sync queue. |
| **No** — the push fails (network drop, Firestore rule rejection, timeout) | The Sync Engine increments the retry count on the sync queue record and schedules the next retry using **exponential backoff**: 30 seconds → 2 minutes → 10 minutes → 1 hour → 6 hours. After the maximum retry attempts, the record is marked as `dead_letter` for manual review. |

---

### Phase 6 — Pull Remote Changes
**Swimlane: Sync Engine**

After processing the outbound queue, the Sync Engine pulls the latest remote changes from Firestore. This covers:

- New posts and feed updates from other users
- New incoming messages
- Notification payloads
- Updated applicant statuses (for lecturers)
- Profile changes from other users in shared groups

The pull operation uses a combination of real-time Firestore snapshot listeners (for high-priority streams like messages and notifications) and one-time fetch calls (for bulk hydration of feed and profile data).

---

### Phase 7 — Merge and Refresh Local Cache
**Swimlane: Local Data Layer**

The remotely fetched data is merged into the local SQLite database. Conflict resolution uses a **last-write-wins** strategy based on Firestore server timestamps — if the remote record has a newer timestamp than the local copy, the local copy is overwritten. Records that exist locally but not remotely are flagged for review rather than deleted, to prevent accidental data loss from sync timing issues.

---

### Phase 8 — Emit Updated State
**Swimlane: App UI / Cubit**

Once the local cache is refreshed, the relevant Cubits re-emit updated state objects. Screens that are currently mounted and listening to those Cubits rebuild automatically with the latest data. Screens that are not mounted will load fresh data when next opened, as they always read from SQLite on initialisation.

---

## 3. Decision Points Summary

| Decision | Yes Path | No Path |
|---|---|---|
| Connected and authenticated? | Pick queued jobs and push to Firestore | Wait for connectivity / auth change event |
| Push successful? | Mark sync status as synced, remove from queue | Increment retry count, schedule backoff retry |

---

## 4. Retry and Backoff Strategy

Failed sync operations are not discarded. The Sync Engine uses a structured retry schedule to maximise eventual delivery:

| Attempt | Wait Before Retry |
|---|---|
| 1st retry | 30 seconds |
| 2nd retry | 2 minutes |
| 3rd retry | 10 minutes |
| 4th retry | 1 hour |
| 5th retry | 6 hours |
| Beyond 5th | Marked as `dead_letter` |

Dead-letter records are visible in the Admin sync monitor panel, where an administrator can inspect and manually re-trigger failed operations if needed.

---

## 5. Why Local-First?

| Concern | Traditional Cloud-First | MUST StarTrack Local-First |
|---|---|---|
| Offline capability | App unusable without connectivity | Fully functional; all writes queued |
| Perceived speed | User waits for server round trip | Instant feedback on every action |
| Data safety | Data lost if network drops mid-write | Data persisted locally before any network call |
| Sync reliability | N/A — writes are synchronous | Exponential backoff with dead-letter audit |
| User experience | Loading spinners on every write | No spinners; smooth and responsive |

---

## 6. Relationship to Other Diagrams

| Diagram | Relationship |
|---|---|
| `MUST_StarTrack_Architecture` | The swimlane participants map directly to the Architecture layers: User = Client Layer, App UI/Cubit = Client Layer, Local Data Layer = Data Layer, Sync Engine = Application Services (Sync Service) + Cloud Services |
| `MUST_StarTrack_Sequence_PostSync` | The sequence diagram shows this same lifecycle for the specific case of creating a post, with timestamped message exchanges between components |
| `MUST_StarTrack_StudentFlow` | Steps 4, 5, 6, and 7 of the Student flow (post, collaborate, apply, message) all trigger this local-first lifecycle |
| `MUST_StarTrack_LecturerFlow` | Steps 3, 7, and 9 of the Lecturer flow (create opportunity, shortlist, rate) all trigger this lifecycle |

---

*End of Activity Diagram Report — MUST StarTrack*
