import 'package:fls_for_android/models/panel_environment.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _job() => {
  'id': 'parent',
  'kind': 'dependency',
  'operation': 'install',
  'status': 'failed',
  'retried_by': 'child',
  'retry_relations': [
    <String, dynamic>{
      'relation': 'retried_by',
      'id': 'child',
      'status_label': '安装失败',
      'returncode': 2,
      'error': '原日志保留',
      'log_url': 'https://unused.example/never-opened',
    },
  ],
};

void main() {
  test('verified relation binds direction and id without retaining URLs', () {
    final job = PanelInstallJob.fromJson(_job());
    final relation = job.retryRelations.single;
    expect(relation.label, '后续重试');
    expect(relation.id, 'child');
    expect(relation.statusLabel, '安装失败');
    expect(relation.returnCode, 2);
    expect(relation.error, '原日志保留');
    expect(job.canRetry, false);
    expect(() => job.retryRelations.clear(), throwsUnsupportedError);
  });

  test('legacy raw relation never becomes a verified link', () {
    final value = _job()..remove('retry_relations');
    final job = PanelInstallJob.fromJson(value);
    expect(job.retriedBy, 'child');
    expect(job.retryRelations, isEmpty);
  });

  test(
    'relation diagnostic blocks new retries even if flags are inconsistent',
    () {
      final value = _job()
        ..['retried_by'] = ''
        ..['retry_relations'] = <Object>[]
        ..['retry_relation_diagnostic'] = '关联记录不可读'
        ..['retry_available'] = true
        ..['recovery_available'] = true;
      final job = PanelInstallJob.fromJson(value);
      expect(job.canRetry, false);
      expect(job.retryRelationDiagnostic, '关联记录不可读');
    },
  );

  for (final patch in <Map<String, Object?>>[
    {'relation': 'other'},
    {'id': '../child'},
    {'id': 'parent'},
    {'id': 'unrelated'},
    {'id': null},
    {'status_label': 2},
    {'status_label': ''},
    {'returncode': '2'},
    {'error': <Object>[]},
  ]) {
    test('invalid installation relation fails closed $patch', () {
      final value = _job();
      (value['retry_relations'] as List).single.addAll(patch);
      expect(() => PanelInstallJob.fromJson(value), throwsFormatException);
    });
  }

  test('duplicate relation directions are rejected', () {
    final value = _job();
    final rows = value['retry_relations'] as List;
    rows.add(Map<String, dynamic>.from(rows.single));
    expect(() => PanelInstallJob.fromJson(value), throwsFormatException);
  });

  for (final metadata in <Map<String, Object?>>[
    {
      'retry_relations': <Object>[{}, {}, {}],
    },
    {'retry_relations': {}},
    {'retry_relation_diagnostic': 2},
    {'retry_relation_diagnostic': 'x' * 8001},
  ]) {
    test('relation metadata is bounded ${metadata.keys.single}', () {
      expect(
        () => PanelInstallJob.fromJson(_job()..addAll(metadata)),
        throwsFormatException,
      );
    });
  }
}
