# MUST StarTrack Diagram Notes (Report-Ready)

## 1. Architectural Diagram
Purpose: show key structural building blocks and interfaces.

Included components:
1. Client Layer (Flutter UI, Cubit/BLoC, GoRouter with role guards)
2. Application Services (Feed, Messaging, Recommender, Chatbot, Sync, Notifications)
3. Data Layer (DAOs, SQLite, Sync Queue)
4. Cloud Integrations (Firebase Auth, Firestore, FCM, Storage, Cloudinary, OpenAI)

Key architecture decisions:
1. Local-first persistence for responsiveness and offline use
2. Sync queue for eventual consistency with cloud data
3. Role-aware route protection for lecturer/admin/super-admin boundaries
4. Hybrid AI strategy: deterministic local ranking first, optional AI reranking

## 2. Sequence Diagram (Student Post + Sync)
Purpose: explain runtime interaction and ordering.

Main interaction steps:
1. Student submits post from UI
2. FeedCubit persists post locally via PostDao
3. FeedCubit enqueues job in SyncQueueDao
4. UI returns success immediately
5. SyncService later pushes data to cloud when online
6. Queue is marked complete and local sync status updated

Why it matters:
1. Confirms offline-first behavior
2. Demonstrates resilient sync and delayed cloud commit
3. Shows where media upload and remote write occur

## 3. Flowcharts

### Student Flow
Covers:
1. Authentication or guest path
2. Feed and discovery
3. Posting and collaboration actions
4. Messaging and notifications
5. Online sync versus offline continuation

### Lecturer Flow
Covers:
1. Lecturer dashboard usage
2. Opportunity lifecycle management
3. Applicant review and ranking
4. Advanced filtering and shortlisting
5. Result synchronization

## 4. Activity Diagram (Local-first Lifecycle)
Purpose: provide process-level logic across layers.

Swimlanes used:
1. User
2. App UI / Cubit
3. Local Data Layer
4. Sync Engine

Core process:
1. Action captured and validated
2. Local write and queue creation
3. Immediate UI feedback
4. Conditional sync based on connectivity/authentication
5. Retry and backoff on failure
6. Remote pull and local merge
7. UI state refresh

## 5. Use Case Diagram
Purpose: map role responsibilities and functional boundaries.

Actor placement requested and applied:
1. Student on the left
2. Lecturer and Admin on the right

Use case groups:
1. Student capabilities: profile, posts, discovery, applications, collaboration, messaging, notifications, AI recommendations, assistant
2. Lecturer capabilities: opportunities, applicant ranking, advanced search
3. Admin capabilities: moderation, academic data management, analytics/reporting

## 6. Suggested Figure Captions
1. Figure X: High-level architecture of MUST StarTrack showing local-first and cloud-integrated design.
2. Figure Y: Sequence of project post creation and eventual cloud synchronization.
3. Figure Z: Student operational flow from onboarding to collaboration and sync.
4. Figure A: Lecturer operational flow for opportunity management and applicant intelligence.
5. Figure B: Local-first activity lifecycle with queue-based synchronization and retry handling.
6. Figure C: Role-based use case model (Student left; Lecturer/Admin right).
