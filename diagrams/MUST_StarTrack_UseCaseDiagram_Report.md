# MUST StarTrack — Use Case Diagram Report
## System Actors and Their Interactions

**Diagram File:** `diagrams/use_case.puml`
**Diagram Name:** `MUST_StarTrack_UseCase`
**Date:** May 7, 2026
**Version:** 1.0

---

## 1. Overview

This use case diagram defines the functional scope of the MUST StarTrack system by identifying all **actors** and the **use cases** they can perform. It provides a role-based view of system capabilities, clearly separating what each type of user can do and highlighting use cases that are shared across multiple roles.

The diagram follows a **left-to-right layout**:

```
Student  ←→  [ MUST StarTrack System ]  ←→  Lecturer / Admin
```

| Actor | Role | Position |
|---|---|---|
| **Student** | Primary user — discovers, connects, and collaborates | Left |
| **Lecturer** | Secondary user — posts opportunities, manages applicants | Right |
| **Admin** | System operator — moderates, manages data, views analytics | Right |

The system boundary rectangle contains **17 use cases** distributed across the three actor roles, with 4 use cases shared between Student and the right-side actors.

---

## 2. Actor Profiles

### 2.1 Student

The student is the most active actor in the system, with access to **11 use cases** covering the complete lifecycle of academic networking — from registration through AI-powered discovery.

| # | Use Case | Description |
|---|---|---|
| UC1 | Register / Login | Create an account or sign in using email or Google SSO |
| UC2 | Manage Profile | Edit personal details, skills, academic info, and profile media |
| UC3 | Create and Manage Posts | Publish project posts, edit and delete existing posts |
| UC4 | Discover People and Content | Browse the feed, search users and posts, view recommendations |
| UC5 | Apply to Opportunities | Submit applications to lecturer-posted opportunities |
| UC6 | Send Collaboration Requests | Invite other students to collaborate on a project |
| UC7 | Create and Manage Groups | Form groups, invite members, manage group content |
| UC8 | Send and Receive Messages | Real-time or async messaging with other users |
| UC9 | View Notifications | Receive alerts for applications, messages, and collaboration requests |
| UC10 | Get AI Recommendations | Receive AI-ranked suggestions for people, projects, and opportunities |
| UC11 | Use Chatbot Assistant | Interact with the AI chatbot for guidance and system help |

---

### 2.2 Lecturer

The lecturer focuses on **talent discovery and opportunity management**, with access to **7 use cases** — 3 exclusive to their role and 4 shared with students.

| # | Use Case | Exclusive / Shared |
|---|---|---|
| UC12 | Manage Opportunities | Exclusive — create, edit, and close job/project opportunities |
| UC13 | Review and Rank Applicants | Exclusive — view applicant profiles and rank them using AI assistance |
| UC14 | Advanced Candidate Search | Exclusive — filter and search students by skills, GPA, faculty, and engagement |
| UC4 | Discover People and Content | Shared — browse the feed and discover students |
| UC8 | Send and Receive Messages | Shared — communicate with applicants and collaborators |
| UC9 | View Notifications | Shared — receive alerts for new applications and messages |
| UC11 | Use Chatbot Assistant | Shared — access AI chatbot for guidance |

---

### 2.3 Admin

The admin operates at the **system governance level**, responsible for platform integrity, data management, and reporting. Access to **5 use cases** — 3 exclusive and 2 shared.

| # | Use Case | Exclusive / Shared |
|---|---|---|
| UC15 | Moderate Content and Users | Exclusive — review flagged content, suspend accounts, enforce policies |
| UC16 | Manage Academic Data | Exclusive — import/export faculty, department, and course records |
| UC17 | View Analytics and Reports | Exclusive — access dashboards showing engagement, usage, and activity trends |
| UC9 | View Notifications | Shared — receive system-level alerts |
| UC11 | Use Chatbot Assistant | Shared — access AI chatbot |

---

## 3. Use Case Summary Table

| Use Case | Student | Lecturer | Admin | Category |
|---|:---:|:---:|:---:|---|
| UC1 — Register / Login | ✓ | | | Authentication |
| UC2 — Manage Profile | ✓ | | | Profile |
| UC3 — Create and Manage Posts | ✓ | | | Content |
| UC4 — Discover People and Content | ✓ | ✓ | | Discovery |
| UC5 — Apply to Opportunities | ✓ | | | Opportunities |
| UC6 — Send Collaboration Requests | ✓ | | | Collaboration |
| UC7 — Create and Manage Groups | ✓ | | | Groups |
| UC8 — Send and Receive Messages | ✓ | ✓ | | Messaging |
| UC9 — View Notifications | ✓ | ✓ | ✓ | Notifications |
| UC10 — Get AI Recommendations | ✓ | | | AI / Recommendations |
| UC11 — Use Chatbot Assistant | ✓ | ✓ | ✓ | AI / Chatbot |
| UC12 — Manage Opportunities | | ✓ | | Opportunities |
| UC13 — Review and Rank Applicants | | ✓ | | Opportunities |
| UC14 — Advanced Candidate Search | | ✓ | | Discovery |
| UC15 — Moderate Content and Users | | | ✓ | Administration |
| UC16 — Manage Academic Data | | | ✓ | Administration |
| UC17 — View Analytics and Reports | | | ✓ | Administration |

