# -*- coding: utf-8 -*-
from docx import Document
from docx.shared import Pt, RGBColor, Inches, Cm
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.enum.table import WD_TABLE_ALIGNMENT, WD_ALIGN_VERTICAL
from docx.oxml.ns import qn
from docx.oxml import OxmlElement
import os

OUTPUT_PATH = r"d:\start_track\must_startrack\diagrams\MUST_StarTrack_Architecture_Report.docx"

def set_cell_bg(cell, hex_color):
    tc = cell._tc
    tcPr = tc.get_or_add_tcPr()
    shd = OxmlElement("w:shd")
    shd.set(qn("w:val"), "clear")
    shd.set(qn("w:color"), "auto")
    shd.set(qn("w:fill"), hex_color)
    tcPr.append(shd)

def add_heading(doc, text, level=1, color=None):
    p = doc.add_heading(text, level=level)
    if color:
        for run in p.runs:
            run.font.color.rgb = RGBColor(*bytes.fromhex(color))
    return p

def add_body(doc, text):
    p = doc.add_paragraph(text)
    p.paragraph_format.space_after = Pt(8)
    p.paragraph_format.first_line_indent = Cm(0.5)
    for run in p.runs:
        run.font.size = Pt(11)
    return p

def add_bullet(doc, text, level=0):
    p = doc.add_paragraph(text, style="List Bullet")
    p.paragraph_format.left_indent = Inches(0.25 + level * 0.25)
    p.paragraph_format.space_after = Pt(4)
    return p

def add_table_row(table, col1, col2, col3, header=False):
    row = table.add_row()
    cells = row.cells
    for i, val in enumerate([col1, col2, col3]):
        cells[i].text = val
        cells[i].vertical_alignment = WD_ALIGN_VERTICAL.CENTER
        for para in cells[i].paragraphs:
            para.paragraph_format.space_before = Pt(3)
            para.paragraph_format.space_after = Pt(3)
            for run in para.runs:
                run.font.size = Pt(10)
                if header:
                    run.font.bold = True
                    run.font.color.rgb = RGBColor(0xFF, 0xFF, 0xFF)
    if header:
        for c in cells:
            set_cell_bg(c, "1F2A33")
    return row

doc = Document()

# ── Page margins ────────────────────────────────────────────────────────────
section = doc.sections[0]
section.left_margin   = Inches(1.2)
section.right_margin  = Inches(1.2)
section.top_margin    = Inches(1.0)
section.bottom_margin = Inches(1.0)

# ── Default body font ────────────────────────────────────────────────────────
style = doc.styles["Normal"]
style.font.name = "Calibri"
style.font.size = Pt(11)

# ══════════════════════════════════════════════════════════════════════════════
# TITLE PAGE
# ══════════════════════════════════════════════════════════════════════════════
doc.add_paragraph("")
title = doc.add_paragraph()
title.alignment = WD_ALIGN_PARAGRAPH.CENTER
run = title.add_run("MUST StarTrack")
run.font.size = Pt(26)
run.font.bold = True
run.font.color.rgb = RGBColor(0x1F, 0x2A, 0x33)

sub = doc.add_paragraph()
sub.alignment = WD_ALIGN_PARAGRAPH.CENTER
run2 = sub.add_run("System Architecture — Technical Report")
run2.font.size = Pt(16)
run2.font.color.rgb = RGBColor(0x4C, 0x5A, 0x67)

doc.add_paragraph("")
caption = doc.add_paragraph()
caption.alignment = WD_ALIGN_PARAGRAPH.CENTER
caption.add_run("Figure Reference: MUST_StarTrack_Architecture").font.italic = True
doc.add_page_break()

# ══════════════════════════════════════════════════════════════════════════════
# 1. OVERVIEW
# ══════════════════════════════════════════════════════════════════════════════
add_heading(doc, "1. System Architecture Overview", level=1, color="1F2A33")
add_body(doc,
    "MUST StarTrack is a mobile-first academic social platform built with Flutter (Dart) targeting "
    "Android and iOS. The system is structured around a local-first architecture, meaning all user "
    "actions are persisted immediately to a local SQLite database before being asynchronously "
    "synchronised with cloud services. This design guarantees responsive user interfaces even under "
    "poor or intermittent network conditions, which is a critical requirement for the target "
    "university environment."
)
add_body(doc,
    "The high-level architecture is divided into four distinct layers: the Client Layer, the "
    "Application Services Layer, the Data Layer, and the Cloud Services Layer. Each layer has a "
    "clearly defined responsibility, and inter-layer communication follows strict directional "
    "boundaries to maintain separation of concerns and testability."
)

