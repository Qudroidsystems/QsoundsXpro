import 'package:flutter_test/flutter_test.dart';
import 'package:qsounds_xpro/services/cloud_api.dart';

void main() {
  test('server addresses become the v1 API base', () {
    expect(CloudApi.apiBase('qsounds.app'), 'https://qsounds.app/api/v1');
    expect(CloudApi.apiBase('https://qsounds.app/'), 'https://qsounds.app/api/v1');
    expect(CloudApi.apiBase('http://localhost/Qsounds/public'), 'http://localhost/Qsounds/public/api/v1');
    expect(CloudApi.apiBase('https://qsounds.app/api'), 'https://qsounds.app/api/v1');
    expect(CloudApi.apiBase('https://qsounds.app/api/v1'), 'https://qsounds.app/api/v1');
    expect(CloudApi.apiBase(''), '');
  });

  test('form errors are read by field', () {
    const e = CloudError(422, 'validation_failed', 'Check the form.', errors: {'email': ['Taken.']});
    expect(e.field('email'), 'Taken.');
    expect(e.field('name'), isNull);
    expect(e.offline, isFalse);
  });
}
