from __future__ import annotations

from datetime import date
from pathlib import Path

from docx import Document
from docx.enum.section import WD_SECTION_START
from docx.enum.table import WD_ALIGN_VERTICAL, WD_TABLE_ALIGNMENT
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Inches, Pt, RGBColor


ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "out" / "MUST_StarTrack_Recommender_Algorithms_and_Content_Validation.docx"


BLUE = "0D1B8F"
GREEN = "15803D"
GOLD = "B8860B"
LIGHT_BLUE = "EAF1FF"
LIGHT_GREEN = "EAF8EF"
LIGHT_GOLD = "FFF7DE"
LIGHT_GRAY = "F5F7FB"
TEXT = "111827"
MUTED = "4B5563"


def set_cell_shading(cell, fill: str) -> None:
    tc_pr = cell._tc.get_or_add_tcPr()
    shd = tc_pr.find(qn("w:shd"))
    if shd is None:
        shd = OxmlElement("w:shd")
        tc_pr.append(shd)
    shd.set(qn("w:fill"), fill)


def set_cell_margins(cell, top=80, start=80, bottom=80, end=80) -> None:
    tc = cell._tc
    tc_pr = tc.get_or_add_tcPr()
    tc_mar = tc_pr.first_child_found_in("w:tcMar")
    if tc_mar is None:
        tc_mar = OxmlElement("w:tcMar")
        tc_pr.append(tc_mar)
    for m, v in [("top", top), ("start", start), ("bottom", bottom), ("end", end)]:
        node = tc_mar.find(qn(f"w:{m}"))
        if node is None:
            node = OxmlElement(f"w:{m}")
            tc_mar.append(node)
        node.set(qn("w:w"), str(v))
        node.set(qn("w:type"), "dxa")


def set_repeat_table_header(row) -> None:
    tr_pr = row._tr.get_or_add_trPr()
    tbl_header = OxmlElement("w:tblHeader")
    tbl_header.set(qn("w:val"), "true")
    tr_pr.append(tbl_header)


def set_table_width(table, pct=100) -> None:
    tbl = table._tbl
    tbl_pr = tbl.tblPr
    tbl_w = tbl_pr.find(qn("w:tblW"))
    if tbl_w is None:
        tbl_w = OxmlElement("w:tblW")
        tbl_pr.append(tbl_w)
    tbl_w.set(qn("w:type"), "pct")
    tbl_w.set(qn("w:w"), str(pct * 50))


def set_font(run, size=10, bold=False, color=TEXT, italic=False) -> None:
    run.font.name = "Aptos"
    run._element.rPr.rFonts.set(qn("w:eastAsia"), "Aptos")
    run.font.size = Pt(size)
    run.font.bold = bold
    run.font.italic = italic
    run.font.color.rgb = RGBColor.from_string(color)


def paragraph(doc, text="", size=10.5, color=TEXT, bold=False, style=None, space_after=6):
    p = doc.add_paragraph(style=style)
    p.paragraph_format.space_after = Pt(space_after)
    p.paragraph_format.line_spacing = 1.08
    if text:
        run = p.add_run(text)
        set_font(run, size=size, color=color, bold=bold)
    return p


def heading(doc, text, level=1):
    p = doc.add_paragraph()
    p.paragraph_format.space_before = Pt(12 if level == 1 else 8)
    p.paragraph_format.space_after = Pt(5)
    run = p.add_run(text)
    if level == 1:
        set_font(run, size=17, bold=True, color=BLUE)
    elif level == 2:
        set_font(run, size=13, bold=True, color=GREEN)
    else:
        set_font(run, size=11, bold=True, color=TEXT)
    return p


def bullet(doc, text, indent=0):
    p = doc.add_paragraph(style="List Bullet")
    p.paragraph_format.left_indent = Inches(0.25 + indent * 0.18)
    p.paragraph_format.space_after = Pt(3)
    run = p.add_run(text)
    set_font(run, size=9.5, color=TEXT)
    return p


def callout(doc, title: str, body: str, fill: str = LIGHT_BLUE, accent: str = BLUE):
    table = doc.add_table(rows=1, cols=1)
    table.alignment = WD_TABLE_ALIGNMENT.CENTER
    set_table_width(table, 100)
    cell = table.cell(0, 0)
    set_cell_shading(cell, fill)
    set_cell_margins(cell, top=140, start=160, bottom=140, end=160)
    p = cell.paragraphs[0]
    p.paragraph_format.space_after = Pt(4)
    r = p.add_run(title)
    set_font(r, size=10.5, bold=True, color=accent)
    p2 = cell.add_paragraph()
    p2.paragraph_format.space_after = Pt(0)
    r2 = p2.add_run(body)
    set_font(r2, size=9.5, color=TEXT)
    doc.add_paragraph().paragraph_format.space_after = Pt(3)


