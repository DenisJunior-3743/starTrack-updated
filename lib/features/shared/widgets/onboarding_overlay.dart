// lib/features/shared/widgets/onboarding_overlay.dart
//
// MUST StarTrack — New-User Onboarding Overlay
//
// Two modes:
//   • Guest  — single card: "Welcome, here's how to sign in"
//   • Auth   — 3-step tour: welcome → bottom nav → hamburger menu
//
// Shown exactly once per device per mode (tracked via SharedPreferences).
// Lives inside MainShell's top-level Stack so it covers the bottom nav too.

import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_dimensions.dart';

const _kGuestKey = 'onboarding_guest_v1';
const _kAuthKey = 'onboarding_auth_v1';

// Global notifier listened to by the video player to mute when overlay is on.
final ValueNotifier<bool> overlayActiveNotifier = ValueNotifier(false);

// ─────────────────────────────────────────────────────────────────────────────
// Public widget
// ─────────────────────────────────────────────────────────────────────────────

class OnboardingOverlay extends StatefulWidget {
  final bool isGuest;
  const OnboardingOverlay({super.key, required this.isGuest});

  @override
  State<OnboardingOverlay> createState() => _OnboardingOverlayState();
}

class _OnboardingOverlayState extends State<OnboardingOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;
  late final Animation<double> _fade;
  late final Animation<double> _scale;

  bool _ready = false;
  bool _visible = false;
  int _step = 0;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 440));
    _fade = CurvedAnimation(parent: _anim, curve: Curves.easeOut);
    _scale = Tween<double>(begin: 0.86, end: 1.0)
        .animate(CurvedAnimation(parent: _anim, curve: Curves.easeOutBack));
    _load();
  }

  @override
  void didUpdateWidget(OnboardingOverlay old) {
    super.didUpdateWidget(old);
    if (old.isGuest != widget.isGuest) _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final key = widget.isGuest ? _kGuestKey : _kAuthKey;
    final shown = prefs.getBool(key) ?? false;
    if (!mounted) return;
    setState(() {
      _ready = true;
      _visible = !shown;
      _step = 0;
    });
    if (!shown) {
      overlayActiveNotifier.value = true;
      _anim.forward();
    }
  }

  Future<void> _dismiss() async {
    await _anim.reverse();
    overlayActiveNotifier.value = false;
    if (!mounted) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(widget.isGuest ? _kGuestKey : _kAuthKey, true);
    if (mounted) setState(() => _visible = false);
  }

  void _next() {
    final max = widget.isGuest ? 2 : 3;
    if (_step < max - 1) {
      setState(() => _step++);
    } else {
      _dismiss();
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready || !_visible) return const SizedBox.shrink();

    return FadeTransition(
      opacity: _fade,
      child: widget.isGuest
          ? _GuestTour(
              step: _step,
              onNext: _next,
              onSkip: _dismiss,
            )
          : _TourOverlay(
              step: _step,
              scale: _scale,
              onNext: _next,
              onSkip: _dismiss,
            ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Guest 2-step spotlight tour — points at sign-in, then chatbot
// ─────────────────────────────────────────────────────────────────────────────

class _GuestTour extends StatelessWidget {
  final int step;
  final VoidCallback onNext;
  final VoidCallback onSkip;

  const _GuestTour({
    required this.step,
    required this.onNext,
    required this.onSkip,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: SlideTransition(
          position: Tween<Offset>(
                  begin: const Offset(0.04, 0), end: Offset.zero)
              .animate(CurvedAnimation(parent: anim, curve: Curves.easeOut)),
          child: child,
        ),
      ),
      child: KeyedSubtree(
        key: ValueKey(step),
        child: step == 0
            ? _GuestSignInStep(onNext: onNext, onSkip: onSkip)
            : _GuestChatbotStep(onDone: onSkip),
      ),
    );
  }
}

// ── Guest step 0: spotlight on sign-in button (top-left AppBar) ───────────────

class _GuestSignInStep extends StatefulWidget {
  final VoidCallback onNext;
  final VoidCallback onSkip;
  const _GuestSignInStep({required this.onNext, required this.onSkip});

  @override
  State<_GuestSignInStep> createState() => _GuestSignInStepState();
}

class _GuestSignInStepState extends State<_GuestSignInStep>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat();
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final statusH = mq.padding.top;
    // Sign-in button sits at the left of the AppBar
    final signInRect = Rect.fromLTWH(8, statusH + 8, 96, 40);

    return Stack(
      children: [
        // Spotlight cutout
        Positioned.fill(
          child: CustomPaint(
            painter: _SpotlightPainter(spotlight: signInRect, radius: 12),
          ),
        ),

        // Pulsing outer ring (green — matches the sign-in button colour)
        AnimatedBuilder(
          animation: _pulse,
          builder: (_, __) {
            final t = _pulse.value;
            final expand = t * 14;
            final opacity = (1.0 - t) * 0.55;
            return Positioned(
              left: signInRect.left - expand,
              top: signInRect.top - expand,
              child: Container(
                width: signInRect.width + expand * 2,
                height: signInRect.height + expand * 2,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12 + expand),
                  border: Border.all(
                    color: AppColors.mustGreen.withValues(alpha: opacity),
                    width: 2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.mustGreen.withValues(alpha: opacity * 0.4),
                      blurRadius: 18 + expand,
                      spreadRadius: 2,
                    ),
                  ],
                ),
              ),
            );
          },
        ),

        // Static inner glowing ring
        Positioned(
          left: signInRect.left - 3,
          top: signInRect.top - 3,
          child: Container(
            width: signInRect.width + 6,
            height: signInRect.height + 6,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(15),
              border: Border.all(
                color: AppColors.mustGreen.withValues(alpha: 0.80),
                width: 2.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: AppColors.mustGreen.withValues(alpha: 0.35),
                  blurRadius: 16,
                  spreadRadius: 3,
                ),
              ],
            ),
          ),
        ),

        // Tooltip card just below the sign-in button
        Positioned(
          left: 20,
          right: 20,
          top: statusH + 62,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Up-pointing arrow, left-aligned toward the button
              const Padding(
                padding: EdgeInsets.only(left: 38),
                child: CustomPaint(
                  size: Size(24, 12),
                  painter: _TrianglePainter(
                      dir: _TriDir.up, color: Colors.white),
                ),
              ),
              _Card(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const _IconBox(
                          gradient: LinearGradient(colors: [
                            Color(0xFF1B8A4B),
                            Color(0xFF10B981),
                          ]),
                          icon: Icons.login_rounded,
                          size: 40,
                          iconSize: 20,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Sign in right here',
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Tap the button above to log in or create a free account.',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13,
                        color: AppColors.textSecondaryLight,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        const _StepDots(total: 2, current: 0),
                        const Spacer(),
                        _NextButton(label: 'Next', onTap: widget.onNext),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: widget.onSkip,
                          child: Text(
                            'Skip',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 13,
                              color: AppColors.textSecondaryLight,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ── Guest step 1: spotlight on chatbot FAB (bottom-right) ─────────────────────

class _GuestChatbotStep extends StatefulWidget {
  final VoidCallback onDone;
  const _GuestChatbotStep({required this.onDone});

  @override
  State<_GuestChatbotStep> createState() => _GuestChatbotStepState();
}

class _GuestChatbotStepState extends State<_GuestChatbotStep>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat();
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final safeBottom = mq.padding.bottom;
    final screenW = mq.size.width;
    final screenH = mq.size.height;

    // Chatbot FAB default position: bottom-right, ~58px circle at screenH-112
    const fabSize = 62.0;
    final chatRect = Rect.fromLTWH(
      screenW - 80,
      screenH - safeBottom - 148,
      fabSize,
      fabSize,
    );
    const ringRadius = fabSize / 2;

    return Stack(
      children: [
        // Spotlight cutout
        Positioned.fill(
          child: CustomPaint(
            painter:
                _SpotlightPainter(spotlight: chatRect, radius: ringRadius),
          ),
        ),

        // Pulsing outer ring (blue — matches the FAB shadow palette)
        AnimatedBuilder(
          animation: _pulse,
          builder: (_, __) {
            final t = _pulse.value;
            final expand = t * 16;
            final opacity = (1.0 - t) * 0.55;
            return Positioned(
              left: chatRect.left - expand,
              top: chatRect.top - expand,
              child: Container(
                width: chatRect.width + expand * 2,
                height: chatRect.height + expand * 2,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: AppColors.primary.withValues(alpha: opacity),
                    width: 2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primary.withValues(alpha: opacity * 0.4),
                      blurRadius: 20 + expand,
                      spreadRadius: 2,
                    ),
                  ],
                ),
              ),
            );
          },
        ),

        // Static inner glowing ring
        Positioned(
          left: chatRect.left - 4,
          top: chatRect.top - 4,
          child: Container(
            width: chatRect.width + 8,
            height: chatRect.height + 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: AppColors.primary.withValues(alpha: 0.75),
                width: 2.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: AppColors.primary.withValues(alpha: 0.38),
                  blurRadius: 18,
                  spreadRadius: 3,
                ),
              ],
            ),
          ),
        ),

        // Tooltip card above the FAB
        Positioned(
          left: 20,
          right: 20,
          bottom: screenH - chatRect.top + 10,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _Card(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const _IconBox(
                          gradient: LinearGradient(
                              colors: [Color(0xFF1152D4), Color(0xFF3B82F6)]),
                          icon: Icons.support_agent_rounded,
                          size: 40,
                          iconSize: 20,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'AI assistant',
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Your personal study assistant floats here — sign in to unlock it.',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13,
                        color: AppColors.textSecondaryLight,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        const _StepDots(total: 2, current: 1),
                        const Spacer(),
                        _NextButton(label: 'Got it ✓', onTap: widget.onDone),
                      ],
                    ),
                  ],
                ),
              ),
              // Down-pointing arrow toward FAB (right-aligned)
              Padding(
                padding: EdgeInsets.only(
                  right: (screenW - chatRect.center.dx - 20 - 12)
                      .clamp(0.0, double.infinity),
                ),
                child: const CustomPaint(
                  size: Size(24, 12),
                  painter: _TrianglePainter(
                      dir: _TriDir.down, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Logged-in 3-step tour
// ─────────────────────────────────────────────────────────────────────────────

class _TourOverlay extends StatelessWidget {
  final int step;
  final Animation<double> scale;
  final VoidCallback onNext;
  final VoidCallback onSkip;

  const _TourOverlay({
    required this.step,
    required this.scale,
    required this.onNext,
    required this.onSkip,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: SlideTransition(
          position: Tween<Offset>(
                  begin: const Offset(0.04, 0), end: Offset.zero)
              .animate(CurvedAnimation(parent: anim, curve: Curves.easeOut)),
          child: child,
        ),
      ),
      child: KeyedSubtree(
        key: ValueKey(step),
        child: switch (step) {
          0 => _WelcomeStep(scale: scale, onNext: onNext, onSkip: onSkip),
          1 => _BottomNavStep(onNext: onNext),
          _ => _HamburgerStep(onDone: onSkip),
        },
      ),
    );
  }
}

// ── Step 0: Welcome ──────────────────────────────────────────────────────────

class _WelcomeStep extends StatelessWidget {
  final Animation<double> scale;
  final VoidCallback onNext;
  final VoidCallback onSkip;

  const _WelcomeStep(
      {required this.scale, required this.onNext, required this.onSkip});

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        // Blurred backdrop
        Positioned.fill(
          child: GestureDetector(
            onTap: onSkip,
            child: ClipRect(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 7, sigmaY: 7),
                child: ColoredBox(
                    color: Colors.black.withValues(alpha: 0.58)),
              ),
            ),
          ),
        ),
        Align(
          alignment: Alignment.center,
          child: ScaleTransition(
            scale: scale,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: _PremiumCard(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Gradient header
                    Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            Color(0xFF072FA8),
                            Color(0xFF1D4ED8),
                            Color(0xFF3B82F6),
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.only(
                          topLeft: Radius.circular(20),
                          topRight: Radius.circular(20),
                        ),
                      ),
                      padding: const EdgeInsets.fromLTRB(22, 24, 22, 24),
                      child: Row(
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(15),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.30),
                                width: 1.5,
                              ),
                            ),
                            child: const Icon(
                              Icons.waving_hand_rounded,
                              color: Colors.white,
                              size: 26,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  "You're in!",
                                  style: GoogleFonts.spaceGrotesk(
                                    fontSize: 21,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                    letterSpacing: -0.4,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  'Quick 10-second tour',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 12,
                                    color:
                                        Colors.white.withValues(alpha: 0.76),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(22, 18, 22, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            "Let's show you the two things you need to get started.",
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 13.5,
                              color: AppColors.textSecondaryLight,
                              height: 1.5,
                            ),
                          ),
                          const SizedBox(height: 22),
                          Row(children: [
                            const _StepDots(total: 3, current: 0),
                            const Spacer(),
                            _NextButton(label: "Let's go", onTap: onNext),
                            const SizedBox(width: 8),
                            TextButton(
                              onPressed: onSkip,
                              child: Text(
                                'Skip',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 13,
                                  color: AppColors.textSecondaryLight,
                                ),
                              ),
                            ),
                          ]),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ── Step 1: Bottom Navigation ────────────────────────────────────────────────

class _BottomNavStep extends StatefulWidget {
  final VoidCallback onNext;
  const _BottomNavStep({required this.onNext});

  @override
  State<_BottomNavStep> createState() => _BottomNavStepState();
}

class _BottomNavStepState extends State<_BottomNavStep>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat();
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final safeBottom = mq.padding.bottom;
    final screenW = mq.size.width;
    final screenH = mq.size.height;

    final navRect =
        Rect.fromLTWH(10, screenH - safeBottom - 84, screenW - 20, 74);

    return Stack(
      children: [
        // Dark spotlight overlay with nav cutout
        Positioned.fill(
          child: CustomPaint(
            painter: _SpotlightPainter(spotlight: navRect, radius: 20),
          ),
        ),

        // Pulsing outer ring
        AnimatedBuilder(
          animation: _pulse,
          builder: (_, __) {
            final t = _pulse.value;
            final expand = t * 18;
            final opacity = (1.0 - t) * 0.50;
            return Positioned(
              left: navRect.left - expand,
              top: navRect.top - expand,
              child: Container(
                width: navRect.width + expand * 2,
                height: navRect.height + expand * 2,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20 + expand),
                  border: Border.all(
                    color: AppColors.primary.withValues(alpha: opacity),
                    width: 2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primary.withValues(alpha: opacity * 0.4),
                      blurRadius: 20 + expand,
                      spreadRadius: 2,
                    ),
                  ],
                ),
              ),
            );
          },
        ),

        // Static inner glowing ring
        Positioned(
          left: navRect.left - 3,
          top: navRect.top - 3,
          child: Container(
            width: navRect.width + 6,
            height: navRect.height + 6,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(23),
              border: Border.all(
                color: AppColors.primary.withValues(alpha: 0.75),
                width: 2.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: AppColors.primary.withValues(alpha: 0.40),
                  blurRadius: 18,
                  spreadRadius: 3,
                ),
              ],
            ),
          ),
        ),

        // Tooltip card above nav bar
        Positioned(
          left: 20,
          right: 20,
          bottom: screenH - navRect.top + 10,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _Card(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      const _IconBox(
                        gradient: LinearGradient(
                            colors: [Color(0xFF1152D4), Color(0xFF3B82F6)]),
                        icon: Icons.grid_view_rounded,
                        size: 40,
                        iconSize: 20,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Your navigation bar',
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                          ),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 10),
                    Text(
                      'Home · Peers · Post · Inbox · Leaderboard — everything is one tap away.',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13,
                        color: AppColors.textSecondaryLight,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(children: [
                      const _StepDots(total: 3, current: 1),
                      const Spacer(),
                      _NextButton(label: 'Next', onTap: widget.onNext),
                    ]),
                  ],
                ),
              ),
              // Down-pointing arrow toward the nav
              const CustomPaint(
                size: Size(24, 12),
                painter:
                    _TrianglePainter(dir: _TriDir.down, color: Colors.white),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ── Step 2: Hamburger Menu ───────────────────────────────────────────────────

class _HamburgerStep extends StatefulWidget {
  final VoidCallback onDone;
  const _HamburgerStep({required this.onDone});

  @override
  State<_HamburgerStep> createState() => _HamburgerStepState();
}

class _HamburgerStepState extends State<_HamburgerStep>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat();
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final statusH = mq.padding.top;
    final screenW = mq.size.width;

    final hamburgerRect =
        Rect.fromLTWH(screenW - 54, statusH + 6, 46, 46);

    return Stack(
      children: [
        // Dark spotlight overlay with hamburger cutout
        Positioned.fill(
          child: CustomPaint(
            painter: _SpotlightPainter(
                spotlight: hamburgerRect, radius: 12, opacity: 0.80),
          ),
        ),

        // Pulsing outer ring
        AnimatedBuilder(
          animation: _pulse,
          builder: (_, __) {
            final t = _pulse.value;
            final expand = t * 14;
            final opacity = (1.0 - t) * 0.50;
            return Positioned(
              left: hamburgerRect.left - expand,
              top: hamburgerRect.top - expand,
              child: Container(
                width: hamburgerRect.width + expand * 2,
                height: hamburgerRect.height + expand * 2,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12 + expand),
                  border: Border.all(
                    color: AppColors.primary.withValues(alpha: opacity),
                    width: 2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primary.withValues(alpha: opacity * 0.4),
                      blurRadius: 16 + expand,
                      spreadRadius: 2,
                    ),
                  ],
                ),
              ),
            );
          },
        ),

        // Static inner glowing ring
        Positioned(
          left: hamburgerRect.left - 4,
          top: hamburgerRect.top - 4,
          child: Container(
            width: hamburgerRect.width + 8,
            height: hamburgerRect.height + 8,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(15),
              border: Border.all(
                color: AppColors.primary.withValues(alpha: 0.75),
                width: 2.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: AppColors.primary.withValues(alpha: 0.40),
                  blurRadius: 16,
                  spreadRadius: 3,
                ),
              ],
            ),
          ),
        ),

        // Tooltip card below hamburger
        Positioned(
          left: 20,
          right: 20,
          top: statusH + 70,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // Up-pointing arrow aligned toward the hamburger (top-right)
              Padding(
                padding: EdgeInsets.only(
                  right: (screenW - hamburgerRect.center.dx - 20 - 12)
                      .clamp(0.0, double.infinity),
                ),
                child: const CustomPaint(
                  size: Size(24, 12),
                  painter:
                      _TrianglePainter(dir: _TriDir.up, color: Colors.white),
                ),
              ),
              _Card(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      const _IconBox(
                        gradient: LinearGradient(
                            colors: [Color(0xFF1152D4), Color(0xFF3B82F6)]),
                        icon: Icons.menu_rounded,
                        size: 40,
                        iconSize: 20,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Settings & profile',
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                          ),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 10),
                    Text(
                      'Tap ≡ for your profile, settings, notifications and theme preferences.',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13,
                        color: AppColors.textSecondaryLight,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(children: [
                      const _StepDots(total: 3, current: 2),
                      const Spacer(),
                      _NextButton(label: 'Got it ✓', onTap: widget.onDone),
                    ]),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Shared small components
// ─────────────────────────────────────────────────────────────────────────────

// Premium card: no padding, clips content (for gradient header)
class _PremiumCard extends StatelessWidget {
  final Widget child;
  const _PremiumCard({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.30),
            blurRadius: 54,
            offset: const Offset(0, 18),
          ),
          BoxShadow(
            color: const Color(0xFF1D4ED8).withValues(alpha: 0.15),
            blurRadius: 36,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: child,
    );
  }
}

// Simple tooltip card for spotlight steps
class _Card extends StatelessWidget {
  final Widget child;
  const _Card({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.24),
            blurRadius: 36,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      child: child,
    );
  }
}

