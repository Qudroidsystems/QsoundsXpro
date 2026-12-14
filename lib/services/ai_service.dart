import '../audio/pattern.dart';
import '../controllers/account.dart';
import 'cloud_api.dart';

/// The AI features, answered by the Qsounds server (which asks a language model):
/// a groove from a description, and a practice coach that reads a timing report.
class AiService {
  AiService._();

  static void _needAccount() {
    if (!Account.to.signedIn) throw const CloudError(401, 'sign_in', 'Sign in to use the AI features.');
  }

  /// "A laid-back Afrobeat groove with ghost notes on the snare" → a pattern for the sequencer.
  static Future<DrumPattern> groove(String prompt, {double? bpm, String? meter, int bars = 2}) async {
    _needAccount();
    final r = await Account.to.api.post('/ai/groove', {
      'prompt': prompt,
      if (bpm != null) 'bpm': bpm,
      if (meter != null) 'meter': meter,
      'bars': bars,
    });
    final j = Map<String, dynamic>.from(r.map['pattern'] as Map);
    return DrumPattern.fromJson({...j, 'id': DrumPattern.newId()});
  }

  /// Practice advice from a timing report (see TimingReport.toJson).
  static Future<String> coach(Map<String, dynamic> report, {String instrument = 'drums', String? goal}) async {
    _needAccount();
    final r = await Account.to.api.post('/ai/coach', {'report': report, 'instrument': instrument, if (goal != null && goal.isNotEmpty) 'goal': goal});
    return '${r.map['advice'] ?? ''}';
  }
}