# ══════════════════════════════════════════════════════════════════════════════
# 2. LAYER-BY-LAYER BREAKDOWN
# ══════════════════════════════════════════════════════════════════════════════
add_heading(doc, "2. Layer-by-Layer Breakdown", level=1, color="1F2A33")

# ── 2.1 Client Layer ─────────────────────────────────────────────────────────
add_heading(doc, "2.1 Client Layer (Flutter App)", level=2)
add_body(doc,
    "The Client Layer encompasses all code that runs directly on the user's device and is "
    "responsible for rendering the interface and managing user interaction. It is composed of "
    "three tightly integrated sub-components:"
)

add_bullet(doc, "Presentation Layer (Screens + Widgets) — Contains all Flutter widget trees "
    "organised by feature module (feed, messaging, profile, lecturer dashboard, admin panel, etc.). "
    "Widgets are purely reactive; they observe state emitted by Cubits and rebuild only when state "
    "changes. No business logic resides in this layer.")
add_bullet(doc, "State Management (Cubit / BLoC) — Implemented using the flutter_bloc package. "
    "Each feature owns one or more Cubits that encapsulate the feature's state machine. Cubits "
    "call into Application Services to perform operations and emit new state objects that the "
    "Presentation Layer consumes. The global AuthCubit is registered as a singleton and drives "
    "app-wide authentication state.")
add_bullet(doc, "Navigation + Guards (GoRouter + RBAC) — A centralised GoRouter configuration "
    "defines 40+ named routes. Route guards are implemented via the router's redirect callback, "
    "which reads the current AuthCubit state to enforce role-based access control (RBAC). Students, "
    "Lecturers, Admins, and Super Admins each have their own route namespaces. Any unauthorised "
    "access attempt is redirected to the login screen automatically when AuthCubit emits a state "
    "change.")

add_body(doc,
    "Communication within the Client Layer is bidirectional between the Presentation Layer and "
    "State Management (UI events flow down; state updates flow up), while State Management "
    "communicates one-way with Navigation (role changes trigger redirects) and one-way downward "
    "into Application Services (business operation calls)."
)

# ── 2.2 Application Services Layer ───────────────────────────────────────────
add_heading(doc, "2.2 Application Services Layer", level=2)
add_body(doc,
    "The Application Services Layer is the business logic core of MUST StarTrack. All domain rules, "
    "data transformation, and orchestration logic reside here. It is entirely decoupled from the "
    "UI framework; services are plain Dart classes registered via the get_it service locator and "
    "can be unit-tested in isolation. The layer contains six primary services:"
)

services = [
    ("Feed Service",
     "Manages the home feed lifecycle including fetching posts from the local DAO, applying "
     "filters (faculty, category, recency, group-only, saved-only, following-only), performing "
     "cursor-based pagination (40 items per page), and triggering recommendation reranking. It "
     "also handles optimistic like/save toggles: the UI is updated instantly while a sync job "
     "is enqueued in the background. Video prefetch scoring is computed here to prioritise "
     "media buffering for likely-to-be-viewed content."),
    ("Messaging Service",
     "Handles direct messaging and group chat. Messages are written locally first, added to the "
     "sync queue, and pushed to Firestore when connectivity is available. Media attachments are "
     "uploaded to Cloudinary via a pipeline that returns a CDN URL stored alongside the message "
     "record. Message status tracking (sent, delivered, read) is maintained in the local SQLite "
     "table and reconciled during sync."),
    ("Recommendation Service",
     "Implements a hybrid two-stage ranking algorithm. In the first stage, a 7-component local "
     "scoring function always runs: content similarity (30%), behavioral relevance (18%), cluster "
     "affinity (8%), quality score (18%), freshness (13%), diversity (7%), and trust adjustment "
     "(6%). In the optional second stage, the top 25 candidates are sent to OpenAI for semantic "
     "reranking; local (65%) and AI (35%) scores are blended. If OpenAI is unavailable or not "
     "configured, the system gracefully falls back to local-only ranking without error."),
    ("Chatbot Service",
     "Provides conversational support through a four-tier answer pipeline: (1) AI response if "
     "OpenAI is configured; (2) FAQ matching against 56+ curated entries across 8 topic groups "
     "using a 0.62 cosine similarity threshold; (3) project documentation search at a 0.50 "
     "threshold; (4) learned example matching at 0.84 threshold. If no tier produces a result, "
     "a generic fallback with the top matching suggestions is returned. Full platform knowledge "
     "is injected as structured JSON context for AI calls."),
    ("Sync Service",
     "Orchestrates the offline-first sync lifecycle. On startup it begins listening to real-time "
     "Firestore streams. When connectivity is detected, it processes the pending sync_queue table "
     "in FIFO order, pushing each record to the appropriate Firebase service. Failed pushes are "
     "retried with exponential backoff (30s → 2min → 10min → 1hr → 6hr → dead-letter). Pull "
     "hydration fetches the latest remote snapshots and merges them into the local cache using "
     "last-write-wins conflict resolution based on Firestore server timestamps."),
    ("Notification Service",
     "Manages both local (flutter_local_notifications) and push (Firebase Cloud Messaging) "
     "notifications. Local notification state is persisted in SQLite so that the notification "
     "badge count and unread indicators remain accurate offline. FCM tokens are refreshed and "
     "stored automatically; token updates are fire-and-forget sync operations."),
]
for name, desc in services:
    p = doc.add_paragraph()
    p.paragraph_format.left_indent = Inches(0.25)
    p.paragraph_format.space_after = Pt(6)
    run = p.add_run(name + ": ")
    run.font.bold = True
    run.font.size = Pt(11)
    run2 = p.add_run(desc)
    run2.font.size = Pt(11)

