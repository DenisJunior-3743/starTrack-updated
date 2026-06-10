# MUST StarTrack — Student Journey Flowchart Report

> **Figure Reference:** `MUST_StarTrack_StudentFlow`

---

## 1. Overview

This flowchart documents the end-to-end journey of a **Student** user within MUST StarTrack. Students are the primary users of the platform. They use it to discover academic content, publish their own projects, collaborate with peers, apply for research or project opportunities posted by lecturers, and communicate via direct and group messaging. The diagram captures every major decision point a student encounters from app launch through to cloud synchronisation.

---

## 2. Step-by-Step Flow Description

### Step 1 — Start MUST StarTrack App
The student launches the application. During startup, Flutter bindings are initialised, Firebase is configured, and the `InjectionContainer` registers all services and DAOs. The `AuthCubit` then performs an authentication status check against the cached Firebase session token.

### Step 2 — Authentication Check *(branch)*

| Path | Behaviour |
|---|---|
| **Signed in (Yes)** | The `AuthCubit` emits an authenticated state with the `Student` role. GoRouter's redirect callback reads this state and routes the student directly to the role-aware home feed. |
| **Not signed in (No)** | The student is routed to the splash/guest screen and may choose to continue as a guest (limited read-only access to the discover feed) or navigate to the login or registration screen. |

### Step 3 — Browse Feed and Discover
Once on the home feed, the student sees a personalised list of posts ranked by the Recommendation Service. The feed supports filters (faculty, category, recency, groups-only, saved-only, following-only) and cursor-based pagination (40 items per page). All feed data is loaded from the local SQLite cache for instant display; the Sync Service hydrates fresh content from Firestore in the background and the `FeedCubit` re-emits state when new data arrives.

### Step 4 — Publish Project or Opportunity *(branch)*

| Path | Behaviour |
|---|---|
| **Yes** | The student opens the post creation screen, fills in the details (title, description, tags, media, faculty, category), and submits. The post is **saved immediately to SQLite** via `PostDao`, a sync job is **enqueued in the sync_queue** table, and the UI confirms success instantly. The Sync Service pushes the post to Firestore when connectivity is available. |
| **No** | The student continues browsing the feed without creating a post. |

### Step 5 — Find Collaboration *(branch)*

| Path | Behaviour |
|---|---|
| **Yes** | The student uses the peer discovery feature to search for collaborators by skill keywords, faculty, or course. A collaboration request is sent (stored locally and queued for sync). The student may also create a new group or join an existing one, with group membership persisted locally and synced to Firestore. |
| **No** | The student skips collaboration and moves on to exploring available opportunities. |

### Step 6 — Apply for Opportunity *(branch)*

| Path | Behaviour |
|---|---|
| **Yes** | The student opens the opportunity detail page (loaded from local cache or fetched from Firestore). They review the requirements and submit an application. The application record is saved to SQLite immediately and a sync job is queued to deliver the application to the lecturer's applicant list in Firestore. |
| **No** | The student skips the opportunities section and proceeds to messaging. |

### Step 7 — Send and Receive Messages
The student interacts with the messaging feature for direct messages and group chats. All messages are written to the local SQLite `messages` table first and a sync job is queued. Message status (sent, delivered, read) is tracked locally. Media attachments (images, voice messages) are uploaded to Cloudinary and the resulting CDN URL is stored in the message record.

### Step 8 — View Notifications
The student checks the notifications screen. Notification records are loaded from the local SQLite `notifications` table for instant display. Push notifications delivered via Firebase Cloud Messaging while the app was in the background are also surfaced here, having been written to SQLite by the background message handler.

### Step 9 — Network Sync *(branch)*

| Path | Behaviour |
|---|---|
| **Network available (Yes)** | The Sync Service processes the pending `sync_queue` table in FIFO order — pushing posts, messages, applications, group memberships, and other operations to Firestore. It also pulls the latest remote changes (new messages, notifications, feed updates) and merges them into the local SQLite cache. The relevant Cubits re-emit state so the UI reflects the latest data. |
| **Network not available (No)** | The student continues using the app entirely from the local SQLite cache. All actions taken remain queued and will be processed automatically the next time connectivity is restored — no manual retry is required. |

---

## 3. Key Decision Points Summary

| # | Decision | Yes Path | No Path |
|---|---|---|---|
| 1 | Signed in? | Load role-aware home feed | Continue as guest or go to login/register |
| 2 | Wants to publish project/opportunity? | Create post, save locally, queue sync | Continue browsing feed |
| 3 | Wants collaboration? | Search peers, send request, create/join group | Skip to opportunities |
| 4 | Wants opportunity? | Open detail, apply | Skip to messaging |
| 5 | Network available? | Sync queue to Firestore, pull updates | Continue offline with local cache |

---

## 4. Role-Specific Permissions

The Student journey is governed by RBAC enforced at the GoRouter level. The following routes are accessible to the `Student` role:

| Route | Description |
|---|---|
| `/student/home` | Role-aware personalised feed |
| `/student/discover` | Peer and opportunity discovery |
| `/student/peers` | Collaborator search and requests |
| `/student/groups` | Group creation and membership |
| `/student/inbox` | Notifications inbox |
| `/student/messages` | Direct and group messaging |
| `/student/projects` | Project and opportunity listings |
| `/guest/discover` | Read-only guest discover (unauthenticated) |

Lecturer, Admin, and Super Admin routes are blocked. Any navigation attempt to a restricted route triggers an automatic redirect via GoRouter's `redirect` callback reading `AuthCubit` state.

---

## 5. Offline Behaviour

MUST StarTrack is designed to be fully functional offline for the Student role:

| Action | Offline Behaviour |
|---|---|
| Browse feed | Served instantly from local SQLite cache |
| Create post | Saved locally; sync queued for when online |
| Search peers | Runs against local SQLite data |
| Send collaboration request | Saved locally; sync queued |
| Apply for opportunity | Saved locally; sync queued |
| Send message | Saved locally; sync queued |
| View notifications | Served from local SQLite cache |
| Receive new content | Not possible; requires sync when online |

The only feature that requires connectivity is receiving new content from Firestore (e.g., new posts from other users, replies to messages). All outgoing operations are queued and delivered automatically when connectivity is restored.

---

## 6. Relationship to Other Diagrams

| Diagram | Relationship |
|---|---|
| `MUST_StarTrack_Architecture` | The Student flow exercises all four architectural layers: Client (Cubit/UI/Router), Application Services (Feed, Messaging, Sync), Data Layer (SQLite/DAOs/Queue), and Cloud Services (Firestore, FCM, Storage, Cloudinary) |
| `MUST_StarTrack_Sequence_PostSync` | Steps 4 and 9 (create post → sync to Firestore) are detailed in the sequence diagram |
| `MUST_StarTrack_LecturerFlow` | The student's application (Step 6) feeds directly into the Lecturer's applicant list and ranking flow |
| `MUST_StarTrack_UseCase` | All student actions in this flow correspond to use cases in the Student actor column of the use case diagram |
| `MUST_StarTrack_Activity_LocalFirst` | The save-locally → enqueue → push-when-online pattern used in steps 4, 5, 6, and 7 is detailed in the activity diagram |

---

*End of Student Journey Report — MUST StarTrack*