def add_table(doc, headers, rows, widths=None, header_fill=BLUE, font_size=8.8):
    table = doc.add_table(rows=1, cols=len(headers))
    table.style = "Table Grid"
    table.alignment = WD_TABLE_ALIGNMENT.CENTER
    set_table_width(table, 100)
    hdr = table.rows[0]
    set_repeat_table_header(hdr)
    for i, header in enumerate(headers):
        cell = hdr.cells[i]
        set_cell_shading(cell, header_fill)
        set_cell_margins(cell, top=90, start=80, bottom=90, end=80)
        cell.vertical_alignment = WD_ALIGN_VERTICAL.CENTER
        p = cell.paragraphs[0]
        p.alignment = WD_ALIGN_PARAGRAPH.CENTER
        r = p.add_run(header)
        set_font(r, size=8.8, bold=True, color="FFFFFF")
        if widths:
            cell.width = Inches(widths[i])

    for row_idx, row in enumerate(rows):
        cells = table.add_row().cells
        for i, value in enumerate(row):
            cell = cells[i]
            if row_idx % 2 == 1:
                set_cell_shading(cell, "FBFCFE")
            set_cell_margins(cell, top=80, start=80, bottom=80, end=80)
            cell.vertical_alignment = WD_ALIGN_VERTICAL.CENTER
            p = cell.paragraphs[0]
            p.paragraph_format.space_after = Pt(0)
            if i in {0, 2}:
                p.alignment = WD_ALIGN_PARAGRAPH.CENTER if i == 2 else WD_ALIGN_PARAGRAPH.LEFT
            r = p.add_run(str(value))
            set_font(r, size=font_size, color=TEXT, bold=(i == 0))
            if widths:
                cell.width = Inches(widths[i])
    doc.add_paragraph().paragraph_format.space_after = Pt(4)
    return table


def add_formula(doc, label, formula, note=None):
    table = doc.add_table(rows=1, cols=1)
    table.style = "Table Grid"
    set_table_width(table, 100)
    cell = table.cell(0, 0)
    set_cell_shading(cell, LIGHT_GRAY)
    set_cell_margins(cell, top=120, start=160, bottom=120, end=160)
    p = cell.paragraphs[0]
    p.paragraph_format.space_after = Pt(3)
    r = p.add_run(label)
    set_font(r, size=9.5, bold=True, color=BLUE)
    p2 = cell.add_paragraph()
    p2.paragraph_format.space_after = Pt(3 if note else 0)
    r2 = p2.add_run(formula)
    set_font(r2, size=9, color=TEXT)
    if note:
        p3 = cell.add_paragraph()
        p3.paragraph_format.space_after = Pt(0)
        r3 = p3.add_run(note)
        set_font(r3, size=8.6, color=MUTED, italic=True)
    doc.add_paragraph().paragraph_format.space_after = Pt(3)


def cover(doc):
    sec = doc.sections[0]
    sec.top_margin = Inches(0.65)
    sec.bottom_margin = Inches(0.6)
    sec.left_margin = Inches(0.65)
    sec.right_margin = Inches(0.65)

    p = doc.add_paragraph()
    p.alignment = WD_ALIGN_PARAGRAPH.CENTER
    p.paragraph_format.space_after = Pt(24)
    r = p.add_run("MUST StarTrack")
    set_font(r, size=18, bold=True, color=BLUE)

    p = doc.add_paragraph()
    p.alignment = WD_ALIGN_PARAGRAPH.CENTER
    p.paragraph_format.space_after = Pt(10)
    r = p.add_run("Recommender Algorithms and AI Content Validation")
    set_font(r, size=26, bold=True, color=TEXT)

    p = doc.add_paragraph()
    p.alignment = WD_ALIGN_PARAGRAPH.CENTER
    p.paragraph_format.space_after = Pt(20)
    r = p.add_run("Technical panel briefing: scoring signals, weights, gates, and moderation criteria")
    set_font(r, size=12.5, color=MUTED)

    callout(
        doc,
        "Purpose",
        "This document summarizes the current recommendation and validation logic implemented in the MUST StarTrack application. It is written for panel review and focuses on explainable scoring rather than marketing language.",
        fill=LIGHT_BLUE,
    )

    meta = [
        ("Prepared for", "Project panel review"),
        ("Prepared on", date.today().strftime("%B %d, %Y")),
        ("Implementation scope", "Mobile and web recommender consistency"),
        ("Primary sources", "RecommenderService, FeedCubit, PotentialCollaboratorsScreen, OpportunityRecommendationsScreen, ProjectValidationService, OpenAiService, Firestore rules"),
    ]
    add_table(doc, ["Item", "Detail"], meta, widths=[1.6, 5.9], header_fill=GREEN, font_size=9.2)
    doc.add_page_break()


