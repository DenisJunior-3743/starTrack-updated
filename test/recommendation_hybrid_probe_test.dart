import 'package:flutter_test/flutter_test.dart';

import 'package:must_startrack/data/models/post_model.dart';
import 'package:must_startrack/data/models/profile_model.dart';
import 'package:must_startrack/data/models/user_model.dart';
import 'package:must_startrack/data/remote/openai_service.dart';
import 'package:must_startrack/data/remote/recommender_service.dart';

void main() {
  test('hybrid recommendation returns AI ranking rows via local proxy', () async {
    final now = DateTime.now();

    final user = UserModel(
      id: 'u-probe',
      email: 'probe@must.ac.ug',
      displayName: 'Probe Student',
      createdAt: now,
      updatedAt: now,
      profile: ProfileModel(
        id: 'p-probe',
        userId: 'u-probe',
        faculty: 'Faculty of Computing and Informatics',
        programName: 'Software Engineering',
        skills: const ['flutter', 'firebase', 'dart'],
        activityStreak: 9,
        totalPosts: 4,
        totalCollabs: 2,
        totalFollowers: 3,
        createdAt: now,
        updatedAt: now,
      ),
    );

    final posts = <PostModel>[
      PostModel(
        id: 'post-a',
        authorId: 'author-a',
        title: 'Flutter Firebase Event Platform',
        description: 'A MUST student project for event workflows.',
        category: 'project',
        type: 'project',
        faculty: 'Faculty of Computing and Informatics',
        program: 'Software Engineering',
        skillsUsed: const ['flutter', 'firebase'],
        commentCount: 4,
        likeCount: 11,
        createdAt: now.subtract(const Duration(days: 2)),
        updatedAt: now.subtract(const Duration(days: 1)),
      ),
      PostModel(
        id: 'post-b',
        authorId: 'author-b',
        title: 'Community Health Outreach Analytics',
        description: 'Data collection and analysis for public health.',
        category: 'project',
        type: 'project',
        faculty: 'Faculty of Medicine',
        program: 'Nursing',
        skillsUsed: const ['public health', 'analytics'],
        commentCount: 2,
        likeCount: 7,
        createdAt: now.subtract(const Duration(days: 4)),
        updatedAt: now.subtract(const Duration(days: 3)),
      ),
    ];

    final openAi = OpenAiService(apiKey: '');
    final recommender = RecommenderService(openAiService: openAi);

    final result = await recommender.rankHybridWithDiagnostics(
      user: user,
      candidates: posts,
      allowProxyFallback: true,
    );

    expect(result.posts, isNotEmpty);
    expect(result.diagnostics.openAiAttempted, isTrue);

    // This confirms real AI response path (local proxy -> OpenAI) not just local deterministic fallback.
    expect(result.diagnostics.openAiSucceeded, isTrue);
    expect(result.diagnostics.usedOpenAi, isTrue);

    final scoredByAi = result.posts
        .where((row) => row.scoreBreakdown['openai_score'] != null)
        .toList(growable: false);

    expect(scoredByAi, isNotEmpty);
  }, timeout: const Timeout(Duration(seconds: 90)));
}
