# MUST StarTrack — System Architecture Report

> **Figure Reference:** `MUST_StarTrack_Architecture`

---

## 1. System Architecture Overview

MUST StarTrack is a mobile-first academic social platform built with Flutter (Dart) targeting Android and iOS. The system is structured around a **local-first architecture**, meaning all user actions are persisted immediately to a local SQLite database before being asynchronously synchronised with cloud services. This design guarantees responsive user interfaces even under poor or intermittent network conditions — a critical requirement for the target university environment.

The high-level architecture is divided into four distinct layers:

| Layer | Responsibility |
|---|---|
| **Client Layer** | UI rendering, state management, navigation and RBAC |
| **Application Services** | All domain business logic and orchestration |
| **Data Layer** | Local SQLite persistence, DAOs, and sync queue |
| **Cloud Services** | External Firebase, Cloudinary, and OpenAI integrations |

Each layer has a clearly defined responsibility, and inter-layer communication follows strict directional boundaries to maintain separation of concerns and testability.

---

## 2. Layer-by-Layer Breakdown

### 2.1 Client Layer (Flutter App)

The Client Layer encompasses all code that runs directly on the user's device. It is responsible for rendering the interface and managing user interaction. It is composed of three tightly integrated sub-components:

#### Presentation Layer — Screens + Widgets
Contains all Flutter widget trees organised by feature module (feed, messaging, profile, lecturer dashboard, admin panel, etc.). Widgets are purely reactive; they observe state emitted by Cubits and rebuild only when state changes. **No business logic resides in this layer.**

#### State Management — Cubit / BLoC
Implemented using the `flutter_bloc` package. Each feature owns one or more Cubits that encapsulate the feature's state machine. Cubits call into Application Services to perform operations and emit new state objects that the Presentation Layer consumes. The global `AuthCubit` is registered as a singleton and drives app-wide authentication state.

#### Navigation + Guards — GoRouter + RBAC
A centralised GoRouter configuration defines **40+ named routes**. Route guards are implemented via the router's `redirect` callback, which reads the current `AuthCubit` state to enforce role-based access control (RBAC). Students, Lecturers, Admins, and Super Admins each have their own route namespaces. Any unauthorised deep-link attempt is intercepted and redirected to the login screen automatically when `AuthCubit` emits a state change.

---

### 2.2 Application Services Layer

The Application Services Layer is the **business logic core** of MUST StarTrack. All domain rules, data transformation, and orchestration logic reside here. Services are plain Dart classes registered via the `get_it` service locator and can be unit-tested in isolation. The layer contains six primary services:

#### Feed Service
Manages the home feed lifecycle including fetching posts from the local DAO, applying filters (faculty, category, recency, group-only, saved-only, following-only), performing cursor-based pagination (40 items per page), and triggering recommendation reranking. It also handles **optimistic like/save toggles** — the UI is updated instantly while a sync job is enqueued in the background. Video prefetch scoring is computed here to prioritise media buffering for likely-to-be-viewed content.

#### Messaging Service
Handles direct messaging and group chat. Messages are written locally first, added to the sync queue, and pushed to Firestore when connectivity is available. Media attachments are uploaded to **Cloudinary** via a pipeline that returns a CDN URL stored alongside the message record. Message status tracking (sent, delivered, read) is maintained in the local SQLite table and reconciled during sync.

#### Recommendation Service
Implements a hybrid two-stage ranking algorithm:

- **Stage 1 — Local scoring (always runs):** A 7-component weighted function:

  | Signal | Weight |
  |---|---|
  | Content similarity | 30% |
  | Behavioural relevance | 18% |
  | Quality score | 18% |
  | Freshness | 13% |
  | Cluster affinity | 8% |
  | Diversity | 7% |
  | Trust adjustment | 6% |

- **Stage 2 — AI reranking (optional):** Top 25 local candidates are sent to OpenAI for semantic reranking. Local (65%) and AI (35%) scores are blended. If OpenAI is unavailable the system falls back to local-only ranking without error.

#### Chatbot Service
Provides conversational support through a four-tier answer pipeline:

1. **AI response** — if OpenAI is configured
2. **FAQ matching** — 56+ curated entries across 8 topic groups (threshold: 0.62 cosine similarity)
3. **Project documentation search** — (threshold: 0.50)
4. **Learned example matching** — (threshold: 0.84)

If no tier produces a result, a generic fallback with the top matching suggestions is returned. Full platform knowledge is injected as structured JSON context for all AI calls.

