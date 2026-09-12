import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/app/providers.dart';
import 'package:trackurtime/data/sync/sync_status.dart';
import 'package:trackurtime/ui/screens/settings/sync_section.dart';

void main() {
  Future<void> pump(WidgetTester tester, SyncStatus status,
      {required bool signedIn}) {
    return tester.pumpWidget(
      ProviderScope(
        overrides: [
          syncSignedInProvider.overrideWith((ref) => Stream.value(signedIn)),
          syncStatusProvider.overrideWith((ref) => Stream.value(status)),
        ],
        child: const MaterialApp(home: Scaffold(body: SyncSection())),
      ),
    );
  }

  testWidgets('signed out offers sign-in and says tracking still works',
      (tester) async {
    await pump(tester, const SyncStatus(state: SyncState.idle),
        signedIn: false);
    await tester.pump();

    expect(find.textContaining('Sign in'), findsOneWidget);
    expect(
      find.textContaining('kept on this device'),
      findsOneWidget,
      reason: 'signed out is the default, not a degraded mode',
    );
  });

  testWidgets('an error is shown with its message, not hidden', (tester) async {
    await pump(
      tester,
      const SyncStatus(
          state: SyncState.error, message: 'offline', pendingRows: 3),
      signedIn: true,
    );
    await tester.pump();

    expect(find.textContaining('offline'), findsOneWidget);
    expect(find.textContaining('3'), findsOneWidget);
  });
}
