# MUST StarTrack — Manual Test Cases
**Application:** MUST StarTrack (Flutter)
**Tester:** ___________________________
**Date:** ___________________________
**Build / Version:** ___________________________

---

## Test Status Key

| Symbol | Meaning |
|---|---|
| ✅ | Pass |
| ❌ | Fail |
| ⚠️ | Partial / Unexpected behaviour |
| ⏭️ | Skipped / Not applicable |

---

## Module 1 — Authentication

| TC# | Test Case | Steps | Expected Result | Status | Notes |
|---|---|---|---|---|---|
| TC-001 | Register new account | 1. Open app  2. Tap Register  3. Fill valid name, email, password  4. Submit | Account created, user lands on profile setup screen | | |
| TC-002 | Register with existing email | Repeat TC-001 using an already registered email | Error message: email already in use | | |
| TC-003 | Login with valid credentials | Enter registered email + password → Login | User lands on home feed | | |
| TC-004 | Login with wrong password | Enter valid email + wrong password → Login | Error message shown, no navigation | | |
| TC-005 | Google Sign-In | Tap "Continue with Google" → select account | User authenticated and lands on feed | | |
| TC-006 | Logout | Go to Settings → Logout | Session cleared, user returned to login screen | | |
| TC-007 | Session persistence | Login → close app → reopen | User is still logged in, no re-authentication required | | |

---

## Module 2 — Profile

| TC# | Test Case | Steps | Expected Result | Status | Notes |
|---|---|---|---|---|---|
| TC-008 | View own profile | Navigate to Profile tab | Name, faculty, skills, bio, and stats visible | | |
| TC-009 | Edit profile details | Tap Edit → change bio and skills → Save | Changes saved and reflected immediately | | |
| TC-010 | Upload profile photo | Edit profile → tap photo → choose image | Photo uploads and appears on profile | | |
| TC-011 | View another user's profile | Tap any user's name from feed | Their profile opens with correct details | | |
| TC-012 | Profile stats accuracy | Check post count, followers, following | Numbers match actual content | | |

---

## Module 3 — Feed

| TC# | Test Case | Steps | Expected Result | Status | Notes |
|---|---|---|---|---|---|
| TC-013 | Feed loads on startup | Open app and navigate to Home | Feed populates with posts within 3 seconds | | |
| TC-014 | Feed loads offline | Disable internet → open app → go to Home | Cached posts visible; no crash | | |
| TC-015 | Pull to refresh | Drag feed downward | Feed refreshes and new posts appear | | |
| TC-016 | Post appears after creation | Create a post → go back to feed | Newly created post visible at top of feed | | |
| TC-017 | Feed relevance (same faculty) | Check if posts from own faculty appear | At least some posts from same faculty shown | | |
| TC-018 | Feed pagination | Scroll to bottom of feed | More posts load automatically | | |
| TC-019 | Archived post not in feed | Mark a post as archived (if applicable) | Post disappears from feed | | |

---

## Module 4 — Post Creation & Management

| TC# | Test Case | Steps | Expected Result | Status | Notes |
|---|---|---|---|---|---|
| TC-020 | Create text post | Tap + → fill title and description → Post | Post appears in feed immediately | | |
| TC-021 | Create post with image | Tap + → add image → fill details → Post | Post shows image in feed | | |
| TC-022 | Create post with video | Tap + → add video → fill details → Post | Post shows video, playable in feed | | |
| TC-023 | Create post offline | Disable internet → create post | Post saved locally and visible; syncs when back online | | |
| TC-024 | Edit own post | Open own post → Edit → change description → Save | Updated description shows immediately | | |
| TC-025 | Delete own post | Open own post → Delete → confirm | Post removed from feed | | |
| TC-026 | Cannot edit another user's post | Open someone else's post | No edit/delete option visible | | |
| TC-027 | Post sync after reconnect | Create post offline → reconnect internet | Post syncs to cloud; sync indicator clears | | |

---

## Module 5 — Recommendations

| TC# | Test Case | Steps | Expected Result | Status | Notes |
|---|---|---|---|---|---|
| TC-028 | Recommended people visible | Navigate to Discover / Recommendations | List of suggested collaborators shown | | |
| TC-029 | Recommendations relevant to faculty | Check suggested users' faculties | Majority share same or related faculty | | |
| TC-030 | Recommendations match skills | Check if suggested users have skills overlapping with own profile | Some overlap present | | |
| TC-031 | Recommendations update after profile edit | Add a new skill → check recommendations | Suggestions reflect the new skill area | | |
| TC-032 | Already-connected user not re-suggested | Follow a recommended user → check list | That user no longer appears in recommendations | | |
| TC-033 | AI recommendation (if cloud enabled) | Use app for 5+ minutes → view recommendations | Recommendations differ from cold-start suggestions | | |
| TC-034 | Recommendation with no profile data | Use a bare profile (no skills, no posts) | App shows some suggestions, does not crash or show empty screen | | |

---

## Module 6 — Collaboration