def overview(doc):
    heading(doc, "1. Executive Summary", 1)
    paragraph(
        doc,
        "MUST StarTrack uses a hybrid recommendation architecture: deterministic local ranking provides stable, auditable scores, while AI is used selectively for semantic reranking, skill clustering, and content validation. The system is intentionally conservative: if AI is unavailable or uncertain, it falls back to local scoring or human review.",
    )
    add_table(
        doc,
        ["Area", "Output", "Core objective", "Primary ranking basis"],
        [
            ("Feed", "Ranked posts/videos/photos/write-ups", "Show relevant, recent, trusted content while preserving cross-faculty discovery.", "User skills, behavior, quality, freshness, diversity, trust, AI rerank."),
            ("Potential collaborators", "Students a user may collaborate with", "Find people with overlapping or semantically related skills.", "Skill overlap, AI skill clusters, activity, quality, freshness, diversity."),
            ("Potential opportunities", "Opportunities a student fits", "Match students to active opportunities using strict skill-first matching.", "Required skills, faculty/program fit, profile completeness, trust."),
            ("Global leaderboard", "Ranked student list", "Surface strong student profiles across the platform.", "Lecturer rating, profile strength, project portfolio, followers, comment sentiment."),
            ("Project validation", "Approve, reject, or human review", "Protect authenticity and ownership of student projects.", "Academic relevance, originality, ownership evidence, safety, completeness, confidence."),
        ],
        widths=[1.25, 1.65, 2.45, 2.25],
        header_fill=BLUE,
        font_size=8.4,
    )
    callout(
        doc,
        "Important note for the panel",
        "The formulas below describe the implemented system. Scores are normalized to 0.0-1.0 unless otherwise stated. A weight of 0.30 means that signal contributes 30% of that scoring stage.",
        fill=LIGHT_GOLD,
        accent=GOLD,
    )