#### Sync Service
Orchestrates the offline-first sync lifecycle:

1. On startup, begins listening to real-time Firestore streams
2. When connectivity is detected, processes the pending `sync_queue` table in FIFO order
3. Pushes each record to the appropriate Firebase service
4. Failed pushes are retried with **exponential backoff**: 30s → 2 min → 10 min → 1 hr → 6 hr → dead-letter
5. Pull hydration fetches the latest remote snapshots and merges them into the local cache using **last-write-wins** conflict resolution based on Firestore server timestamps

#### Notification Service
Manages both local (`flutter_local_notifications`) and push (Firebase Cloud Messaging) notifications. Local notification state is persisted in SQLite so that notification badge counts and unread indicators remain accurate offline. FCM tokens are refreshed and stored automatically; token updates are fire-and-forget sync operations.

---

### 2.3 Data Layer

The Data Layer provides the local persistence foundation for the local-first strategy.

#### SQLite — Local-first Cache
A single SQLite database (**schema version 15**) containing 25+ tables accessed via the `sqflite` package. All tables use UUID primary keys and include a `sync_status` column (`pending / synced / conflict / dead_letter`) that drives the sync queue. Complex fields such as tags, skills, and image lists are stored as JSON blobs. Timestamps are stored as ISO-8601 `TEXT` for cross-platform compatibility.

#### Data Access Objects (DAOs)
One DAO class per domain entity (`UserDao`, `PostDao`, `GroupDao`, `MessageDao`, `NotificationDao`, etc.). DAOs encapsulate all raw SQL and expose typed Dart methods to the service layer. This abstraction allows the service layer to remain database-agnostic and simplifies testing via mock DAOs.

#### Sync Queue
A dedicated `sync_queue` table managed by `SyncQueueDao`. Each row represents a pending remote operation (create, update, delete) along with its target collection, payload, retry count, and scheduled retry time. The Sync Service polls this table and processes jobs in order.

---

### 2.4 Cloud Services Layer

No Client Layer code communicates directly with cloud services; all cloud calls are mediated by Application Services.

#### Firebase Authentication
Handles user identity via email/password and Google Sign-In. The `AuthCubit` listens to the Firebase Auth state stream and emits corresponding app-level authentication states. JWT tokens issued by Firebase are used by the Sync Service to authenticate Firestore and Storage operations.

#### Cloud Firestore
The primary remote database. Collections mirror the local SQLite schema. The Sync Service uses both one-time reads (for hydration) and real-time snapshot listeners (for live updates such as new messages and notifications). Firestore security rules enforce that users can only read/write their own data and shared collections they are authorised for.

#### Firebase Cloud Messaging (FCM)
Delivers push notifications to devices. The Notification Service registers and refreshes FCM tokens, subscribes to topic channels for group notifications, and handles foreground and background message payloads. Foreground messages are shown as local notifications; background messages update badge counts silently.

#### Firebase Storage
Stores binary media assets uploaded through the Feed Service (post images and videos). Uploaded files are referenced by their download URL stored in the post record in both Firestore and the local SQLite cache.

#### Cloudinary
Used by the Messaging Service as a CDN for chat media (images and voice messages). Cloudinary's transformation pipeline provides automatic image compression and thumbnail generation, reducing bandwidth for inline previews.

#### OpenAI API *(Optional)*
Consumed by both the Recommendation Service (semantic reranking of top candidates) and the Chatbot Service (conversational fallback). If the API key is absent, both services operate in offline/local mode without degradation of core functionality. All OpenAI calls can be routed through a local proxy for environments without direct internet access.

---

## 3. Key Architectural Patterns

### 3.1 Local-First with Eventual Consistency

Every write operation follows the same four-step pattern regardless of connectivity state:

```
1. Validate input in the Cubit
2. Persist to SQLite via the relevant DAO
3. Enqueue a sync job in the sync_queue table
4. Return success to the UI immediately
```

The Sync Service processes the queue asynchronously when connectivity is available. This pattern eliminates loading spinners for write operations and makes the app feel instantaneous. Read operations always read from SQLite first; the Sync Service hydrates the local cache in the background and the Cubit re-emits state when fresh data arrives.

### 3.2 Role-Based Access Control (RBAC)

The system recognises four user roles:

