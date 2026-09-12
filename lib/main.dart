// Entry point. One binary per platform, one bootstrap here: Android has no
// tray, no window manager and no single-instance socket, and the desktop path
// calls all three before the first frame.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app/sync_config.dart';
import 'app_desktop.dart';
import 'app_mobile.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  // The publishable (anon) key is public by design — RLS is what keeps accounts apart, so
  // it ships in the binary. The service key never does. A build made without
  // the defines still runs; it just has no sync, which is the pre-sync app.
  if (syncIsConfigured) {
    await Supabase.initialize(url: supabaseUrl, publishableKey: supabasePublishableKey);
  }

  if (Platform.isAndroid || Platform.isIOS) return runMobileApp();
  return runDesktopApp(args);
}
