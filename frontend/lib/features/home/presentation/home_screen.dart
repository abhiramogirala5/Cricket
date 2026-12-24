import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:gully_umpire/features/replay/presentation/import_clip.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gully_umpire/app/router/routes.dart';
import 'package:gully_umpire/app/theme/app_colors.dart';
import 'package:gully_umpire/app/theme/app_spacing.dart';
import 'package:gully_umpire/core/di/core_providers.dart';
import 'package:gully_umpire/core/di/cv_providers.dart';
import 'package:gully_umpire/core/di/data_providers.dart';
import 'package:gully_umpire/core/di/session_providers.dart';
import 'package:gully_umpire/core/widgets/async_body.dart';
import 'package:gully_umpire/core/widgets/dialogs.dart';
import 'package:gully_umpire/core/widgets/friendly_error.dart';
import 'package:gully_umpire/core/widgets/message_banner.dart';
import 'package:gully_umpire/core/widgets/screen_body.dart';
import 'package:gully_umpire/core/widgets/section_header.dart';
import 'package:gully_umpire/cv/engine/cv_engine.dart';
import 'package:gully_umpire/domain/aggregates/match_list_item.dart';
import 'package:gully_umpire/domain/models/user_profile.dart';
import 'package:gully_umpire/features/matches/match_presentation.dart';
import 'package:gully_umpire/features/matches/presentation/match_card.dart';
import 'package:gully_umpire/features/sync/presentation/sync_status_tile.dart';

/// The first page: start a match, pick up where you left off, see the latest results.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  static String greeting(UserProfile? user) {
    final String? name = user?.displayName.trim();
    if (name == null || name.isEmpty) {
      return 'Ready to play?';
    }
    return 'Hi, ${name.split(RegExp(r'\s+')).first}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final UserProfile? user = ref.watch(currentUserProvider);
    final CvEngine engine = ref.watch(cvEngineProvider);
    final bool local = ref.watch(appConfigProvider).isLocalMode;
    return Scaffold(
      appBar: AppBar(title: const Text('Gully Umpire')),
      body: AsyncBody<List<MatchListItem>>(
        value: ref.watch(matchListProvider),
        onRetry: () => ref.invalidate(matchListProvider),
        builder: (BuildContext context, List<MatchListItem> items) {
          final MatchListItem? resume = resumableMatch(items);
          final List<MatchListItem> finished = items
              .where((MatchListItem item) => !item.isOpen)
              .take(3)
              .toList(growable: false);
          return ScreenBody(
            children: <Widget>[
              MatchLauncher(
                greeting: greeting(user),
                mode: engine.mode,
                onStart: () => context.push(Routes.createMatch),
              ),
              if (local) ...[
                const SizedBox(height: AppSpacing.sm),
                const _PracticeButton(),
              ],
              if (engine.isSimulated) ...<Widget>[
                const SizedBox(height: AppSpacing.md),
                const MessageBanner(
                  kind: BannerKind.info,
                  title: 'Simulated umpiring',
                  message:
                      'This is a test build. The umpire assistant plays back made-up '
                      'detections and does not look at a real camera.',
                ),
              ],
              if (resume != null) ...<Widget>[
                const SectionHeader('Pick up where you left off'),
                MatchCard(item: resume, onTap: () => context.push(Routes.match(resume.match.id))),
              ],
              if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) ...[
                const SizedBox(height: AppSpacing.sm),
                const ImportClip(),
              ],
              if (finished.isNotEmpty) ...<Widget>[
                SectionHeader(
                  'Latest results',
                  actionLabel: 'See all',
                  onAction: () => context.go(Routes.matches),
                ),
                for (final MatchListItem item in finished) ...<Widget>[
                  MatchCard(item: item, onTap: () => context.push(Routes.match(item.match.id))),
                  const SizedBox(height: AppSpacing.md),
                ],
              ],
              const SectionHeader('Your data'),
              SyncStatusTile(onTap: () => context.go(Routes.profile)),
            ],
          );
        },
      ),
    );
  }
}

class _PracticeButton extends ConsumerStatefulWidget {
  const _PracticeButton();

  @override
  ConsumerState<_PracticeButton> createState() => _PracticeButtonState();
}

class _PracticeButtonState extends ConsumerState<_PracticeButton> {
  bool _busy = false;

  Future<void> _start() async {
    if (_busy) return;
    final confirmed = await confirmAction(
      context,
      title: 'Try one over per side?',
      message: 'Blue and Green each get two sample players. The match and players are saved '
          'on this phone. Do the toss, then mark a wicket or score by hand.',
      confirmLabel: 'Create practice match',
    );
    if (!mounted || !confirmed) return;
    setState(() => _busy = true);
    try {
      final bundle = await ref.read(matchRepositoryProvider).createPracticeMatch();
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        await context.push<void>(Routes.match(bundle.match.id));
      }
    } on Object catch (error) {
      if (mounted) showMessage(context, friendlyError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
        onPressed: _busy ? null : _start,
        icon: const Icon(Icons.sports_cricket_outlined),
        label: Text(_busy ? 'Setting up…' : 'Try a practice over'),
      );
}

/// The opening screen follows the same order as the match hub.
class MatchLauncher extends StatelessWidget {
  const MatchLauncher({
    super.key,
    required this.greeting,
    required this.mode,
    required this.onStart,
  });
  final String greeting;
  final CvMode mode;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final TextTheme type = Theme.of(context).textTheme;
    final bool live = mode == CvMode.live;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xFF101D42), Color(0xFF163F66), Color(0xFF065F56)],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    greeting,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: type.headlineSmall?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                const Icon(Icons.sports_cricket, size: 42, color: Color(0xFFFDE68A)),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              live
                  ? 'Use a chair, bricks or stumps. The camera can help with close calls.'
                  : 'Pick your teams and house rules. Keep scoring even when you’re offline.',
              style: type.bodyMedium?.copyWith(color: Colors.white),
            ),
            const SizedBox(height: AppSpacing.lg),
            Wrap(
              spacing: 14,
              runSpacing: 10,
              children: <Widget>[
                for (final item in [
                  ('1', 'Teams', const Color(0xFFBFDBFE)),
                  ('2', 'Toss', const Color(0xFFFDE68A)),
                  if (live) ('3', 'Wicket', const Color(0xFFFECACA)),
                  (live ? '4' : '3', 'Score', const Color(0xFF99F6E4)),
                ])
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      CircleAvatar(
                        radius: 11,
                        backgroundColor: item.$3,
                        child: Text(
                          item.$1,
                          style: const TextStyle(
                            color: AppColors.brandDark,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(item.$2, style: type.labelLarge?.copyWith(color: Colors.white)),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF99F6E4),
                foregroundColor: AppColors.brandDark,
              ),
              onPressed: onStart,
              icon: const Icon(Icons.add),
              label: const Text('Start a new match'),
            ),
          ],
        ),
      ),
    );
  }
}
