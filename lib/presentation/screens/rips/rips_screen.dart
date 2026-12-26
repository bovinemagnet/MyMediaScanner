import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/playlist_view.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_coverage_view.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_health_widgets.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_library_access_notice.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_library_view.dart';
import 'package:mymediascanner/presentation/widgets/screen_header.dart';

/// Top-level screen for the Rips tab (desktop only).
///
/// Provides a segmented toggle between the Library and Coverage views.
class RipsScreen extends ConsumerStatefulWidget {
  const RipsScreen({super.key});

  @override
  ConsumerState<RipsScreen> createState() => _RipsScreenState();
}

enum _RipsSegment { library, coverage, playlists }

class _RipsScreenState extends ConsumerState<RipsScreen> {
  _RipsSegment _selected = _RipsSegment.library;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ScreenHeader(
            title: switch (_selected) {
              _RipsSegment.library => 'Rip Library',
              _RipsSegment.coverage => 'Rip Coverage',
              _RipsSegment.playlists => 'Playlists',
            },
            eyebrow: 'FLAC RIP COLLECTION',
            subtitle:
                'Manage your FLAC rip collection and compare coverage '
                'against physical media.',
            actions: switch (_selected) {
              _RipsSegment.library => const [RipHealthStatCards()],
              _RipsSegment.coverage => const [RipCoverageStatCards()],
              _RipsSegment.playlists => const [],
            },
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SegmentedButton<_RipsSegment>(
              segments: const [
                ButtonSegment(
                  value: _RipsSegment.library,
                  label: Text('Library'),
                  icon: Icon(Icons.album),
                ),
                ButtonSegment(
                  value: _RipsSegment.coverage,
                  label: Text('Coverage'),
                  icon: Icon(Icons.check_circle_outline),
                ),
                ButtonSegment(
                  value: _RipsSegment.playlists,
                  label: Text('Playlists'),
                  icon: Icon(Icons.playlist_play),
                ),
              ],
              selected: {_selected},
              onSelectionChanged: (selection) {
                setState(() {
                  _selected = selection.first;
                });
              },
            ),
          ),
          const RipLibraryAccessNotice(
            margin: EdgeInsets.fromLTRB(16, 12, 16, 4),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: switch (_selected) {
              _RipsSegment.library => const RipLibraryView(),
              _RipsSegment.coverage => const RipCoverageView(),
              _RipsSegment.playlists => const PlaylistView(),
            },
          ),
        ],
      ),
    );
  }
}
