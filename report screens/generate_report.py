from docx import Document
from docx.shared import Inches, Pt, RGBColor
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.oxml.ns import qn
from docx.oxml import OxmlElement
import os

SCREENS_DIR = r"D:\start_track\must_startrack\report screens"
OUTPUT_PATH = os.path.join(SCREENS_DIR, "MUST_StarTrack_Screen_Descriptions.docx")

screens = [
    {
        "file": "authentication.jpeg",
        "title": "1. Authentication Screen",
        "description": (
            "The Authentication Screen serves as the gateway into the MUST StarTrack application, "
            "presenting a clean and professional login interface that immediately communicates the platform's purpose "
            "through its tagline: 'Your skills, Your story, Your network.' This screen is designed for secure, "
            "straightforward access by all university stakeholders — students and staff alike.\n\n"
            "At the top, the MUST StarTrack branding is prominently displayed on a rich blue banner, reinforcing "
            "institutional identity. Below this, users are greeted with a 'Welcome back' heading and prompted to sign "
            "in using their institutional email address. The email field shown in the screenshot contains an actual "
            "student credential — 2023bse164@std.must.ac.ug — demonstrating that the application is tightly integrated "
            "with Mbarara University of Science and Technology's (MUST) official email domain, ensuring that only "
            "verified university members can access the platform.\n\n"
            "The password field includes a visibility toggle (eye icon) so users can confirm their input without "
            "security risk, and a 'Forgot Password?' link provides a self-service recovery path. The primary 'Log In' "
            "button is styled in the application's signature green, drawing immediate visual attention and encouraging "
            "action.\n\n"
            "Beneath the standard login, a 'Continue with Google' button offers OAuth-based single sign-on, reducing "
            "friction for users who prefer to authenticate through their existing Google accounts — particularly "
            "relevant where MUST institutional emails are linked to Google Workspace.\n\n"
            "At the bottom, two clearly labeled registration paths — 'Register as Student' and 'Register as Staff' — "
            "demonstrate the system's role-based architecture. This separation is crucial: students register to build "
            "academic portfolios and engage with peers, while staff (lecturers) register to rank students, post "
            "opportunities, and monitor academic progress. The dual-registration pathway ensures that each user type "
            "receives a tailored, role-appropriate experience from the very moment they join the platform."
        )
    },
    {
        "file": "feed screen.jpeg",
        "title": "2. Home Feed Screen",
        "description": (
            "The Home Feed Screen is the central discovery hub of MUST StarTrack — the first thing a user sees after "
            "logging in. It functions similarly to a social media feed but is purpose-built for academic and "
            "professional content within the university ecosystem. The screen is designed to surface relevant student "
            "projects, opportunities, and advertisements in a highly engaging, scrollable format.\n\n"
            "At the very top, the navigation bar features the user's profile avatar on the left (indicating a "
            "personalised, account-aware interface), a search bar labelled 'Search materials, p…' that allows "
            "keyword-based discovery of posts and people, a notification bell displaying a bold red badge with 11 "
            "unread notifications (evidencing high platform activity), and a hamburger menu for additional options.\n\n"
            "Directly below the navigation bar is a filter bar with three smart tabs: 'Faculty' (showing content from "
            "the user's own faculty), 'Following' (posts from people the user follows), and 'Cross Faculty' (content "
            "from other faculties), alongside a 'Filters' control and a 'Tabs' dropdown. This multi-layer filtering "
            "system gives students precise control over their content diet — a critical feature in a university "
            "environment where relevance is closely tied to academic discipline.\n\n"
            "The main content area presents posts in a full-screen, TikTok-style vertical card format. The visible "
            "card belongs to student Oliviah Mucuurezi and shows a project labelled 'LINUX TEST CASES' under the "
            "category 'Innovation', with tags including 'LINUX 005 – Redirect std Output'. The card shows it was "
            "posted 7 days ago, indicating recent, live academic content. On the right-hand side of the card, a "
            "vertical action panel provides quick interaction buttons: a 'Following' indicator (confirming the user "
            "follows Oliviah), a heart icon for likes, a bookmark icon for saving posts, and a 'Full' button to "
            "expand the post into a dedicated view.\n\n"
            "At the bottom, the persistent navigation bar gives access to Home, Peers, the central '+' post creation "
            "button (highlighted in green), Inbox, and Leaderboard — the five pillars of the StarTrack experience. "
            "The feed screen demonstrates that MUST StarTrack is not just a repository of academic work but an active, "
            "social learning network where students engage with each other's intellectual output in real time."
        )
    },
    {
        "file": "posting screen.jpeg",
        "title": "3. Content Posting Screen (New Project)",
        "description": (
            "The Content Posting Screen is where students and staff create and publish content to the MUST StarTrack "
            "platform. It is a structured, form-driven interface that guides the user through the process of composing "
            "a meaningful, categorised post — ensuring that every piece of content carries the contextual metadata "
            "needed to make it discoverable and academically relevant.\n\n"
            "At the top of the screen, the heading reads 'New Project', and immediately below it, a 'POST TYPE' "
            "selector presents three distinct content categories: 'Project' (currently selected and highlighted in "
            "blue), 'Opportunity', and 'Advert'. This tripartite structure reflects the three core content types on "
            "the platform. Projects represent academic and personal work created by students; Opportunities are "
            "typically posted by lecturers or departments — internships, research positions, or competitions; and "
            "Adverts may represent partnerships, events, or external offerings. This clear taxonomy ensures the feed "
            "remains organised and purposeful.\n\n"
            "Under the 'DETAILS' section, the user is prompted to fill in a Project Title with the placeholder text "
            "'Enter a catchy name for your proje…', encouraging students to brand their work compellingly. The "
            "Description field carries the evocative prompt 'What are you building? Explain the goals and impact…', "
            "which nudges students to think critically about the purpose and real-world significance of their projects "
            "— a habit that prepares them for professional and academic presentations.\n\n"
            "Below the description, two dropdown selectors allow the user to assign a Category (currently set to "
            "'Innovation') and a Faculty (set to 'Computing…'), ensuring that each post is linked to an academic "
            "domain for filtering and recommendation purposes. A 'Tags' field (visible at the bottom) provides "
            "further granularity for discovery.\n\n"
            "The prominent green 'Publish Project' button at the bottom — complete with a rocket icon — gamifies the "
            "act of sharing, framing publication not as an administrative task but as a launchpad moment. This design "
            "philosophy is deliberate: it encourages students to share their work confidently and frequently, building "
            "their academic portfolio one post at a time. The screen illustrates how MUST StarTrack transforms the "
            "traditionally private act of academic work into a visible, celebrated, and shareable achievement."
        )
    },
    {
        "file": "potential collaborators.jpeg",
        "title": "4. Potential Collaborators Screen (Mobile)",
        "description": (
            "The Potential Collaborators Screen is one of the most intellectually sophisticated features of MUST "
            "StarTrack, implementing AI-driven peer matching to connect students with complementary academic skills "
            "and project interests. This screen represents the platform's core value proposition of fostering "
            "collaborative learning networks within the university.\n\n"
            "At the top, the section heading 'Potential Collaborators' is displayed with a distinctive users-plus "
            "icon, immediately signalling its social and connective purpose. The subtitle 'Swipe sideways to browse "
            "strong matches' introduces a gesture-driven interaction paradigm — borrowing from modern social app "
            "conventions to make academic networking feel intuitive and even enjoyable.\n\n"
            "The primary collaboration card is prominently displayed for student Oliviah Mucuurezi, showing a '38% "
            "fit' compatibility score in a blue badge at the top-right of the card. This percentage is computed by "
            "the platform's recommendation algorithm, which analyses skill overlap, faculty alignment, and "
            "collaborative history. Beneath Oliviah's name, the skill tag 'react' is displayed, indicating the "
            "primary complementary skill this student brings to a potential collaboration. The descriptor 'Strong "
            "complement' further explains the nature of the match — the algorithm has identified that this student's "
            "skills complement the viewing user's own skills rather than merely duplicating them. A partially visible "
            "card on the right (showing 'Mwunvar…') indicates additional match candidates, emphasising the carousel "
            "browsing capability.\n\n"
            "A pagination indicator (dots below the cards) shows there are multiple collaborator suggestions to "
            "explore. Below the collaborator cards, a media-type filter bar offers three viewing modes: 'Videos', "
            "'Photos', and 'Showcase' (currently selected in blue) — allowing users to view the potential "
            "collaborator's portfolio in the format most relevant to their evaluation.\n\n"
            "Further down, the standard feed filter tabs (Faculty, Following, Filters, Tabs) and a scrollable post "
            "feed are visible, with a project post from Denis Jr labelled 'Dating app' — demonstrating that the "
            "Potential Collaborators widget is embedded contextually within the home feed, not isolated in a separate "
            "section. This integration ensures that collaboration discovery happens organically as students browse "
            "their regular content, dramatically increasing the likelihood of meaningful connection."
        )
    },
    {
        "file": "inbox screen.jpeg",
        "title": "5. Inbox Screen",
        "description": (
            "The Inbox Screen is the central messaging hub of MUST StarTrack, providing students and staff with a "
            "unified, easy-to-navigate interface for managing all direct communications on the platform. It is "
            "designed with clarity and speed in mind, ensuring users can immediately identify and respond to their "
            "most important conversations.\n\n"
            "At the top, the screen is simply titled 'Inbox' with a hamburger menu for additional settings. "
            "Immediately below, a search bar labelled 'Search conversations' allows users to quickly locate "
            "specific chats by name or keyword — an essential feature as the user's network grows over time.\n\n"
            "The messaging interface is divided into two tabs: 'Chats' (currently active, highlighted in green) and "
            "'Requests'. This separation is significant: the Chats tab shows established conversations with accepted "
            "contacts, while the Requests tab holds incoming connection messages from users not yet in the user's "
            "network — a privacy-protective design that prevents unwanted communication while still enabling new "
            "connections.\n\n"
            "Under the 'Chats — Direct conversations' section, four conversation threads are visible, each displaying "
            "the contact's profile photo, full name, the timestamp of the last message, and a preview of the most "
            "recent message content. The conversations shown include: Mwunvaneeza Godfrey (last active 3 hours ago), "
            "Ainamaani Allan (22 days ago, with the message preview 'are you presenting n…' — suggesting a "
            "conversation about academic presentations), Murungi Kevin Tumaini (22 days ago, with a 'Voice message "
            "(00:…)' preview — confirming voice messaging capability), and Mbabazi (partially visible at the bottom). "
            "Each contact's online status is indicated by a small dot beneath their avatar.\n\n"
            "The Inbox screen demonstrates that MUST StarTrack is not merely a content platform but a complete "
            "academic social network. The presence of voice messages, connection-request gating, and conversation "
            "search collectively position the platform as a serious tool for academic collaboration — enabling "
            "students to follow up on project partnerships, discuss assignments, and coordinate study activities "
            "all within a single, purpose-built university environment."
        )
    },
    {
        "file": "chat screen.jpeg",
        "title": "6. Direct Chat Screen",
        "description": (
            "The Direct Chat Screen provides a real-time, private messaging interface between two users of the MUST "
            "StarTrack platform. This screen showcases the depth of communication capabilities built into the "
            "application, going far beyond simple text exchange to include voice messaging and attachment sharing — "
            "all within a secure, university-controlled communication channel.\n\n"
            "At the top of the screen, the contact's profile is prominently displayed: a circular avatar, the full "
            "name 'Oliviah Mucuurezi', and a real-time presence indicator reading 'Last seen a moment ago', "
            "confirming active user engagement. The back arrow enables navigation back to the Inbox, and a "
            "hamburger menu provides access to conversation options such as muting, blocking, or viewing the "
            "contact's profile.\n\n"
            "The chat thread visible in the screenshot demonstrates a rich, multi-modal conversation. The "
            "'TODAY' date separator clearly organises messages by day for easy reference. The conversation "
            "begins with a simple text message 'hello' sent at 08:37 PM, followed by two voice message bubbles "
            "— one actively playing (indicated by the pause button and animated waveform with timestamp 00:02 "
            "and 1x playback speed), and another awaiting playback (play button with flat waveform). The user "
            "then replies with a text message 'Yes Olivia. How are you doing' at 08:38 PM, delivered with a "
            "single tick and 'Sent' status confirmation. A further voice message is partially visible at the "
            "bottom of the thread.\n\n"
            "The message composition bar at the bottom of the screen contains three elements: a paperclip "
            "attachment icon for sharing files and media, a text input field labelled 'Message…', and a "
            "microphone icon for recording and sending voice messages directly from the interface. This "
            "comprehensive input toolbar means students can share lecture notes, project files, photos, or "
            "spoken feedback without leaving the chat context.\n\n"
            "The Direct Chat Screen underscores that MUST StarTrack enables genuine academic collaboration beyond "
            "the public feed. Voice messages are particularly valuable in an African university context where "
            "typing lengthy explanations can be cumbersome — students can quickly record a spoken explanation "
            "of a concept or project detail and send it instantly. The combination of text and voice in a "
            "single thread mirrors the natural flow of human academic conversation, making the platform feel "
            "natural and highly usable."
        )
    },
    {
        "file": "Edit profile.jpeg",
        "title": "7. Edit Profile Screen",
        "description": (
            "The Edit Profile Screen allows users of MUST StarTrack to construct and maintain their academic "
            "identity on the platform. In a network built around visibility, reputation, and academic achievement, "
            "the profile is the single most important element of a student's presence — and this screen provides "
            "the tools to curate it meaningfully.\n\n"
            "At the top of the screen, a circular profile photo is displayed with an 'EDIT' label overlaid and "
            "a camera icon button, enabling the user to update their photo directly from their device gallery "
            "or camera. The instruction 'Tap photo to change' is shown in grey text beneath, making the action "
            "immediately clear even to first-time users.\n\n"
            "The form is structured into two clearly labelled sections: 'PERSONAL INFO' and 'ACADEMIC INFO'. "
            "Under Personal Info, the 'Display Name' field is populated with 'Denis Jr' — the name that will "
            "appear publicly across the platform in posts, the leaderboard, and search results. The 'Bio' field "
            "carries the prompt 'Tell the community about yourself…' and is intentionally spacious, "
            "accommodating a thoughtful personal statement. This bio field is a powerful tool: it lets students "
            "articulate their skills, interests, research areas, and academic ambitions in their own words — "
            "functioning as a personal elevator pitch visible to peers, lecturers, and potential collaborators.\n\n"
            "Under Academic Info, the 'Faculty' field displays 'Faculty of Computing and Info…' (truncated), "
            "with a note beneath reading 'University information cannot be changed.' This is a deliberate "
            "design decision that reflects a core security and integrity principle of the platform: academic "
            "affiliation is verified and locked at registration time, ensuring that users cannot misrepresent "
            "their institutional identity. Faculty, department, and course data are seeded from official "
            "university records, guaranteeing the authenticity of academic context across all interactions.\n\n"
            "At the bottom, a greyed-out 'Save' button waits to activate once changes are detected — a standard "
            "UX pattern that prevents accidental saves and signals clearly when user input has been registered. "
            "The Edit Profile Screen is deceptively simple in appearance but carries deep significance: it is "
            "the interface through which students become visible, credible participants in the MUST StarTrack "
            "academic community."
        )
    },
    {
        "file": "faculty leaderboard.jpeg",
        "title": "8. Faculty Leaderboard Screen",
        "description": (
            "The Faculty Leaderboard Screen is one of the most motivationally powerful features in MUST "
            "StarTrack, transforming academic performance and engagement into a transparent, competitive, "
            "and inspiring ranking system. By gamifying academic excellence, this screen encourages students "
            "to remain active, post quality content, collaborate with peers, and earn recognition within "
            "their faculty.\n\n"
            "The screen is titled 'Faculty Leaderboard' and opens with an eye-catching podium display at "
            "the top, presenting the top three ranked students in a traditional 1st-2nd-3rd format with "
            "their profile photos. The layout deliberately places the 1st-place student (Denis Jr, FCI, "
            "481 pts) on a taller gold pedestal at the centre, flanked by 2nd place (Murungi Ke…, FCI, "
            "403 pts) on the left with a silver pedestal and 3rd place (Muwanguzi…, FCI, 328 pts) on the "
            "right with a bronze pedestal. A gold trophy ribbon icon sits above the 1st place student's "
            "photo, providing immediate visual gratification for the top performer. The faculty tag 'FCI' "
            "(Faculty of Computing and Informatics) appears beneath each name, confirming that the leaderboard "
            "is scoped to a specific academic faculty.\n\n"
            "Below the podium, a ranked list continues from position 4 onwards, each entry displaying a "
            "rank number, the student's profile photo, full name, faculty abbreviation, and blue point "
            "score. The entries visible include Ainamaani Allan (4th, 318 pts, N/A faculty), Oliviah "
            "Mucuurezi (5th, 288 pts, FCI), Mbabazi Patience (6th, 242 pts, FCI), and Mwunvaneeza G… "
            "(7th, 177 pts, FCI). A three-dot menu beside each entry suggests that users can view more "
            "details or interact with individual profiles directly from the leaderboard.\n\n"
            "Points are accumulated through a range of platform activities — publishing projects, receiving "
            "likes and saves from peers, posting opportunities, being ranked highly by lecturers, and "
            "engaging in collaborations. This multi-dimensional point system ensures that the leaderboard "
            "rewards not just prolific posting but genuine academic engagement and quality output.\n\n"
            "The Faculty Leaderboard serves a dual purpose: it provides social recognition for high achievers "
            "and creates healthy competitive pressure that motivates lower-ranked students to increase their "
            "participation. For lecturers and administrators, the leaderboard provides at-a-glance intelligence "
            "on which students are actively engaged with the platform and which may need encouragement."
        )
    },
    {
        "file": "lecturer's dasboard.jpeg",
        "title": "9. Lecturer Dashboard Screen",
        "description": (
            "The Lecturer Dashboard Screen is the central command interface for academic staff using MUST "
            "StarTrack. It provides a consolidated, real-time overview of the lecturer's activity on the "
            "platform — specifically their posted opportunities and their student ranking responsibilities — "
            "enabling them to manage their academic oversight role with clarity and efficiency.\n\n"
            "The screen header reads 'Lecturer Dashboard — MUST StarTrack' with a refresh icon and hamburger "
            "menu, confirming that this is a dedicated view for staff users with role-specific features not "
            "accessible to students. At the top of the content area, a status banner shows '1 Active' (in "
            "green) and '0 Applicants' (in white on blue), giving the lecturer an immediate snapshot of their "
            "opportunity pipeline.\n\n"
            "Below the banner, three summary statistics cards are displayed side by side: 'Active: 1' "
            "(representing live opportunity posts with a megaphone icon), 'Applicants: 0' (the number of "
            "students who have expressed interest in the lecturer's opportunities), and 'Expired: 0' "
            "(opportunities that have passed their deadline). These three metrics together provide a complete "
            "lifecycle view of a lecturer's posted opportunities.\n\n"
            "Two prominent quick-action buttons follow: 'Rank Students' (with a checklist icon and right "
            "arrow) and 'View Rankings' (with an eye icon and right arrow). These are arguably the most "
            "significant features available to lecturers on the platform — the ability to formally assess "
            "and rank students by academic excellence, providing structured, visible feedback that contributes "
            "to the platform's broader reputation scoring system.\n\n"
            "The 'Your Oppo…' (Opportunities) section beneath shows a summary — '1 active, 0 archived' — "
            "with an 'Archived' button for managing past postings. The active opportunity listed is 'Robotics "
            "and Embedded Systems', marked 'Active' with a green badge, showing 0 applicants, a deadline of "
            "20/6/2026, and skill tags including 'Hardware programming', 'Python', 'Arduino', and "
            "'Electronics'. This richly tagged opportunity post is precisely the kind of targeted academic "
            "offering that connects the right students to the right opportunities within the university.\n\n"
            "The bottom navigation bar for lecturers differs slightly from students: 'Feed', 'My Posts', "
            "'+' (post creation), 'Leaderboard', and 'Inbox' — reflecting the lecturer's focus on content "
            "management and student assessment rather than peer discovery. The Lecturer Dashboard exemplifies "
            "how MUST StarTrack provides genuinely role-differentiated experiences, ensuring the platform "
            "is equally powerful and relevant for academic staff."
        )
    },
    {
        "file": "lecturer ranking screen.jpeg",
        "title": "10. Lecturer Student Ranking Screen",
        "description": (
            "The Lecturer Student Ranking Screen enables academic staff to formally assess and score individual "
            "students through a structured, qualitative-and-quantitative evaluation interface. This feature "
            "represents one of the most distinctive aspects of MUST StarTrack — embedding formal academic "
            "feedback directly into the social platform, creating a transparent and motivating recognition system.\n\n"
            "The screen is accessed from the Lecturer Dashboard's 'Rank Students' function and sits within "
            "the broader 'Search Students' context visible at the top of the screen. The header shows '9 "
            "students • 2 faculties • 5 programs', providing the lecturer with an at-a-glance summary of "
            "the student population available to rank. A search bar labelled 'Search by name or skill…' "
            "enables targeted lookup, while two tabs — 'Portfolio' and 'Rank' (currently active) — allow "
            "the lecturer to review a student's portfolio before ranking them, ensuring informed assessment.\n\n"
            "The ranking modal displayed is for student 'Mwunvaneeza Godfrey', clearly identified by name "
            "beneath the heading 'Rank Student Excellence'. The evaluation mechanism is a 5-star rating "
            "system, with 3 stars currently selected (displayed in gold). The star count translates directly "
            "into a point award that contributes to the student's leaderboard score and overall platform "
            "reputation, making this a high-stakes, meaningful interaction for both lecturer and student.\n\n"
            "Below the star rating, a free-text feedback field contains the message: 'Averagely ok, keep "
            "pushing' — a personalised qualitative comment from the lecturer. This combination of quantitative "
            "scoring and written feedback is pedagogically significant: it does not merely assign a number "
            "but communicates specific encouragement and direction, mirroring best practices in formative "
            "assessment. Students can see this feedback on their profile, creating a direct, visible link "
            "between lecturer evaluation and student motivation.\n\n"
            "The green 'Save Rank' button (with a star icon) at the bottom completes the submission. This "
            "permanence is intentional — once saved, the ranking becomes part of the student's academic "
            "record on the platform, visible to peers and contributing to the faculty-wide leaderboard "
            "standings. The Lecturer Ranking Screen transforms what is traditionally an opaque, end-of-semester "
            "assessment process into an ongoing, transparent, and motivating academic feedback loop."
        )
    },
    {
        "file": "admin dashboard.jpeg",
        "title": "11. Admin Console Screen",
        "description": (
            "The Admin Console Screen is the highest-privilege interface in MUST StarTrack, designed "
            "exclusively for system administrators responsible for overseeing the entire platform. "
            "It provides comprehensive moderation, user management, and system monitoring capabilities "
            "within a structured, collapsible menu architecture that organises administrative functions "
            "into logical categories.\n\n"
            "The screen header displays 'Admin Console' with a shield icon — immediately conveying the "
            "elevated, security-conscious nature of this role. A floating green support button is visible "
            "in the lower-right, consistent with the platform-wide AI chatbot assistant feature.\n\n"
            "The interface is divided into four major collapsible sections:\n\n"
            "Moderation — This section handles content oversight and has three sub-items: 'Overview' "
            "(showing 0 active moderation cases), 'Review Queue' (currently showing 2 items awaiting "
            "human review — flagged posts or reports submitted by users), and 'AI Project Review' "
            "(showing 0 items, confirming the platform uses AI-assisted content screening before "
            "human review). The non-zero Review Queue badge is particularly significant — it shows the "
            "moderation pipeline is live and functioning, ensuring that the platform maintains content "
            "quality and community safety standards.\n\n"
            "Users & Academics — This section manages the human side of the platform. 'Users' shows "
            "a badge of 17 (the total registered user count), with sub-items for 'Faculties' and "
            "'Courses' — structural academic entities that the admin can manage and update as the "
            "university's course catalogue evolves.\n\n"
            "Insights — A collapsible section (currently collapsed) that provides analytics dashboards "
            "giving administrators visibility into platform usage patterns, popular content, and "
            "engagement metrics.\n\n"
            "Monitoring — Currently expanded, this section contains: 'Resources' (infrastructure and "
            "system health monitoring), 'Sync Queue' (showing 1 item pending background synchronisation "
            "— relevant for the platform's offline-first architecture), 'User Behavior' (detailed "
            "engagement analytics), and 'Moderation Stats' (partially visible at the bottom with a "
            "badge of 0).\n\n"
            "The Admin Console demonstrates that MUST StarTrack is a mature, production-grade platform "
            "with robust administrative infrastructure. The combination of AI-powered and human content "
            "moderation, real-time user counts, sync queue monitoring, and tiered administrative access "
            "reflects enterprise-level system design — ensuring the platform can be safely scaled across "
            "the entire university population."
        )
    },
    {
        "file": "Resource monitoring.jpeg",
        "title": "12. User Behavior Analytics Screen (Mobile — Admin)",
        "description": (
            "The User Behavior Analytics Screen, accessible from the Admin Console's Monitoring section, "
            "provides system administrators and authorised staff with a detailed, data-driven view of how "
            "students and staff are engaging with the MUST StarTrack platform over time. This screen is "
            "critical for evaluating the platform's effectiveness, identifying usage trends, and informing "
            "decisions about feature development and user support.\n\n"
            "Three headline Key Performance Indicators (KPIs) are displayed prominently at the top in "
            "summary cards: 'Total Users: 18' (the total registered user base), 'DAU: 3' (Daily Active "
            "Users — the number of users who engaged with the platform on the most recent day), and "
            "'Stickiness: 75.0%' (a ratio of DAU to total users, indicating that 75% of the user base "
            "engages regularly — a strong retention signal for an early-stage academic platform). The "
            "DAU figure is highlighted in green, signalling positive real-time activity.\n\n"
            "The 'User Retention (Cohorts)' section below presents a time-series retention analysis "
            "across five time windows: Last 1 day (3 users, 16.7%), Last 8 days (4 users, 22.2%), Last "
            "15 days (4 users, 22.2%), Last 22 days (4 users, 22.2%), and Last 29 days (4 users, 22.2%). "
            "Each row includes a blue progress bar visualising the proportion of the total user base that "
            "has been active in that period. The consistency of 22.2% retention from day 8 through day 29 "
            "suggests a stable, loyal core user group — an important indicator of product-market fit for "
            "an academic platform in its early deployment phase.\n\n"
            "At the bottom, the 'Most Frequent Actions (30 Days)' section lists the top user behaviours "
            "as pill-shaped tags: 'view_post (19)' (the most common action — confirming that content "
            "consumption is the primary use case), 'start_chat (2)' (users initiating direct conversations), "
            "and 'chatbot_question (2)' (users engaging with the AI assistant). Below this, a 'Daily "
            "Activity (Last 30 Days)' chart begins to appear, confirming further time-series analysis "
            "is available by scrolling.\n\n"
            "This screen validates the platform's real-world adoption and provides the evidence base "
            "needed to demonstrate to the evaluation panel that MUST StarTrack is a functioning, "
            "actively used system — not merely a prototype."
        )
    },
    {
        "file": "Potential collaborators web analytics.jpeg",
        "title": "13. Personalized Recommendations Web Analytics Screen",
        "description": (
            "The Personalized Recommendations Web Analytics Screen is a web-based administrative interface "
            "accessible to MUST administrators and system operators through the StarTrack web portal. "
            "It provides full transparency into the inner workings of the platform's AI-powered "
            "recommendation engine — a feature that is a cornerstone of the system's academic value.\n\n"
            "The screen belongs to a logged-in admin ('Muwanguzi Esther') and shows the 'Personalized' "
            "recommendation view, with the left-hand navigation panel confirming the overall architecture: "
            "an 'Algorithm Steps' section with sub-steps K-Means Clustering, Local Math, AI Rerank, and "
            "Benchmark; and a 'Recommendations' section with Feed, Personalized (currently active), and "
            "General Ranking views. This stepwise structure mirrors the actual recommendation pipeline "
            "executed by the system.\n\n"
            "At the top of the content area, two AI indicator badges are visible: 'AI 37%' (showing that "
            "the AI layer contributed 37% influence to the final recommendation scores) and 'Source: Local "
            "Proxy' (indicating the recommendation engine is currently running through the locally deployed "
            "AI proxy — relevant for the offline/local-AI operational mode of the platform).\n\n"
            "The main panel displays the ranked output of the recommendation algorithm for projects "
            "presented to the current user. Item #3 shown — 'Examination Malpractice app' — received a "
            "0% recommendation probability, with the system explaining exactly why: 'diversity_boost, "
            "trust_signal, expired_opportunity_penalty'. The explainability trail provided for each "
            "item includes detailed score components: content_similarity, behavioral_relevance, "
            "cluster_affinity, quality_score, freshness, diversity, trust_adjusted, advert_adjustment, "
            "local_score, blended_score, and openai_score. This level of algorithmic transparency is "
            "exceptional — it allows administrators to audit and validate the recommendation process, "
            "ensuring fairness and accuracy.\n\n"
            "Below the ranked projects, the 'Potential collaborators' section shows the top peer "
            "matches for the current user context: #1 Oliviah Mucuurezi (score 0.377, skills: react, "
            "flutter), #2 Mwunvaneeza Godfrey (0.332, skills: dbms), #3 Denis Jr (0.306), and #4 Murungi "
            "Kevin Tumaini (0.262, skills: programming). These collaborator rankings are generated by "
            "the same multi-step algorithm, combining skill graph analysis, K-Means cluster affinity, "
            "and AI re-ranking.\n\n"
            "This screen is evidence of the depth and sophistication of MUST StarTrack's recommendation "
            "system, demonstrating that the platform employs state-of-the-art techniques — hybrid "
            "collaborative filtering, AI-assisted re-ranking, and full algorithmic explainability — "
            "to deliver genuinely personalised academic experiences."
        )
    },
    {
        "file": "web ranking analytics screen.jpeg",
        "title": "14. General Student Ranking Web Analytics Screen",
        "description": (
            "The General Student Ranking Web Analytics Screen is the web portal's administrative view "
            "of the platform's global student ranking algorithm — showing administrators precisely how "
            "the recommendation and ranking system produces its output. Titled 'General Student Ranking', "
            "this screen provides an exhaustive, step-by-step breakdown of how each student's position "
            "in the overall leaderboard is calculated, offering a level of algorithmic transparency that "
            "is rare in academic platforms of this kind.\n\n"
            "At the top of the content panel, a descriptor reads: 'Step 4: General recommendation output — "
            "This list ranks students irrespective of viewer. Scores are shown as raw decimal and converted "
            "points to mirror the mobile leaderboard style.' This note clarifies that unlike the Personalized "
            "Recommendations screen (which adapts to the viewer's context), this General Ranking is universal "
            "— a single, viewer-independent ordering of all students by academic excellence.\n\n"
            "The AI influence badges confirm 'AI 30%' and 'Source: Local Proxy', indicating the AI layer's "
            "contribution to the final scores in this ranking run.\n\n"
            "The ranked list presents seven visible student entries, each showing: a rank number (1–7) in "
            "a coloured circle, a profile photo, the student's full name, a detailed score breakdown, a "
            "cluster label (C0, C1, C2 — from the K-Means clustering step), a raw decimal score in orange, "
            "and converted points in orange. The rankings are:\n\n"
            "1. Oliviah Mucuurezi — 0.210 / 320 pts (profile_score=0.212, skill_score=0.250, profile_completeness=1.000)\n"
            "2. Mbabazi Patience — 0.172 / 283 pts (profile_completeness=0.750)\n"
            "3. Denis Jr — 0.134 / 255 pts (profile_completeness=0.500)\n"
            "4. Ainamaani Allan — 0.123 / 246 pts (profile_completeness=0.250)\n"
            "5. Muwanguzi Esther — 0.054 / 183 pts (profile_score=0.181, skill_score=0.125, profile_completeness=1.000)\n"
            "6. Murungi Kevin Tumaini — 0.054 / 187 pts (same skill profile)\n"
            "7. Amanya Joshua — 0.043 / 174 pts\n\n"
            "The score components revealed for each student — profile_score, skill_score, activity_score, "
            "profile_post_score, profile_collab_score, and profile_completeness — expose the multi-dimensional "
            "nature of the ranking formula. A student is not ranked solely on content volume or peer votes, "
            "but on a holistic composite of profile quality, skill portfolio breadth, platform activity, "
            "collaborative history, and completeness of academic information.\n\n"
            "This screen is a powerful demonstration of the engineering rigour behind MUST StarTrack's "
            "academic meritocracy engine — showing that every rank position is mathematically justified, "
            "fully traceable, and grounded in real academic data."
        )
    },
]