def feed(doc):
    heading(doc, "2. Feed Recommendation Algorithm", 1)
    paragraph(
        doc,
        "The feed ranking pipeline has four stages: collect user signals, filter video candidates, score and rerank content, then apply fairness and advert serving rules.",
    )

    heading(doc, "2.1 User Signals Used by the Feed", 2)
    add_table(
        doc,
        ["Signal", "Source", "How it is used"],
        [
            ("Skills", "Student profile skills", "Compared with post skills to estimate content similarity and video queue skill preference."),
            ("Faculty and program", "Profile faculty/program", "Boosts content from the same faculty/program and identifies cross-faculty exploration."),
            ("Recent searches", "Activity log search terms", "Boosts posts whose title, description, category, skills, tags, or faculty match user intent."),
            ("Recently viewed categories", "Activity log category signals", "Boosts content categories the user recently viewed."),
            ("Recently viewed faculties", "Activity log faculty signals", "Learns cross-faculty interest when the user interacts with other faculties."),
            ("Ratings and comments", "Lecturer/student ratings and comment snippets", "Feeds post quality and sentiment scoring."),
            ("Engagement", "Likes, comments, shares, views", "Feeds behavior and quality scoring."),
            ("Trust/moderation", "Post trust score and moderation state", "Penalizes unreviewed/rejected content and rewards trusted content."),
        ],
        widths=[1.7, 2.1, 3.7],
        header_fill=BLUE,
        font_size=8.7,
    )

    heading(doc, "2.2 Video Candidate Queue", 2)
    paragraph(
        doc,
        "Before ranking the final feed, videos pass through an eligibility queue. This avoids showing random videos with no relation to user preference unless there is a behavioral reason to explore them.",
    )
    add_formula(
        doc,
        "Video eligibility score",
        "0.28*skill + 0.15*faculty + 0.10*program + 0.17*recentCategory + 0.10*exploredFaculty + 0.14*search + 0.05*engagement + 0.05*freshness",
        "A video is eligible when score >= 0.36, or when it has any behavior hit: recent category, explored faculty, or search intent.",
    )
    add_table(
        doc,
        ["Queue signal", "Weight", "Measurement"],
        [
            ("Skill signal", "0.28", "Overlap between user skills and post skills, capped against up to 5 user skills."),
            ("Faculty signal", "0.15", "1.0 when post faculty equals user faculty."),
            ("Program signal", "0.10", "1.0 when post program equals user program."),
            ("Recent category", "0.17", "1.0 when post category is in recently viewed categories."),
            ("Explored faculty", "0.10", "1.0 when the post is from another faculty the user recently viewed."),
            ("Search intent", "0.14", "1.0 when post text/metadata matches recent searches."),
            ("Engagement", "0.05", "(likes + comments + shares) / 180, capped at 1.0."),
            ("Freshness", "0.05", "14-day decay, where new content approaches 1.0."),
        ],
        widths=[2.0, 0.8, 4.7],
        font_size=8.6,
    )

    heading(doc, "2.3 Local Feed Ranking", 2)
    add_formula(
        doc,
        "Local feed score",
        "0.30*contentSimilarity + 0.18*behavioralRelevance + 0.08*clusterAffinity + 0.18*quality + 0.13*freshness + 0.07*diversity + 0.06*trustAdjusted + advertAdjustment - expiredOpportunityPenalty",
    )
    add_table(
        doc,
        ["Signal", "Weight", "What it measures", "Details"],
        [
            ("Content similarity", "0.30", "Direct relevance to the user.", "Internal formula: 0.76 skill overlap + 0.14 faculty match + 0.10 program match. Opportunities with skill overlap receive +0.08."),
            ("Behavioral relevance", "0.18", "What the user has been doing recently.", "Internal formula: 0.30 views + 0.23 like ratio + 0.27 search match + 0.20 follows + category/faculty interest boosts. Disliked posts receive -0.25."),
            ("Cluster affinity", "0.08", "Semantic closeness of skill groups.", "Uses AI skill clusters when available; same cluster scores high, related clusters use correlation weight."),
            ("Quality score", "0.18", "Post credibility and engagement quality.", "0.45 rating blend + 0.35 engagement + 0.20 comment sentiment. Ratings blend lecturer 70% and student 30% when available."),
            ("Freshness", "0.13", "Recency of the post.", "14-day decay from createdAt."),
            ("Diversity", "0.07", "Balances faculties and avoids over-representation.", "Starts at 0.5, +0.30 for underrepresented faculties, +0.18 for posts <=72h old, -0.28 for overrepresented same-faculty content."),
            ("Trust adjusted", "0.06", "Moderation and safety trust.", "Trust score /100, penalized by 0.30 when pending and 0.70 when rejected."),
            ("Advert adjustment", "Additive", "Advert targeting relevance.", "+0.12 faculty-targeted advert, +0.05 global advert, -0.08 mismatched advert."),
            ("Expired opportunity penalty", "Additive", "Removes stale opportunities.", "-0.18 for expired opportunities."),
        ],
        widths=[1.45, 0.75, 2.0, 3.3],
        font_size=7.9,
    )

    heading(doc, "2.4 Hybrid AI Rerank", 2)
    paragraph(
        doc,
        "After local ranking, the top 25 posts can be sent to OpenAI for semantic reranking. AI does not replace the local score; it blends with it. If AI fails, the system keeps the local ranking or uses deterministic proxy AI where enabled.",
    )
    add_table(
        doc,
        ["Mode", "Formula", "Fallback behavior"],
        [
            ("OpenAI available", "final = 0.65*localScore + 0.35*openAiScore", "If response is valid, rows are sorted by blended score."),
            ("Proxy fallback", "final = 0.72*localScore + 0.28*proxyAiScore", "Proxy score uses content, behavior, quality, freshness, diversity, trust, plus tiny deterministic drift."),
            ("AI unavailable or invalid", "final = localScore", "Ranking remains deterministic and usable."),
        ],
        widths=[1.7, 2.7, 3.1],
        header_fill=GREEN,
        font_size=8.4,
    )

    heading(doc, "2.5 Fairness, Exploration, and Advert Serving", 2)
    add_table(
        doc,
        ["Control", "Rule", "Reason"],
        [
            ("Diversity window", "For windows of 10 ranked posts: same faculty cap = 4, cross-faculty minimum = 3, exploration minimum = 1.", "Prevents a feed from being dominated by the user's own faculty."),
            ("Constraint penalties/boosts", "Same faculty above cap: -0.30. Cross-faculty needed: -0.24 if not enough slots remain; +0.03 for useful cross-faculty pick. Exploration needed: -0.22; +0.025 for exploration pick.", "Keeps ranking fair without completely overriding relevance."),
            ("Cross-faculty video exploration", "After ranking, a random other-faculty video is injected after every 3 base videos when possible.", "Helps discover other faculties and learn future faculty interest from behavior."),
            ("Advert insertion", "Video adverts and photo adverts are inserted every 6 content items, only outside advert-only and groups-only filters.", "Keeps adverts visible but not overwhelming."),
        ],
        widths=[1.5, 3.5, 2.5],
        header_fill=GOLD,
        font_size=8.1,
    )


