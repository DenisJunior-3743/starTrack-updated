# MUST StarTrack — Lecturer Journey Flowchart Report

> **Figure Reference:** `MUST_StarTrack_LecturerFlow`

---

## 1. Overview

This flowchart documents the end-to-end journey of a **Lecturer** user within MUST StarTrack. Lecturers are academic staff who use the platform to post research or project opportunities, discover and evaluate student applicants, and manage collaboration outcomes. The diagram captures the decision points and key actions a lecturer takes from login through to syncing final ratings back to the cloud.

---

## 2. Step-by-Step Flow Description

### Step 1 — Login as Lecturer
The lecturer authenticates via Firebase Authentication using their institutional email and password, or via Google Sign-In. Upon successful login, the `AuthCubit` emits an authenticated state with the `Lecturer` role. GoRouter's redirect mechanism automatically routes the user to the Lecturer dashboard, bypassing any Student or Admin routes.

### Step 2 — Open Lecturer Dashboard
The dashboard is the central hub for lecturer activity. It displays:
- A summary count of active opportunity posts
- Total applicant statistics (new, reviewed, shortlisted)
- Quick-access links to applicant lists and student search

Data is loaded from the local SQLite cache first for instant display, while the Sync Service pulls any remote updates in the background.

### Step 3 — Create or Manage Opportunity *(optional branch)*
If the lecturer needs to post a new research or project opportunity, or edit an existing one:

1. The lecturer fills in the opportunity details (title, description, required skills, faculty, course, deadline)
2. The record is **saved locally to SQLite** immediately via `PostDao`
3. A sync job is **enqueued in the sync_queue** table
4. The UI confirms success instantly — no waiting for a network round trip
5. The Sync Service pushes the opportunity to Firestore when connectivity is available

If no opportunity management is needed, this branch is skipped and the lecturer proceeds directly to reviewing applicants.

### Step 4 — Open Applicants List
The lecturer navigates to the applicants view for a specific opportunity. The system fetches applicant records from the local DAO, supplemented by any remote data pulled during the last sync cycle.

### Step 5 — Run Ranking via Recommendation Service
The **Recommendation Service** automatically ranks all applicants using a multi-signal scoring algorithm. Ranking signals include:

| Signal | Basis |
|---|---|
| Skill match | Applicant profile skills vs. opportunity requirements |
| Academic performance | GPA and course completion indicators |
| Behavioural relevance | Activity patterns, engagement, project history |
| Faculty/course alignment | Structural fit between student and opportunity |
| Trust adjustment | Verified credentials and recommendation history |

Each applicant is assigned a **fit score** and fit reason tags (e.g., "Strong skill match", "Relevant course background") that are displayed alongside their profile card.

### Step 6 — Review Fit Reasons and Scores
The lecturer reviews the ranked applicant list, inspecting each candidate's:
- Fit score percentage
- Fit reason breakdown
- Profile summary (skills, GPA, faculty, past projects)
- Engagement history on the platform

### Step 7 — Candidate Decision *(branch)*
For each applicant reviewed, the lecturer makes one of two decisions:

- **Suitable → Shortlist:** The candidate is marked as shortlisted. Their status is updated locally in SQLite and a sync job is queued to reflect the change in Firestore.
- **Not suitable → Keep in Review Pool:** The candidate remains in the review pool without further action. The lecturer can revisit at any time.

### Step 8 — Targeted Student Search *(optional branch)*
If the ranked applicant list does not surface the right candidates, the lecturer can use the **Advanced Search** feature:
- Filter by skill keywords
- Filter by faculty
- Filter by course
- Filter by GPA range or activity level

Search results are ranked by the same recommendation engine and displayed with fit scores. Found students can be added to the applicant pool or directly contacted via the messaging feature.

### Step 9 — Monitor Outcomes and Update Ratings
After collaboration or project completion, the lecturer rates the student(s) they worked with. Ratings are:
- Submitted via the rating UI
- Persisted locally immediately (optimistic update)
- Queued for sync and pushed to Firestore when online
- Used as future input signals for the recommendation engine's trust adjustment component

### Step 10 — Sync Updates to Cloud
Any remaining locally queued changes (opportunity edits, shortlist statuses, ratings) are flushed to Firestore by the Sync Service when the device is online. The lecturer does not need to trigger this manually — it happens automatically in the background.

---

## 3. Key Decision Points Summary

| Decision | Yes Path | No Path |
|---|---|---|
| Create/manage opportunity? | Create or edit post, save locally, queue sync | Skip to applicants list |
| Candidate suitable? | Shortlist candidate | Keep in review pool |
| Need targeted search? | Use advanced search with filters | Proceed to outcome monitoring |

---

## 4. Role-Specific Permissions

The Lecturer journey is gated by RBAC enforced at the GoRouter level. The following routes and actions are exclusive to the `Lecturer` role:

- Lecturer dashboard (`/lecturer/dashboard`)
- Applicant management (`/lecturer/applicants`)
- Student ranking view (`/lecturer/ranking`)
- Advanced student search (`/lecturer/search`)
- Leaderboard view (`/lecturer/leaderboard`)
- Rating submission

Any attempt by a Student or Admin to access these routes is automatically redirected by GoRouter's redirect callback.

---

## 5. Offline Behaviour

The Lecturer journey is fully functional in offline mode for all read and write operations:

| Action | Offline Behaviour |
|---|---|
| View dashboard | Served from local SQLite cache |
| Create/edit opportunity | Saved locally; sync queued for when online |
| View applicant list | Served from local SQLite cache |
| Shortlist a candidate | Updated locally; sync queued |
| Submit rating | Saved locally; sync queued |
| Targeted search | Runs against local SQLite data |

The only capability that requires connectivity is real-time Firestore hydration (fetching the very latest applicant data or new platform activity). All other operations degrade gracefully to local-only mode.

---

## 6. Relationship to Other Diagrams

| Diagram | Relationship |
|---|---|
| `MUST_StarTrack_Architecture` | The Lecturer flow exercises the Application Services layer (Feed Service, Recommendation Service, Sync Service) and the Data Layer (DAOs, SQLite, Sync Queue) |
| `MUST_StarTrack_Sequence_PostSync` | The opportunity creation and rating sync steps in this flow follow the same local-first sync sequence |
| `MUST_StarTrack_UseCase` | All lecturer actions in this flow correspond to use cases in the Lecturer actor column of the use case diagram |
| `MUST_StarTrack_Activity_LocalFirst` | The save-locally → queue-sync → push-when-online pattern used in steps 3, 7, and 9 is detailed in the activity diagram |

---

*End of Lecturer Journey Report — MUST StarTrack*