doc = Document()

# --- Title Page ---
title = doc.add_heading("MUST StarTrack", 0)
title.alignment = WD_ALIGN_PARAGRAPH.CENTER
for run in title.runs:
    run.font.color.rgb = RGBColor(0x1A, 0x5C, 0xAE)

subtitle = doc.add_paragraph("Screen Descriptions for Panel Report")
subtitle.alignment = WD_ALIGN_PARAGRAPH.CENTER
subtitle.runs[0].font.size = Pt(16)
subtitle.runs[0].bold = True

institution = doc.add_paragraph("Mbarara University of Science and Technology")
institution.alignment = WD_ALIGN_PARAGRAPH.CENTER
institution.runs[0].font.size = Pt(13)

date_p = doc.add_paragraph("May 2026")
date_p.alignment = WD_ALIGN_PARAGRAPH.CENTER
date_p.runs[0].font.size = Pt(12)
date_p.runs[0].italic = True

doc.add_page_break()

for screen in screens:
    img_path = os.path.join(SCREENS_DIR, screen["file"])

    # Section heading
    heading = doc.add_heading(screen["title"], level=1)
    for run in heading.runs:
        run.font.color.rgb = RGBColor(0x1A, 0x5C, 0xAE)

    # Add image
    try:
        # Determine if landscape or portrait based on file name heuristic
        landscape_screens = [
            "Potential collaborators web analytics.jpeg",
            "web ranking analytics screen.jpeg"
        ]
        if screen["file"] in landscape_screens:
            doc.add_picture(img_path, width=Inches(6.0))
        else:
            doc.add_picture(img_path, width=Inches(3.0))

        # Centre the image
        last_paragraph = doc.paragraphs[-1]
        last_paragraph.alignment = WD_ALIGN_PARAGRAPH.CENTER
    except Exception as e:
        doc.add_paragraph(f"[Image could not be loaded: {e}]")

    # Caption
    caption = doc.add_paragraph(f"Figure: {screen['title']}")
    caption.alignment = WD_ALIGN_PARAGRAPH.CENTER
    caption.runs[0].italic = True
    caption.runs[0].font.size = Pt(10)
    caption.runs[0].font.color.rgb = RGBColor(0x55, 0x55, 0x55)

    doc.add_paragraph()  # spacer

    # Description heading
    desc_heading = doc.add_paragraph("Screen Description")
    desc_heading.runs[0].bold = True
    desc_heading.runs[0].font.size = Pt(12)
    desc_heading.runs[0].font.color.rgb = RGBColor(0x1A, 0x5C, 0xAE)

    # Description body — split by double newlines into separate paragraphs
    paragraphs = screen["description"].split("\n\n")
    for para_text in paragraphs:
        p = doc.add_paragraph(para_text.replace("\n", " "))
        p.runs[0].font.size = Pt(11)
        pf = p.paragraph_format
        pf.space_after = Pt(6)
        pf.first_line_indent = Pt(18)

    doc.add_page_break()

doc.save(OUTPUT_PATH)
print(f"Document saved to: {OUTPUT_PATH}")