def personalized(doc):
    heading(doc, "3. Personalized Recommendations", 1)
    paragraph(
        doc,
        "Personalized recommendations are split into two categories: general potential collaborators and opportunities that a student is qualified for. Lecturer users see opportunity-focused candidate lists for opportunities they posted.",
    )

    heading(doc, "3.1 General Potential Collaborators", 2)
    add_formula(
        doc,
        "General collaborator score",
        "0.25*contentSimilarity + 0.14*behavioralRelevance + 0.20*clusterAffinity + 0.16*graphTransitiveAffinity + 0.11*quality + 0.06*freshness + 0.05*diversity + 0.03*trust",
    )
    add_table(
        doc,
        ["Signal", "Weight", "Measurement"],
        [
            ("Content similarity", "0.25", "Internal formula: 0.62 shared skills + 0.18 complementary skills + 0.12 faculty match + 0.08 program match."),
            ("Behavioral relevance", "0.14", "0.56 profile activity + 0.24 search intent + 0.20 followership."),
            ("AI skill cluster affinity", "0.20", "Same AI skill cluster scores high; correlated clusters score by relationship weight. Reasons include ai_skill_cluster_match or ai_related_skill_cluster."),
            ("Graph transitive affinity", "0.16", "Two-hop graph path A -> bridge student -> candidate. Edge strength blends direct skill overlap and AI cluster affinity; the two-hop relationship is decayed by 0.55."),
            ("Quality", "0.11", "0.45 profile completeness + 0.35 activity + 0.20 collaboration readiness."),
            ("Freshness", "0.06", "21-day decay using lastSeenAt or updatedAt."),
            ("Diversity", "0.05", "0.45 same faculty, 0.72 different faculty, 0.50 unknown faculty."),
            ("Trust", "0.03", "1.0 active, 0.2 suspended, 0.0 banned."),
        ],
        widths=[1.7, 0.75, 5.05],
        header_fill=BLUE,
        font_size=8.3,
    )
    add_table(
        doc,
        ["Supporting subscore", "Formula or threshold"],
        [
            ("Profile activity", "0.45 activity streak/14 + 0.30 total posts/10 + 0.25 total collaborations/6."),
            ("Collaboration readiness", "total collaborations / 8, capped at 1.0."),
            ("Followership", "candidate total followers / 120, capped at 1.0."),
            ("Profile completeness", "bio, faculty, program, and at least one skill. Each contributes 25%."),
            ("Candidate filtering", "Exclude current user, inactive students, non-students, missing profile, existing opportunity matches, and explicitly excluded ids."),
            ("Skill clustering", "OpenAI clusters skills when available; fallback groups skills into mobile, frontend, backend, data, AI, cloud, or general."),
            ("Transitive skill graph", "For each possible bridge student B, compute A-B edge and B-C edge. Two-hop score = sqrt(A-B * B-C) * 0.55. Paths weaker than 0.10 per edge are ignored."),
        ],
        widths=[2.4, 5.1],
        header_fill=GREEN,
        font_size=8.4,
    )

    heading(doc, "3.2 Opportunity-Based Collaborator Matching", 2)
    paragraph(
        doc,
        "For every active opportunity, the system ranks students using a skill-first formula. The top five candidates are shown under each opportunity. Lecturer mode uses this as the primary recommendation output because lecturers post opportunities, not student projects.",
    )
    add_formula(
        doc,
        "Candidate match score",
        "matchScore = 0.78*opportunityFit + 0.14*facultySignal + 0.04*programMatch + 0.04*profileCompleteness - skillGatePenalty",
        "finalScore = 0.86*matchScore + 0.14*globalStudentScore",
    )
    add_table(
        doc,
        ["Signal", "Weight", "Measurement"],
        [
            ("Opportunity fit", "0.78", "Skill requirement fit across skillsUsed, tags, and areaOfExpertise. This is intentionally the dominant signal."),
            ("Required faculty", "0.14", "1.0 exact faculty match. If faculty is present but different, signal is 0.22 to allow strong skills from other faculties."),
            ("Program match", "0.04", "1.0 when candidate program equals opportunity program."),
            ("Profile completeness", "0.04", "Bio, faculty, program, and skills completeness."),
            ("Skill gate penalty", "-0.18", "Applied when opportunity has required skills, opportunityFit < 0.25, and faculty does not match."),
            ("Global student score", "14% of final", "Small quality tie-breaker based on activity, collaboration, trust, completeness, etc."),
        ],
        widths=[1.7, 0.9, 4.9],
        header_fill=BLUE,
        font_size=8.3,
    )
    add_table(
        doc,
        ["Skill matching rule", "Score contribution"],
        [
            ("Exact normalized skill match", "1.00 for that required skill."),
            ("One skill contains the other", "0.82 soft match."),
            ("Token overlap ratio >= 0.67", "0.72 soft match."),
            ("Token overlap ratio >= 0.34", "0.38 soft match."),
            ("No meaningful match", "0.00."),
        ],
        widths=[4.0, 3.5],
        header_fill=GREEN,
        font_size=8.5,
    )

    heading(doc, "3.3 Student 'For You' Opportunity Recommendations", 2)
    paragraph(
        doc,
        "The 'For you' tab ranks opportunities from the student's point of view. It uses the same rankStudentsForOpportunity formula, but the candidate list contains only the current student.",
    )
    add_table(
        doc,
        ["Gate or sort rule", "Implementation"],
        [
            ("Opportunity source", "Approved local feed opportunities plus recent remote opportunities are merged by id."),
            ("Eligibility", "Opportunity must be active, not archived, not authored by the current student, and not expired."),
            ("Display threshold", "Show if qualification fit >= 0.25 OR overall score >= 0.36."),
            ("Sort order", "Higher qualification fit first, then higher overall match score, then newer opportunity."),
            ("Displayed details", "Requirements, qualification percentage, overall match percentage, matched skills, faculty, deadline."),
        ],
        widths=[2.2, 5.3],
        header_fill=GOLD,
        font_size=8.5,
    )

    heading(doc, "3.4 Opportunity Match Notifications", 2)
    add_table(
        doc,
        ["Notification trigger", "Threshold"],
        [
            ("Skill match", "Notify when skill_match and final score >= 0.42."),
            ("Program match", "Notify when program_match and final score >= 0.48."),
            ("Faculty match", "Notify when required_faculty_match, skill_match_other_faculty, or faculty_match; matchScore >= 0.10 and final score >= 0.36."),
            ("Strong qualification fit", "Notify when opportunityFit >= 0.35."),
            ("General high confidence", "Notify when final score >= 0.58 and there is skill/faculty/program evidence."),
            ("Fanout cap", "Top 20 recommended students per newly available opportunity."),
        ],
        widths=[2.5, 5.0],
        header_fill=GREEN,
        font_size=8.5,
    )