| TC# | Test Case | Steps | Expected Result | Status | Notes |
|---|---|---|---|---|---|
| TC-035 | Send collaboration request | Open a user's profile → Send Collaboration Request | Request sent; confirmation shown | | |
| TC-036 | Receive collaboration request | Log in as the target user | Notification received for the request | | |
| TC-037 | Accept collaboration request | Tap notification → Accept | Both users see each other as collaborators | | |
| TC-038 | Decline collaboration request | Tap notification → Decline | Request dismissed; no connection formed | | |
| TC-039 | Cannot send duplicate request | Send request to same user again | Error or "request already sent" message shown | | |

---

## Module 7 — Groups

| TC# | Test Case | Steps | Expected Result | Status | Notes |
|---|---|---|---|---|---|
| TC-040 | Create a group | Navigate to Groups → Create → fill name → Create | Group created and visible in group list | | |
| TC-041 | Invite member to group | Open group → Invite → select user | User receives invitation notification | | |
| TC-042 | Join group via invite | Accept group invite | User appears in group members list | | |
| TC-043 | Post inside a group | Open group → create post | Post visible to group members only | | |
| TC-044 | Leave group | Open group → Leave Group | User removed from member list | | |

---

## Module 8 — Messaging

| TC# | Test Case | Steps | Expected Result | Status | Notes |
|---|---|---|---|---|---|
| TC-045 | Start a new chat | Open a user's profile → Message | Chat thread opens | | |
| TC-046 | Send text message | Type message → Send | Message appears in thread for both users | | |
| TC-047 | Receive message | Have another user send a message | Notification received; message visible in thread | | |
| TC-048 | Chat loads history | Reopen existing chat thread | Previous messages visible in order | | |
| TC-049 | Message offline | Disable internet → send message | Message queued; sends when back online | | |

---

## Module 9 — Notifications

| TC# | Test Case | Steps | Expected Result | Status | Notes |
|---|---|---|---|---|---|
| TC-050 | Notification received for new follower | Have another user follow you | Notification appears in Notifications tab | | |
| TC-051 | Notification for collaboration request | Have someone send you a request | Notification appears with Accept / Decline actions | | |
| TC-052 | Notification for new message | Receive a message | Notification shown; tapping opens the thread | | |
| TC-053 | No duplicate notifications | Receive same event twice (e.g., resync) | Only one notification shown | | |
| TC-054 | Notifications persist across relaunch | Close and reopen app | Unread notifications still visible | | |

---

## Module 10 — Opportunities (Lecturer Role)

| TC# | Test Case | Steps | Expected Result | Status | Notes |
|---|---|---|---|---|---|
| TC-055 | Create opportunity | Login as Lecturer → Opportunities → Create | Opportunity posted and visible to students | | |
| TC-056 | Student applies to opportunity | Login as Student → find opportunity → Apply | Application submitted; confirmation shown | | |
| TC-057 | Lecturer views applicants | Login as Lecturer → open opportunity → View Applicants | List of applicants with profiles shown | | |
| TC-058 | Lecturer ranks applicants | Open applicant list → rank/sort | Applicants reordered correctly | | |
| TC-059 | Close opportunity | Lecturer → open opportunity → Close | Opportunity no longer visible to students | | |

---

## Module 11 — AI Chatbot

| TC# | Test Case | Steps | Expected Result | Status | Notes |
|---|---|---|---|---|---|
| TC-060 | Open chatbot | Navigate to Chatbot tab | Chat interface opens with greeting | | |
| TC-061 | Send a question | Type "How do I find collaborators?" → Send | Relevant response returned | | |
| TC-062 | Chatbot responds offline | Disable internet → send message | Graceful fallback message shown; no crash | | |
| TC-063 | Chatbot history | Send 3 messages → scroll up | All previous messages visible in order | | |

---

## Module 12 — Admin (Admin Role)

| TC# | Test Case | Steps | Expected Result | Status | Notes |
|---|---|---|---|---|---|
| TC-064 | Admin can view analytics | Login as Admin → Analytics | Dashboard shows engagement stats | | |
| TC-065 | Admin can moderate content | Flag a post → Admin reviews → Remove | Post removed from all feeds | | |
| TC-066 | Admin manages academic data | Admin → Academic Data → import/view | Data visible or import succeeds | | |
| TC-067 | Non-admin cannot access admin routes | Login as Student → navigate to /admin/* | Redirected away; access denied | | |

---

## Module 13 — Offline / Sync Behaviour

| TC# | Test Case | Steps | Expected Result | Status | Notes |
|---|---|---|---|---|---|
| TC-068 | App launches offline | Disable internet → cold start app | App opens with cached data; no crash | | |
| TC-069 | Reconnect triggers sync | Go offline → create post → reconnect | Post syncs automatically within 30 seconds | | |
| TC-070 | Sync queue drains in order | Create 3 posts offline → reconnect | All 3 posts appear in cloud in creation order | | |
| TC-071 | Retry on failed sync | Block Firestore → create post → unblock | Post eventually syncs after retry | | |

---

## Defect Log

| Defect # | TC# | Description | Severity | Status |
|---|---|---|---|---|
| | | | | |
| | | | | |
| | | | | |

**Severity levels:** Critical / High / Medium / Low

---

## Sign-off

| Role | Name | Signature | Date |
|---|---|---|---|
| Tester | | | |
| Developer | | | |

---

*MUST StarTrack — Manual Test Cases v1.0*