**Totals:** Student — 11 use cases | Lecturer — 7 use cases | Admin — 5 use cases | **Unique use cases — 17**

---

## 4. Shared Use Cases

Four use cases are accessible by more than one actor. These represent cross-cutting system capabilities:

| Use Case | Actors | Reason for Sharing |
|---|---|---|
| **UC4 — Discover People and Content** | Student, Lecturer | Lecturers browse student profiles and posts to identify talent; students browse each other and opportunities |
| **UC8 — Send and Receive Messages** | Student, Lecturer | Bidirectional communication is required between students and lecturers throughout the application and collaboration lifecycle |
| **UC9 — View Notifications** | Student, Lecturer, Admin | All actors receive system alerts relevant to their role (application updates, messages, system events) |
| **UC11 — Use Chatbot Assistant** | Student, Lecturer, Admin | The AI chatbot is a universal assistant; responses are contextualised based on the authenticated user's role |

---

## 5. Role-Based Access Control (RBAC) Mapping

Each actor's use cases are enforced at the navigation level via `GoRouter` redirect guards. The following routes are protected per role:

| Route Pattern | Permitted Roles |
|---|---|
| `/feed`, `/profile`, `/posts/*` | Student, Lecturer |
| `/opportunities/apply` | Student only |
| `/groups/*` | Student only |
| `/collaborate/*` | Student only |
| `/recommendations` | Student only |
| `/opportunities/manage` | Lecturer only |
| `/applicants/*` | Lecturer only |
| `/search/advanced` | Lecturer only |
| `/admin/moderate` | Admin only |
| `/admin/academic-data` | Admin only |
| `/admin/analytics` | Admin only |
| `/notifications` | All roles |
| `/chatbot` | All roles |

---

## 6. Use Case Categories

The 17 use cases fall into 8 functional categories:

| Category | Use Cases | Primary Actor |
|---|---|---|
| Authentication | UC1 | Student |
| Profile Management | UC2 | Student |
| Content Creation | UC3 | Student |
| Discovery | UC4, UC14 | Student, Lecturer |
| Opportunities | UC5, UC12, UC13 | Student, Lecturer |
| Collaboration & Groups | UC6, UC7 | Student |
| Communication | UC8, UC9, UC11 | All |
| AI & Intelligence | UC10, UC11 | Student (primary) |
| Administration | UC15, UC16, UC17 | Admin |

---

## 7. System Boundary

The `MUST StarTrack System` rectangle defines the complete set of features delivered by the application. Everything inside the boundary is implemented; external actors (Student, Lecturer, Admin) exist outside and interact through defined use case entry points.

Notable boundary decisions:

| Decision | Rationale |
|---|---|
| Authentication (UC1) is inside the boundary | The app manages its own auth flow via Firebase Auth; no external SSO system is modelled as an actor |
| Cloudinary and Firebase are not actors | They are infrastructure dependencies, not system users; they appear as participants in sequence/activity diagrams |
| AI Recommendations (UC10) and Chatbot (UC11) are separate use cases | Recommendations are passive (triggered by the system); the chatbot is interactive (triggered by the user) |
| Admin cannot post content or apply to opportunities | Role isolation is enforced — admins govern the platform but do not participate as students or lecturers |

---

## 8. Cross-Diagram References

| Diagram | Connection |
|---|---|
| **Architecture Diagram** | Each use case maps to one or more App Services (FeedService, RecommendationService, SyncService, ChatbotService) shown in the architecture |
| **Student Flow Diagram** | The student flowchart is the step-by-step realisation of UC2–UC11 in chronological journey order |
| **Lecturer Flow Diagram** | The lecturer flowchart realises UC12–UC14 and the shared UC4, UC8, UC9 use cases |
| **Sequence Diagram (Post Sync)** | UC3 (Create and Manage Posts) is detailed at the message level in the sequence diagram |
| **Activity Diagram (Local-First)** | UC3, UC5, UC6 all trigger the local-first save-then-sync lifecycle shown in the activity diagram |

---

*Report generated for MUST StarTrack final project submission.*