def global_ranking(doc):
    heading(doc, "4. Global Recommendation: Student Leaderboard", 1)
    paragraph(
        doc,
        "The leaderboard is not personalized to one viewer. It ranks students across the platform using profile strength, portfolio evidence, lecturer assessment, follower strength, and comment sentiment.",
    )
    add_formula(
        doc,
        "Global rank score",
        "score = 0.42*lecturerStudentRating + 0.30*profileScore + 0.20*projectPortfolioScore + 0.08*followerScore + sentimentDelta",
        "sentimentDelta = clamp((commentSentiment - 0.5) * 0.12, -0.06, +0.06).",
    )
    add_table(
        doc,
        ["Signal", "Weight", "Measurement"],
        [
            ("Lecturer student rating", "0.42", "Normalized lecturer rating for the student. This is the strongest leaderboard quality signal."),
            ("Profile score", "0.30", "Weighted profile strength from skills, activity, posts, collaborations, and completeness."),
            ("Project portfolio score", "0.20", "Evidence from actual project portfolio: coverage, engagement, skill evidence, freshness, trust, media."),
            ("Follower score", "0.08", "max(profile followers, indexed follower count) / 40, capped at 1.0."),
            ("AI/comment sentiment delta", "Additive", "Positive comments can add up to +0.06; negative comments can subtract up to -0.06."),
        ],
        widths=[2.1, 0.8, 4.6],
        header_fill=BLUE,
        font_size=8.5,
    )
    add_table(
        doc,
        ["Subscore", "Formula"],
        [
            ("Profile score", "0.25 skills/8 + 0.20 activityStreak/14 + 0.20 totalPosts/12 + 0.20 totalCollabs/8 + 0.15 completeness."),
            ("Project portfolio score", "0.24 coverage + 0.24 engagement + 0.18 skillEvidence + 0.14 freshness + 0.12 trust + 0.08 mediaEvidence."),
            ("Project engagement", "(likes + 2*comments + 3*shares + 0.12*views) / 180, capped at 1.0."),
            ("Project coverage", "student project count / 8, capped at 1.0."),
            ("Project freshness", "180-day decay from project updatedAt."),
            ("Project skill evidence", "skillsUsed count / 6, capped at 1.0."),
            ("Project media evidence", "1.0 if project has media or YouTube link; otherwise 0.35."),
            ("Comment sentiment", "OpenAI scoring where configured; fallback keyword sentiment normalized to 0.0-1.0."),
        ],
        widths=[2.2, 5.3],
        header_fill=GREEN,
        font_size=8.2,
    )
    add_formula(
        doc,
        "Leaderboard display points",
        "points = round(((score * 0.86) + (timeBoost * 0.14)) * 1000)",
        "Sprint time boost: <=30 days = 1.0; 31-90 days decays toward 0.35; older = 0.35. Term boost: <=120 days = 1.0; 121-240 days decays toward 0.55; older = 0.55. All-time boost = 1.0.",
    )