# ── 2.3 Data Layer ────────────────────────────────────────────────────────────
add_heading(doc, "2.3 Data Layer", level=2)
add_body(doc,
    "The Data Layer provides the local persistence foundation for the local-first strategy. "
    "It consists of three components:"
)
add_bullet(doc, "SQLite (Local-first cache) — A single SQLite database (schema version 15) "
    "containing 25+ tables accessed via the sqflite package. All tables use UUID primary keys "
    "and include a sync_status column (pending / synced / conflict / dead_letter) that drives "
    "the sync queue. Complex fields such as tags, skills, and image lists are stored as JSON "
    "blobs. Timestamps are stored as ISO-8601 TEXT for cross-platform compatibility.")
add_bullet(doc, "Data Access Objects (DAOs) — One DAO class per domain entity "
    "(UserDao, PostDao, GroupDao, MessageDao, NotificationDao, etc.). DAOs encapsulate all raw "
    "SQL and expose typed Dart methods to the service layer. This abstraction allows the service "
    "layer to remain database-agnostic and simplifies testing via mock DAOs.")
add_bullet(doc, "Sync Queue — A dedicated sync_queue table managed by SyncQueueDao. Each row "
    "represents a pending remote operation (create, update, delete) along with its target "
    "collection, payload, retry count, and scheduled retry time. The Sync Service polls this "
    "table and processes jobs in order.")

# ── 2.4 Cloud Services Layer ──────────────────────────────────────────────────
add_heading(doc, "2.4 Cloud Services Layer", level=2)
add_body(doc,
    "The Cloud Services Layer comprises all external services consumed by the Application "
    "Services Layer. No Client Layer code communicates directly with cloud services; all "
    "cloud calls are mediated by Application Services. The following services are integrated:"
)

cloud_services = [
    ("Firebase Authentication",
     "Handles user identity via email/password and Google Sign-In. The AuthCubit listens to "
     "the Firebase Auth state stream and emits corresponding app-level authentication states "
     "(unauthenticated, authenticating, authenticated with role). JWT tokens issued by Firebase "
     "are used by the Sync Service to authenticate Firestore and Storage operations."),
    ("Cloud Firestore",
     "The primary remote database. Collections mirror the local SQLite schema. The Sync Service "
     "uses both one-time reads (for hydration) and real-time snapshot listeners (for live updates "
     "such as new messages and notifications). Firestore security rules enforce that users can "
     "only read/write their own data and shared collections they are authorised for."),
    ("Firebase Cloud Messaging (FCM)",
     "Delivers push notifications to devices. The Notification Service registers and refreshes "
     "FCM tokens, subscribes to topic channels for group notifications, and handles foreground "
     "and background message payloads. Foreground messages are shown as local notifications; "
     "background messages update badge counts silently."),
    ("Firebase Storage",
     "Stores binary media assets uploaded through the Feed Service (post images and videos). "
     "Uploaded files are referenced by their download URL stored in the post record in both "
     "Firestore and the local SQLite cache."),
    ("Cloudinary",
     "Used by the Messaging Service as an alternative CDN for chat media (images and voice "
     "messages). Cloudinary's transformation pipeline is leveraged for automatic image "
     "compression and thumbnail generation, reducing bandwidth for inline previews."),
    ("OpenAI API (Optional)",
     "Consumed by both the Recommendation Service (semantic reranking of top candidates) and "
     "the Chatbot Service (conversational fallback). The API key is configured at runtime; if "
     "absent, both services operate entirely in offline/local mode without degradation of core "
     "functionality. All OpenAI calls are routed through a local proxy for environments without "
     "direct internet access."),
]
for name, desc in cloud_services:
    p = doc.add_paragraph()
    p.paragraph_format.left_indent = Inches(0.25)
    p.paragraph_format.space_after = Pt(6)
    run = p.add_run(name + ": ")
    run.font.bold = True
    run.font.size = Pt(11)
    run2 = p.add_run(desc)
    run2.font.size = Pt(11)

