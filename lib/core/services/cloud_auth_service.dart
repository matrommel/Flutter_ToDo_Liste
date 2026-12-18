// Core - Anmeldung für den Cloud-Sync per E-Mail-Code (ohne Passwort)

import 'package:supabase_flutter/supabase_flutter.dart';

abstract class ICloudAuthService {
  bool get isSignedIn;
  String? get email;
  Stream<bool> get signedInChanges;

  /// Schickt einen Einmal-Code an [email].
  Future<void> sendCode(String email);

  /// Prüft den Code; danach ist der Nutzer angemeldet.
  Future<void> verifyCode(String email, String code);

  Future<void> signOut();
}

class SupabaseCloudAuthService implements ICloudAuthService {
  final GoTrueClient auth;

  SupabaseCloudAuthService(this.auth);

  @override
  bool get isSignedIn => auth.currentSession != null;

  @override
  String? get email => auth.currentUser?.email;

  @override
  Stream<bool> get signedInChanges =>
      auth.onAuthStateChange.map((s) => s.session != null);

  @override
  Future<void> sendCode(String email) =>
      auth.signInWithOtp(email: email.trim(), shouldCreateUser: true);

  @override
  Future<void> verifyCode(String email, String code) async {
    await auth.verifyOTP(
      email: email.trim(),
      token: code.trim(),
      type: OtpType.email,
    );
  }

  @override
  Future<void> signOut() => auth.signOut();
}
