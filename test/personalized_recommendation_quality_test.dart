import 'package:flutter_test/flutter_test.dart';

import 'package:must_startrack/data/models/post_model.dart';
import 'package:must_startrack/data/models/profile_model.dart';
import 'package:must_startrack/data/models/user_model.dart';
import 'package:must_startrack/data/remote/openai_service.dart';
import 'package:must_startrack/data/remote/recommender_service.dart';

void main() {
  final now = DateTime.now();

  UserModel buildStudent({
    required String id,
    required String email,
    required List<String> skills,
    String faculty = 'Faculty of Computing and Informatics',
    String program = 'Software Engineering',
    int posts = 4,
    int collabs = 2,
    int followers = 4,
    int streak = 6,
    bool suspended = false,
    bool banned = false,
  }) {
    return UserModel(
      id: id,
      email: email,
      displayName: id,
      isSuspended: suspended,
      isBanned: banned,
      createdAt: now,
      updatedAt: now,
      profile: ProfileModel(
        id: 'p_$id',
        userId: id,
        faculty: faculty,
        programName: program,
        skills: skills,
        totalPosts: posts,
        totalCollabs: collabs,
        totalFollowers: followers,
        activityStreak: streak,
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  PostModel buildOpportunity({
    required String id,
    required String title,
    required List<String> skills,
    String faculty = 'Faculty of Computing and Informatics',
    String program = 'Software Engineering',
    DateTime? deadline,
  }) {
    return PostModel(
      id: id,
      authorId: 'lecturer-1',
      title: title,
      type: 'opportunity',
      category: 'opportunity',
      faculty: faculty,
      program: program,
      skillsUsed: skills,
      opportunityDeadline: deadline,
      createdAt: now.subtract(const Duration(days: 1)),
      updatedAt: now.subtract(const Duration(hours: 12)),
    );
  }

  group('Personalized recommendation quality probes', () {
    test(
      'rankLocally prioritizes matching active opportunity over mismatched/expired ones',
      () {
        final recommender = RecommenderService(
          openAiService: OpenAiService(apiKey: ''),
        );

        final student = buildStudent(
          id: 'student-1',
          email: 'student1@must.ac.ug',
          skills: const ['flutter', 'firebase', 'dart'],
        );

        final matchingActive = buildOpportunity(
          id: 'opp-match-active',
          title: 'Flutter Firebase Campus App',
          skills: const ['flutter', 'firebase'],
          deadline: now.add(const Duration(days: 10)),
        );

        final matchingExpired = buildOpportunity(
          id: 'opp-match-expired',
          title: 'Expired Flutter Gig',
          skills: const ['flutter', 'firebase'],
          deadline: now.subtract(const Duration(days: 2)),
        );

        final mismatchedActive = buildOpportunity(
          id: 'opp-mismatch-active',
          title: 'Mechanical Workshop Assistant',
          skills: const ['mechanics', 'welding'],
          faculty: 'Faculty of Engineering',
          program: 'Mechanical Engineering',
          deadline: now.add(const Duration(days: 10)),
        );

        final ranked = recommender.rankLocally(
          user: student,
          candidates: [matchingExpired, mismatchedActive, matchingActive],
        );

        final ids = ranked.map((item) => item.post.id).toList(growable: false);

        expect(ids.first, equals('opp-match-active'));
        expect(ids.indexOf('opp-match-expired') > ids.indexOf('opp-match-active'),
            isTrue);
        expect(ids.indexOf('opp-mismatch-active') > ids.indexOf('opp-match-active'),
            isTrue);
      },
    );

    test('rankCollaborators prioritizes strong skill overlap', () {
      final recommender = RecommenderService(
        openAiService: OpenAiService(apiKey: ''),
      );

      final current = buildStudent(
        id: 'me',
        email: 'me@must.ac.ug',
        skills: const ['flutter', 'firebase', 'dart'],
      );

      final strongMatch = buildStudent(
        id: 'peer-strong',
        email: 'strong@must.ac.ug',
        skills: const ['flutter', 'firebase', 'state management'],
      );

      final weakMatch = buildStudent(
        id: 'peer-weak',
        email: 'weak@must.ac.ug',
        skills: const ['agronomy', 'soil science'],
        faculty: 'Faculty of Agriculture',
        program: 'Agriculture',
      );

      final ranked = recommender.rankCollaborators(
        currentUser: current,
        candidates: [weakMatch, strongMatch],
      );

      expect(ranked, isNotEmpty);
      expect(ranked.first.user.id, equals('peer-strong'));
      expect(
        ranked.first.matchedSkills.contains('flutter') ||
            ranked.first.matchedSkills.contains('firebase'),
        isTrue,
      );
    });

    test('rankStudentsForOpportunity surfaces best fit by opportunity skills', () {
      final recommender = RecommenderService(
        openAiService: OpenAiService(apiKey: ''),
      );

      final opportunity = buildOpportunity(
        id: 'opp-ai-mobile',
        title: 'AI Mobile Prototype Team',
        skills: const ['flutter', 'firebase', 'ml'],
        deadline: now.add(const Duration(days: 7)),
      );

      final highFit = buildStudent(
        id: 'candidate-high',
        email: 'high@must.ac.ug',
        skills: const ['flutter', 'firebase', 'ml'],
      );

      final lowFit = buildStudent(
        id: 'candidate-low',
        email: 'low@must.ac.ug',
        skills: const ['accounting', 'finance'],
        faculty: 'Faculty of Business',
        program: 'Business Administration',
      );

      final ranked = recommender.rankStudentsForOpportunity(
        opportunity: opportunity,
        candidates: [lowFit, highFit],
      );

      expect(ranked, isNotEmpty);
      expect(ranked.first.user.id, equals('candidate-high'));
      expect(ranked.first.scoreBreakdown['opportunity_fit']! > 0.5, isTrue);
    });
  });
}