# ══════════════════════════════════════════════════════════════════════════════
# 3. KEY ARCHITECTURAL PATTERNS
# ══════════════════════════════════════════════════════════════════════════════
add_heading(doc, "3. Key Architectural Patterns", level=1, color="1F2A33")

add_heading(doc, "3.1 Local-First with Eventual Consistency", level=2)
add_body(doc,
    "Every write operation follows the same four-step pattern regardless of connectivity state: "
    "(1) validate input in the Cubit, (2) persist to SQLite via the relevant DAO, (3) enqueue a "
    "sync job in the sync_queue table, and (4) return success to the UI immediately. The Sync "
    "Service processes the queue asynchronously when an internet connection is available. This "
    "pattern eliminates loading spinners for write operations and makes the app feel instantaneous "
    "to the user. Read operations always read from SQLite first; the Sync Service hydrates the "
    "local cache in the background and the Cubit re-emits state when fresh data arrives."
)

add_heading(doc, "3.2 Role-Based Access Control (RBAC)", level=2)
add_body(doc,
    "The system recognises four user roles: Student, Lecturer, Admin, and Super Admin. Each role "
    "is assigned a distinct set of routes, UI components, and permitted data operations. Role "
    "assignment is stored in the user's Firestore profile document and cached locally. GoRouter's "
    "redirect mechanism reads the current role from AuthCubit on every navigation event, ensuring "
    "that even deep-link attempts to restricted routes are intercepted and redirected correctly."
)

add_heading(doc, "3.3 Dependency Injection via Service Locator", level=2)
add_body(doc,
    "All service and repository instances are registered in a centralised InjectionContainer "
    "using the get_it package. Singletons are used for stateful services (AuthCubit, SyncService, "
    "RecommenderService) to avoid duplicate state; factory registrations are used for Cubits that "
    "must be freshly instantiated per screen. The registration order is deterministic: shared "
    "preferences and storage first, then Firebase instances, then database, then DAOs, then "
    "services, then Cubits."
)

add_heading(doc, "3.4 Hybrid Recommendation Engine", level=2)
add_body(doc,
    "The recommendation engine is designed to be useful even without an AI API key. The local "
    "ranking stage runs a weighted scoring algorithm over user signals already stored in SQLite "
    "(post interactions, profile similarity, group membership, recency). Only when OpenAI is "
    "available and enabled is the AI reranking stage invoked, blending AI semantic understanding "
    "(35%) with the locally computed scores (65%). This hybrid design means the recommendation "
    "quality degrades gracefully rather than failing completely in offline scenarios."
)

# ══════════════════════════════════════════════════════════════════════════════
# 4. COMPONENT INTERACTION SUMMARY TABLE
# ══════════════════════════════════════════════════════════════════════════════
add_heading(doc, "4. Component Interaction Summary", level=1, color="1F2A33")
add_body(doc,
    "The table below summarises the directional data flows between architectural components as "
    "depicted in the architecture diagram."
)

table = doc.add_table(rows=1, cols=3)
table.style = "Table Grid"
table.alignment = WD_TABLE_ALIGNMENT.CENTER
table.columns[0].width = Inches(2.0)
table.columns[1].width = Inches(2.0)
table.columns[2].width = Inches(2.4)

add_table_row(table, "Source", "Destination", "Data / Operation", header=True)

