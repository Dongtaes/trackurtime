import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Which section the window is showing.
///
/// This lives in a provider rather than in `HomeShell`'s state because the
/// keyboard shortcuts switch sections, and they are wired above the shell so
/// that they work no matter which widget holds focus.
enum AppSection { tracker, tasks, reports, settings }

final sectionProvider = StateProvider<AppSection>((ref) => AppSection.tracker);
