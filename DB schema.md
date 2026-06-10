

## Entity-Relationship Diagram Description

The MUST StarTrack database is structured around a central **users** entity from which all major functional domains extend. The schema comprises 25 inter-related tables representing the full lifecycle of student academic activity, collaboration, content moderation, and communication.

### Core Entities

**users** is the root entity of the entire schema. Every other entity either directly or transitively references it. It stores authentication credentials, role (`student`, `lecturer`, `admin`, `superAdmin`, `guest`), account status flags (`is_suspended`, `is_banned`), and synchronisation metadata (`sync_status`).

**profiles** extends `users` in a one-to-one relationship, storing academic and personal details such as registration number, faculty, department, year of study, skills, portfolio links, and activity metrics (streak, follower/following counts).

**faculties** and **courses** form a hierarchical reference structure: each `course` belongs to one `faculty`. These are used to categorise users and posts by academic discipline.

### Content Entities

**posts** is the primary content table. It has a many-to-one relationship with `users` (via `author_id`) and an optional many-to-one relationship with `groups` (via `group_id`). Posts support multiple types: `project`, `opportunity`, and `advert`. Each post carries AI review fields (`ai_review_status`, `ai_decision`, `ai_confidence`, `ai_scores`, `ai_findings`), moderation fields (`moderation_status`, `suspicion_score`, `trust_score`), and engagement counters for likes, dislikes, comments, shares, and views.

**comments** are linked to both `posts` and `users`, supporting a self-referencing `parent_comment_id` for threaded replies.

**likes** and **dislikes** are junction tables enforcing a unique constraint per `(user_id, post_id)` pair, representing a user's reaction to a specific post.

**moderation_queue** records AI and admin moderation decisions against posts, referencing both `posts` and `users` (the reviewer).

**project_milestones** track progress checkpoints attached to a post, referencing `users` as the creator.

### Social and Collaboration Entities

**follows** is a self-referencing many-to-many junction on `users`, recording `follower_id → followee_id` relationships with a uniqueness constraint.

**collab_requests** capture collaboration invitations between users (`sender_id`, `receiver_id`) optionally linked to a specific `post`. They carry a status lifecycle (`pending`, `accepted`, `rejected`).

**post_joins** record students who have joined an opportunity post, referencing both `posts` and `users`.

**endorsements** allow users to endorse each other's skills, creating a many-to-many link between users.

### Groups Entities

**groups** represent student project teams, owned by a `creator_id` user. The `is_dissolved` flag marks inactive groups.

**group_members** is the junction table between `groups` and `users`, storing each member's role (`owner`, `member`), status (`active`, `pending`, `declined`), and invitation metadata.

### Messaging Entities

**conversations** store one-to-one chat sessions anchored to a `user_id`, with a `last_message_at` timestamp for sorting.

**messages** belong to both a `conversation` and a `thread`, referencing the sender via `users`. They support read status and soft deletion.

### Notification and Device Entities

**notifications** are directed at a specific `user_id` and carry a type, reference ID, and `is_read` flag.

**device_tokens** store FCM push notification tokens per user, supporting multi-device delivery.

### Analytics and Logging Entities

**activity_logs** record timestamped user actions for auditing, referencing `users`.

**search_history** logs user search queries against the platform.

**recommendation_logs** track AI recommendation algorithm invocations per user, storing the algorithm name, scores, and results for analysis.

**tasks** are personal to-do items linked to a user.

**achievements** record badges or milestones earned by users.

**student_ratings** and **lecturer_student_ratings** capture academic performance data, linking lecturers to students.

**sync_queue** is an offline-first synchronisation buffer that queues pending write operations with retry logic (`retry_count`, `next_retry_at`).

### Key Structural Patterns

- All tables carry `created_at`, `updated_at`, and `sync_status` columns supporting the app's **local-first, offline-capable** architecture.
- Foreign keys universally use `ON DELETE CASCADE` or `ON DELETE SET NULL` to preserve referential integrity.
- Junction tables (`likes`, `dislikes`, `follows`, `group_members`, `post_joins`, `endorsements`) enforce `UNIQUE` constraints on their composite keys to prevent duplicate records.
- `TEXT` columns storing structured data (e.g. `skills`, `tags`, `images`, `videos`) use JSON arrays or objects as strings, reflecting SQLite's flexible typing carried forward into the schema

---

## Cloud Firestore (Real-Time Database)

In addition to the local SQLite database, MUST StarTrack uses **Cloud Firestore** as its primary cloud backend for real-time data synchronisation, live feeds, and push notification support. Firestore is a NoSQL document-oriented database organised into **collections** and **documents**, with support for sub-collections for hierarchically related data.

Each document uses a stable identifier (typically the Firebase Authentication UID for user documents, or a UUID for content documents) as its document ID, creating a consistent link between the local SQLite layer and the cloud layer.

### Top-Level Collections

| Collection | Purpose |
|---|---|
| `users` | Core user identity documents keyed by Firebase UID (`firebaseUid`, `email`, `displayName`, `role`, `createdAt`) |
| `posts` | Student project posts, opportunities, and adverts synced in real time across devices |
| `comments` | Post comments replicated to Firestore for live feed updates |
| `follows` | Follow relationships between users, keyed as `{followerId}_{followingId}` |
| `collab_requests` | Collaboration invitations between users, synced across devices in real time |
| `conversations` | Direct message thread metadata with `last_message_at` for ordering |
| `notifications` | Push notification records directed at individual users |
| `groups` | Student project group documents |
| `group_members` | Membership records linking users to groups with role and status fields |
| `faculties` | Reference data for university faculties |
| `courses` | Reference data for academic programmes, linked to faculties |
| `lecturer_student_ratings` | Academic performance ratings submitted by lecturers for students |
| `user_recommendations` | AI-generated peer and project recommendation results per user |
| `recommendation_logs` | Audit log of AI recommendation algorithm invocations, storing algorithm name, scores, and results |
| `activity_logs` | Timestamped user action events streamed in real time for analytics |
| `post_ratings` | Aggregated or individual rating records for posts |
| `post_views` | View count tracking records per post |
| `post_joins` | Records of users who have joined an opportunity post |
| `moderation_queue` | AI and admin content moderation decisions against posts |
| `chatbot_interactions` | Conversation history between users and the AI assistant |
| `app_feedback` | In-app feedback and bug reports submitted by users |
| `account_deletion_requests` | Queued account removal requests processed by Cloud Functions |
| `audit_log` | Internal admin audit trail for sensitive platform operations |

### Sub-Collections

| Path | Purpose |
|---|---|
| `posts/{postId}/likes` | Per-post like records, one document per user who liked the post |
| `posts/{postId}/dislikes` | Per-post dislike records, one document per user who disliked the post |
| `conversations/{convoId}/messages` | Individual messages within a conversation thread |

### Architecture Role

Firestore serves as the **real-time synchronisation layer** of the application's local-first architecture. The SQLite database on the device acts as the source of truth for offline operation, while Firestore propagates changes across devices when connectivity is available. All mutations are written to SQLite first (optimistic local write), then pushed to Firestore. If Firestore is unreachable, the `sync_queue` table retries the operation with exponential backoff, ensuring a seamless experience for users on low-connectivity networks.