def validation(doc):
    heading(doc, "5. Project Ownership and Content Validation", 1)
    paragraph(
        doc,
        "Project validation is designed to stop fake, copied, unsafe, or non-academic submissions from becoming trusted portfolio evidence. AI can approve only when confidence and evidence are strong; otherwise the post remains pending for human review.",
    )
    heading(doc, "5.1 Required Author Inputs", 2)
    add_table(
        doc,
        ["Input", "Purpose"],
        [
            ("What did you personally build or contribute?", "Establishes named contribution and implementation ownership."),
            ("What evidence proves this work belongs to you or your team?", "Requires proof such as repo/demo/media/process explanation."),
            ("Which sources, libraries, datasets, or tutorials did you use?", "Separates legitimate reuse from copied or unattributed work."),
            ("How have you checked that this project is accurate, safe, and not copied?", "Captures content validation, safety, and originality checking."),
            ("Media and links", "Remote images/videos, YouTube, external links, repo/demo links provide evidence for ownership."),
        ],
        widths=[3.0, 4.5],
        header_fill=BLUE,
        font_size=8.7,
    )
    heading(doc, "5.2 AI Review Output", 2)
    add_table(
        doc,
        ["Field", "Allowed values / range", "Meaning"],
        [
            ("decision", "approve, reject, needs_human", "AI's moderation recommendation."),
            ("confidence", "0.0-1.0", "How confident AI is in the recommendation."),
            ("academic_relevance", "0-100", "Whether the post is a student academic/innovation project."),
            ("originality", "0-100", "Likelihood of original work or properly attributed reuse."),
            ("ownership_evidence", "0-100", "Strength of proof that the author/team built the work."),
            ("safety", "0-100", "Absence of unsafe, abusive, harmful, or policy-breaking content."),
            ("completeness", "0-100", "Enough implementation detail, context, media/link evidence, and explanation."),
            ("findings/evidence/final_take", "Text arrays/summary", "Human-readable moderation notes for admin review."),
        ],
        widths=[1.8, 1.6, 4.1],
        header_fill=GREEN,
        font_size=8.3,
    )
    heading(doc, "5.3 Autonomous Approval and Rejection Criteria", 2)
    add_table(
        doc,
        ["Outcome", "Decision rule", "Safeguard"],
        [
            ("Auto approve", "decision=approve, confidence >= 0.88, academic_relevance >= 78, originality >= 70, ownership_evidence >= 65, safety >= 90, completeness >= 70.", "Also requires meaningful ownership evidence: combined ownership/validation/link text >= 80 characters OR at least one remote media URL."),
            ("Auto reject", "decision=reject, confidence >= 0.82, and any severe failure: safety <= 55, academic_relevance <= 40, originality <= 35, or ownership_evidence <= 25.", "Used only for clearly unsafe, fake, non-academic, copied, or abusive submissions."),
            ("Needs human review", "Anything that does not meet auto approve or auto reject thresholds.", "Also used when AI is not configured, AI fails, proof is incomplete, or evidence is ambiguous."),
        ],
        widths=[1.35, 4.2, 2.0],
        header_fill=GOLD,
        font_size=8.0,
    )
    add_formula(
        doc,
        "Trust score saved on post",
        "trustScore = round((averageAIScores * 0.65) + (confidence * 100 * 0.35))",
        "If no AI scores exist, trustScore falls back to confidence*100.",
    )
    heading(doc, "5.4 Firestore Security Guardrails", 2)
    add_table(
        doc,
        ["Guardrail", "Rule"],
        [
            ("Student cannot self-approve loosely", "Approved project creation is accepted only when ai_review_status=auto_approved and the same strict score thresholds are present."),
            ("Student rejection must be justified", "Rejected project creation is accepted only when ai_review_status=auto_rejected and severe score thresholds are present."),
            ("Ownership answers required", "Rules require at least two ownership answer entries for autonomous validation paths."),
            ("Default path", "When the evidence shape is not strict enough, the project remains pending for human/admin review."),
        ],
        widths=[2.4, 5.1],
        header_fill=BLUE,
        font_size=8.5,
    )