class _IconBox extends StatelessWidget {
  final Gradient gradient;
  final IconData icon;
  final double size;
  final double iconSize;

  const _IconBox({
    required this.gradient,
    required this.icon,
    this.size = 44,
    this.iconSize = 22,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: gradient,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF1D4ED8).withValues(alpha: 0.28),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Icon(icon, color: Colors.white, size: iconSize),
    );
  }
}

class _StepDots extends StatelessWidget {
  final int total;
  final int current;
  const _StepDots({required this.total, required this.current});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(total, (i) {
        final active = i == current;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          margin: const EdgeInsets.only(right: 5),
          width: active ? 20 : 7,
          height: 7,
          decoration: BoxDecoration(
            color: active
                ? AppColors.primary
                : AppColors.primary.withValues(alpha: 0.22),
            borderRadius: BorderRadius.circular(4),
          ),
        );
      }),
    );
  }
}

class _NextButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _NextButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
              colors: [Color(0xFF1152D4), Color(0xFF3B82F6)]),
          borderRadius: BorderRadius.circular(AppDimensions.radiusFull),
          boxShadow: [
            BoxShadow(
              color: AppColors.primary.withValues(alpha: 0.30),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Text(
          label,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Custom painters
// ─────────────────────────────────────────────────────────────────────────────

class _SpotlightPainter extends CustomPainter {
  final Rect spotlight;
  final double radius;
  final double opacity;

  const _SpotlightPainter({
    required this.spotlight,
    this.radius = 20,
    this.opacity = 0.76,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.black.withValues(alpha: opacity)
      ..style = PaintingStyle.fill;

    // Full screen path minus spotlight cutout → creates the "hole"
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Rect.fromLTWH(0, 0, size.width, size.height))
      ..addRRect(RRect.fromRectAndRadius(
          spotlight.inflate(4), Radius.circular(radius)));

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_SpotlightPainter old) =>
      old.spotlight != spotlight || old.opacity != opacity;
}

enum _TriDir { up, down }

class _TrianglePainter extends CustomPainter {
  final _TriDir dir;
  final Color color;
  const _TrianglePainter({required this.dir, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final path = Path();
    if (dir == _TriDir.down) {
      path
        ..moveTo(0, 0)
        ..lineTo(size.width, 0)
        ..lineTo(size.width / 2, size.height)
        ..close();
    } else {
      path
        ..moveTo(size.width / 2, 0)
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close();
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_TrianglePainter old) =>
      old.dir != dir || old.color != color;
}