rows_data = [
    ("Presentation Layer", "State Management (Cubit)", "User events, input data"),
    ("State Management", "Navigation (GoRouter)", "Role / auth state changes"),
    ("State Management", "Application Services", "Business operation calls"),
    ("Feed Service", "DAOs", "Read/write post and like records"),
    ("Messaging Service", "DAOs", "Read/write message records"),
    ("Recommendation Service", "DAOs", "User interaction signals"),
    ("Chatbot Service", "DAOs", "FAQ and project knowledge lookup"),
    ("Sync Service", "Sync Queue", "Enqueue and dequeue sync jobs"),
    ("Sync Service", "DAOs", "Update sync status on records"),
    ("Notification Service", "DAOs", "Local notification state"),
    ("DAOs", "SQLite", "Persistent local read/write"),
    ("Sync Service", "Cloud Firestore", "Push local changes / pull remote"),
    ("Sync Service", "Firebase Auth", "Session-aware sync token"),
    ("Notification Service", "Firebase Messaging", "Token updates, push delivery"),
    ("Feed Service", "Firebase Storage", "Upload and retrieve media objects"),
    ("Messaging Service", "Cloudinary", "Media upload pipeline"),
    ("Recommendation Service", "OpenAI API", "Optional semantic reranking"),
    ("Chatbot Service", "OpenAI API", "Optional conversational fallback"),
]
for r in rows_data:
    add_table_row(table, *r)

doc.add_paragraph("")

# ══════════════════════════════════════════════════════════════════════════════
# 5. TECHNOLOGY STACK SUMMARY
# ══════════════════════════════════════════════════════════════════════════════
add_heading(doc, "5. Technology Stack Summary", level=1, color="1F2A33")

tech_table = doc.add_table(rows=1, cols=3)
tech_table.style = "Table Grid"
tech_table.alignment = WD_TABLE_ALIGNMENT.CENTER
tech_table.columns[0].width = Inches(1.8)
tech_table.columns[1].width = Inches(2.0)
tech_table.columns[2].width = Inches(2.6)

add_table_row(tech_table, "Category", "Technology", "Role in System", header=True)

tech_rows = [
    ("Framework", "Flutter (Dart ≥ 3.2)", "Cross-platform mobile + web UI"),
    ("State Management", "flutter_bloc (Cubit)", "Feature-level reactive state"),
    ("Navigation", "go_router", "Declarative routing + RBAC guards"),
    ("Dependency Injection", "get_it", "Service locator / IoC container"),
    ("Local Database", "SQLite via sqflite", "Local-first persistent cache"),
    ("Auth", "Firebase Authentication", "Identity, JWT, Google Sign-In"),
    ("Remote Database", "Cloud Firestore", "Real-time sync, remote truth"),
    ("Push Notifications", "Firebase Messaging", "Push delivery + token mgmt"),
    ("File Storage", "Firebase Storage", "Post media assets"),
    ("Media CDN", "Cloudinary", "Chat media + auto-compression"),
    ("AI / Recommendations", "OpenAI API", "Optional rerank + chatbot"),
    ("Build / CI", "Gradle (Android)", "APK build pipeline"),
]
for r in tech_rows:
    add_table_row(tech_table, *r)

doc.add_paragraph("")

# ══════════════════════════════════════════════════════════════════════════════
# 6. ARCHITECTURAL DECISIONS AND RATIONALE
# ══════════════════════════════════════════════════════════════════════════════
add_heading(doc, "6. Architectural Decisions and Rationale", level=1, color="1F2A33")

decisions = [
    ("Local-First over Cloud-First",
     "University campuses in the target region experience variable connectivity. Writing to SQLite "
     "first and syncing later ensures the application is always functional regardless of network "
     "state, and prevents data loss from abandoned sessions."),
    ("Cubit over Pure BLoC",
     "Cubit was chosen over full BLoC because it eliminates the boilerplate of explicit event "
     "classes while retaining the testable, stream-based state emission model. This reduces code "
     "volume without sacrificing architectural discipline."),
    ("GoRouter over Navigator 2.0 directly",
     "GoRouter provides a declarative, URL-aware routing API with built-in deep-link support and "
     "redirect callbacks, which simplified the implementation of role-based route guards "
     "considerably compared to building a custom Navigator 2.0 RouterDelegate."),
    ("Optional AI integration",
     "Making OpenAI optional rather than required means the application can be deployed in "
     "environments without internet access or budget for API usage. The core features — feed, "
     "messaging, collaboration, recommendations — all function fully in offline/local mode."),
    ("Separate DAOs per entity",
     "Separate DAO classes (rather than a single generic repository) provide type safety, "
     "prevent accidental cross-entity queries, and make each DAO independently testable with "
     "a mock database helper."),
]
for title, body in decisions:
    p = doc.add_paragraph()
    p.paragraph_format.space_after = Pt(6)
    run = p.add_run(title + ". ")
    run.font.bold = True
    run.font.size = Pt(11)
    run2 = p.add_run(body)
    run2.font.size = Pt(11)

# ══════════════════════════════════════════════════════════════════════════════
# SAVE
# ══════════════════════════════════════════════════════════════════════════════
doc.save(OUTPUT_PATH)
print(f"Saved: {OUTPUT_PATH}")