| Role | Access Scope |
|---|---|
| **Student** | Feed, discover, messaging, groups, project applications |
| **Lecturer** | Dashboard, applicant management, student ranking, leaderboard |
| **Admin** | Content moderation, user management, analytics, sync monitor |
| **Super Admin** | Full system control including admin management |

Role assignment is stored in the user's Firestore profile and cached locally. GoRouter's redirect mechanism reads the current role from `AuthCubit` on every navigation event, ensuring deep-link attempts to restricted routes are intercepted and redirected.

### 3.3 Dependency Injection via Service Locator

All services and repositories are registered in a centralised `InjectionContainer` using the `get_it` package. The registration order is deterministic:

1. SharedPreferences + Secure Storage
2. Firebase instances
3. Database helper
4. All DAOs
5. Remote services
6. Repositories
7. Route guards
8. Cubits (AuthCubit as singleton; feature Cubits as factories)

### 3.4 Hybrid Recommendation Engine

The engine is useful even without an AI API key. The local ranking stage runs a weighted scoring algorithm over user signals already stored in SQLite. Only when OpenAI is available is the AI reranking stage invoked, blending semantic understanding (35%) with locally computed scores (65%). Recommendation quality degrades gracefully rather than failing completely in offline scenarios.

---

## 4. Component Interaction Summary

| Source | Destination | Data / Operation |
|---|---|---|
| Presentation Layer | State Management (Cubit) | User events, input data |
| State Management | Navigation (GoRouter) | Role / auth state changes |
| State Management | Application Services | Business operation calls |
| Feed Service | DAOs | Read/write post and like records |
| Messaging Service | DAOs | Read/write message records |
| Recommendation Service | DAOs | User interaction signals |
| Chatbot Service | DAOs | FAQ and project knowledge lookup |
| Sync Service | Sync Queue | Enqueue and dequeue sync jobs |
| Sync Service | DAOs | Update sync status on records |
| Notification Service | DAOs | Local notification state |
| DAOs | SQLite | Persistent local read/write |
| Sync Service | Cloud Firestore | Push local changes / pull remote |
| Sync Service | Firebase Auth | Session-aware sync token |
| Notification Service | Firebase Messaging | Token updates, push delivery |
| Feed Service | Firebase Storage | Upload and retrieve media objects |
| Messaging Service | Cloudinary | Media upload pipeline |
| Recommendation Service | OpenAI API | Optional semantic reranking |
| Chatbot Service | OpenAI API | Optional conversational fallback |

---

## 5. Technology Stack Summary

| Category | Technology | Role in System |
|---|---|---|
| Framework | Flutter (Dart ≥ 3.2) | Cross-platform mobile + web UI |
| State Management | flutter_bloc (Cubit) | Feature-level reactive state |
| Navigation | go_router | Declarative routing + RBAC guards |
| Dependency Injection | get_it | Service locator / IoC container |
| Local Database | SQLite via sqflite | Local-first persistent cache |
| Authentication | Firebase Authentication | Identity, JWT, Google Sign-In |
| Remote Database | Cloud Firestore | Real-time sync, remote truth |
| Push Notifications | Firebase Messaging | Push delivery + token management |
| File Storage | Firebase Storage | Post media assets |
| Media CDN | Cloudinary | Chat media + auto-compression |
| AI / Recommendations | OpenAI API | Optional rerank + chatbot |
| Build | Gradle (Android) | APK build pipeline |

---

## 6. Architectural Decisions and Rationale

**Local-First over Cloud-First.**
University campuses in the target region experience variable connectivity. Writing to SQLite first and syncing later ensures the application is always functional regardless of network state, and prevents data loss from abandoned sessions.

**Cubit over Pure BLoC.**
Cubit was chosen over full BLoC because it eliminates the boilerplate of explicit event classes while retaining the testable, stream-based state emission model. This reduces code volume without sacrificing architectural discipline.

**GoRouter over Navigator 2.0 directly.**
GoRouter provides a declarative, URL-aware routing API with built-in deep-link support and redirect callbacks, which simplified the implementation of role-based route guards considerably compared to building a custom `RouterDelegate`.

**Optional AI Integration.**
Making OpenAI optional rather than required means the application can be deployed in environments without internet access or budget for API usage. The core features — feed, messaging, collaboration, recommendations — all function fully in offline/local mode.

**Separate DAOs per Entity.**
Separate DAO classes provide type safety, prevent accidental cross-entity queries, and make each DAO independently testable with a mock database helper.

---

*End of Architecture Report — MUST StarTrack*