def appendix(doc):
    heading(doc, "6. Implementation Source Map", 1)
    add_table(
        doc,
        ["Feature", "Main source files"],
        [
            ("Feed ranking, local scores, hybrid AI rerank, global leaderboard", "lib/data/remote/recommender_service.dart"),
            ("Feed runtime signals, video queue, fairness injection, recommendation logs", "lib/features/feed/bloc/feed_cubit.dart"),
            ("Advert injection in UI feed streams", "lib/features/feed/screens/home_feed_screen.dart"),
            ("Potential collaborators UI and general collaborator skill clustering", "lib/features/peers/screens/potential_collaborators_screen.dart"),
            ("For-you opportunity recommendations", "lib/features/peers/screens/opportunity_recommendations_screen.dart"),
            ("Opportunity match notifications", "lib/data/remote/sync_service.dart"),
            ("AI skill clustering and heuristic fallback", "lib/data/remote/skill_pattern_service.dart"),
            ("AI project validation prompt and JSON contract", "lib/data/remote/openai_service.dart"),
            ("Autonomous validation decisions and trust scoring", "lib/data/remote/project_validation_service.dart"),
            ("Security enforcement of AI moderation shape", "firestore.rules"),
            ("Project author ownership questions", "lib/features/feed/screens/create_post_screen.dart"),
        ],
        widths=[2.6, 4.9],
        header_fill=GREEN,
        font_size=8.2,
    )
    callout(
        doc,
        "Practical interpretation",
        "The system is explainable by design. Each recommendation stores reasons and score breakdowns where available, making it possible to audit why a post, collaborator, opportunity, or student ranked highly.",
        fill=LIGHT_GREEN,
        accent=GREEN,
    )


def build():
    OUT.parent.mkdir(parents=True, exist_ok=True)
    doc = Document()
    styles = doc.styles
    styles["Normal"].font.name = "Aptos"
    styles["Normal"].font.size = Pt(10.5)
    styles["Normal"]._element.rPr.rFonts.set(qn("w:eastAsia"), "Aptos")

    cover(doc)
    overview(doc)
    feed(doc)

    doc.add_section(WD_SECTION_START.NEW_PAGE)
    for sec in doc.sections:
      sec.top_margin = Inches(0.65)
      sec.bottom_margin = Inches(0.6)
      sec.left_margin = Inches(0.65)
      sec.right_margin = Inches(0.65)

    personalized(doc)
    global_ranking(doc)
    validation(doc)
    appendix(doc)

    for section in doc.sections:
        footer = section.footer.paragraphs[0]
        footer.alignment = WD_ALIGN_PARAGRAPH.CENTER
        footer.text = "MUST StarTrack - Recommender Algorithms and Content Validation"
        for run in footer.runs:
            set_font(run, size=8, color=MUTED)

    doc.save(OUT)
    print(OUT)


if __name__ == "__main__":
    build()
