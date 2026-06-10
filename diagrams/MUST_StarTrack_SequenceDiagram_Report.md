# MUST StarTrack — Sequence Diagram Report
## Student Creates Project Post (Local-First + Sync)

**Diagram File:** `diagrams/sequence_post_sync.puml`
**Diagram Name:** `MUST_StarTrack_Sequence_PostSync`
**Date:** May 7, 2026
**Version:** 1.0

---

## 1. Overview

This sequence diagram illustrates the end-to-end message flow that occurs when a student creates or updates a project post in the MUST StarTrack application. It demonstrates the **local-first architecture** in action: the UI reflects success immediately after local persistence, decoupling user experience from network availability.

The diagram spans **8 participants** across the full application stack:

| Participant | Layer | Role |
|---|---|---|
| **Student** | Actor | Initiates the post creation |
| **Create Post Screen** | Client — Presentation | Flutter screen that captures form input |
| **FeedCubit** | Client — State Management | Orchestrates business logic for post operations |
| **PostDao** | Data — Local DB | SQLite data access object; persists post locally |
| **SyncQueueDao** | Data — Local DB | Manages the sync queue table for deferred operations |
| **SyncService** | App Services | Background worker that processes the sync queue |
| **Cloudinary** | Cloud | Media hosting service for images and videos |
| **Cloud Firestore** | Cloud | Cloud database that stores the canonical post document |

---

## 2. Step-by-Step Sequence

### Phase 1 — User Interaction (Immediate Path)

| Step | From | To | Message | Notes |
|---|---|---|---|---|
| 1 | Student | Create Post Screen | Fill post form and submit | Student completes form fields and taps submit |
| 2 | Create Post Screen | FeedCubit | `createOrUpdatePost(data)` | Screen delegates to the cubit; no business logic in the UI |
| 3 | FeedCubit | PostDao | `save post locally` | Post is written to the local SQLite database immediately |
| 4 | PostDao | FeedCubit | `local save success` | Confirmation that the local write succeeded |
| 5 | FeedCubit | SyncQueueDao | `enqueue sync job (post upsert)` | A pending sync entry is added to the `sync_queue` table |
| 6 | SyncQueueDao | FeedCubit | `queued` | Confirmation of queue entry creation |
| 7 | FeedCubit | Create Post Screen | `show success immediately` | Cubit emits a success state — the user does not wait for cloud sync |
| 8 | Create Post Screen | Student | `Post visible in feed` | The post appears in the local feed instantly |

> **Key Principle:** Steps 1–8 complete entirely offline. The student sees their post in the feed before any network call is made.

---

### Phase 2 — Background Sync (Conditional Path)

The SyncService runs as a background worker and processes the sync queue independently of the UI. The outcome depends on network and authentication state.

#### Branch A — Online and Authenticated

| Step | From | To | Message | Notes |
|---|---|---|---|---|
| 9 | SyncService | SyncQueueDao | `fetch pending jobs` | Polls the queue for jobs with status `pending` or `retry` |
| 10 | SyncQueueDao | SyncService | `return post job` | Returns the enqueued post upsert job |
| 11 | SyncService | Cloudinary | `upload media (if any)` | Only executed if the post contains image or video attachments |
| 12 | Cloudinary | SyncService | `media URLs` | Returns the permanent CDN URLs for the uploaded media files |
| 13 | SyncService | Cloud Firestore | `upsert post document` | Writes the full post document (with media URLs) to Firestore |
| 14 | Cloud Firestore | SyncService | `write success` | Firestore confirms the write |
| 15 | SyncService | SyncQueueDao | `mark job completed` | Queue entry status updated to `completed` |

#### Branch B — Offline or Unauthenticated

| Step | From | To | Message | Notes |
|---|---|---|---|---|
| 9 | SyncService | SyncQueueDao | `defer and retry later` | Queue entry is updated to schedule a retry with exponential backoff |

---

### Phase 3 — Status Update (Both Branches)

