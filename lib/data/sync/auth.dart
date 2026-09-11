import 'package:supabase_flutter/supabase_flutter.dart';

/// Email one-time codes only.
///
/// Google OAuth is additive to this file — on Linux it needs a loopback
/// listener or a URI scheme registered in the .desktop entry, plus PKCE —
/// and nothing else in the sync engine would change.
class SyncAuth {
  SyncAuth(this._client);

  final GoTrueClient _client;

  bool get isSignedIn => _client.currentSession != null;
  String? get email => _client.currentUser?.email;

  Stream<bool> get signedInChanges =>
      _client.onAuthStateChange.map((e) => e.session != null);

  /// Sends a six-digit code. `shouldCreateUser` is on: the first sign-in
  /// on a fresh project is also the sign-up.
  Future<void> sendCode(String email) =>
      _client.signInWithOtp(email: email, shouldCreateUser: true);

  Future<void> verify({required String email, required String token}) =>
      _client.verifyOTP(email: email, token: token, type: OtpType.email);

  Future<void> signOut() => _client.signOut();
}