| Step | From | To | Message | Notes |
|---|---|---|---|---|
| Final | SyncService | PostDao | `update sync status` | Sets the `sync_status` column on the local post record (`synced` or `pending`) |
| Final | PostDao | SyncService | `updated` | Confirms the local record reflects the current sync state |

> This final step ensures the local database always reflects the true sync state, allowing the UI to show sync indicators if needed.

---

## 3. Decision Points

The diagram contains one `alt` block with two mutually exclusive branches:

| Branch | Condition | Outcome |
|---|---|---|
| **Online and authenticated** | Device has connectivity AND the user session is valid | Full sync executes — media upload, Firestore write, queue marked complete |
| **Offline or unauthenticated** | No connectivity OR session expired/missing | Job deferred; retry scheduled using exponential backoff |

---

## 4. Retry and Backoff Strategy

When Branch B is triggered, the SyncService defers the job according to the retry schedule used across all sync operations:

| Attempt | Delay Before Retry | Queue Status |
|---|---|---|
| 1st failure | 30 seconds | `retry` |
| 2nd failure | 2 minutes | `retry` |
| 3rd failure | 10 minutes | `retry` |
| 4th failure | 1 hour | `retry` |
| 5th failure | 6 hours | `retry` |
| 6th failure | — | `dead_letter` |

Jobs that reach `dead_letter` status are surfaced to the user for manual resolution or can be retried explicitly from a diagnostics screen.

---

## 5. Media Upload Handling

Media upload (Step 11) is **conditional** — it only occurs when the post payload contains file attachments. The upload flow integrates Cloudinary as the media CDN:

| Scenario | Behaviour |
|---|---|
| Post has no attachments | Steps 11–12 are skipped; Firestore upsert proceeds with text-only data |
| Post has images/video | Files are uploaded to Cloudinary first; returned URLs are embedded in the Firestore document |
| Cloudinary upload fails | Sync job is marked for retry; Firestore write does not proceed until media URLs are available |

This approach ensures that the Firestore document always holds permanent, accessible media URLs and never contains transient local file paths.

---

## 6. State Management Integration

The `FeedCubit` is the central orchestrator in the immediate path. Its responsibilities in this sequence are:

| Action | Cubit Behaviour |
|---|---|
| Receives `createOrUpdatePost(data)` | Dispatches save to `PostDao` |
| Receives local save success | Dispatches enqueue to `SyncQueueDao` |
| Receives queue confirmation | Emits `PostCreatedSuccess` state |
| (Later) Sync status changes | Emits `PostSyncStatusUpdated` state if observing the sync result |

The UI (`Create Post Screen`) renders based on Cubit state only — it has no direct dependency on `PostDao`, `SyncQueueDao`, or `SyncService`.

---

## 7. Why This Sequence Matters

| Concern | How This Sequence Addresses It |
|---|---|
| **Perceived performance** | User sees success in < 100ms (local write only); no spinner waiting for cloud |
| **Offline resilience** | Post is never lost; it is queued and will sync when connectivity returns |
| **Data consistency** | `sync_status` on the local record always reflects true cloud state |
| **Separation of concerns** | Cubit handles UI logic; SyncService handles cloud logic; PostDao handles persistence |
| **Media integrity** | Cloudinary URLs are resolved before Firestore write; no broken media references |
| **Scalability** | SyncService processes the queue independently; adding new job types does not affect UI flow |

---

## 8. Cross-Diagram References

| Diagram | Connection |
|---|---|
| **Architecture Diagram** | This sequence spans the Client Layer (Student → UI → FeedCubit), Data Layer (PostDao, SyncQueueDao), App Services Layer (SyncService), and Cloud Layer (Cloudinary, Firestore) |
| **Activity Diagram (Local-First Lifecycle)** | The activity diagram shows the same local-first pattern in swimlane form; this sequence provides the concrete message-level detail for the "Create Post" use case |
| **Student Flow Diagram** | The "Publish Project?" decision in the student flowchart leads to this sequence when the answer is Yes |
| **Use Case Diagram** | "Create Project Post" is one of the student use cases; this sequence is the realisation of that use case at the interaction level |

---

*Report generated for MUST StarTrack final project submission.*
