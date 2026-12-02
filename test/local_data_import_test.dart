import 'dart:io';

import 'package:fls_for_android/services/local_install_manager.dart';
import 'package:fls_for_android/services/operation_cancellation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _LocalInstall extends LocalInstallManager {
  _LocalInstall(this.base);
  final Directory base;
  @override
  Future<Directory> get root async => base;
}

void main() {
  late Directory temp;
  late _LocalInstall local;
  late File archive;
  File localFile(String name) => File(p.join(local.base.path, name));
  Future<void> put(File file, String contents) async {
    await file.parent.create(recursive: true);
    await file.writeAsString(contents);
  }

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('fls-import-test-');
    local = _LocalInstall(Directory(p.join(temp.path, 'local')));
    final source = Directory(p.join(temp.path, 'source'));
    await put(File(p.join(source.path, 'data', 'accounts')), 'remote');
    await put(File(p.join(source.path, 'data', 'backups', 'remote')), 'ignore');
    archive = File(p.join(temp.path, 'fixture.tar.gz'));
    final tar = await Process.run('tar', [
      '-czf',
      archive.path,
      '-C',
      source.path,
      'data',
    ]);
    expect(tar.exitCode, 0, reason: tar.stderr.toString());
    await put(localFile('data/accounts'), 'local');
    await put(localFile('data/backups/nested/saved'), 'keep');
    await put(localFile('scripts/job'), 'script');
    await put(localFile('log/today'), 'log');
  });
  tearDown(() => temp.delete(recursive: true));

  for (final interrupted in [false, true]) {
    test(
      'preserves only local backups across replacement (interrupted=$interrupted)',
      () async {
        if (interrupted) {
          await (await local.data).rename(localFile('data.previous').path);
        }
        var commits = 0;
        await local.importServerDataArchive(
          archive,
          cancellation: OperationCancellation(),
          onProgress: (_) {},
          onReplacing: () => commits++,
        );
        expect(commits, 1);
        expect(await localFile('data/accounts').readAsString(), 'remote');
        expect(
          await localFile('data/backups/nested/saved').readAsString(),
          'keep',
        );
        expect(await localFile('data/backups/remote').exists(), isFalse);
        expect(await localFile('scripts/job').readAsString(), 'script');
        expect(await localFile('log/today').readAsString(), 'log');
      },
    );
  }

  test('cancels before switching directories and cleans up staging', () async {
    final cancellation = OperationCancellation();
    await expectLater(
      local.importServerDataArchive(
        archive,
        cancellation: cancellation,
        onProgress: (progress) {
          if (progress == 0.9) cancellation.cancel();
        },
        onReplacing: () => fail('Cancelled import reached the replacement'),
      ),
      throwsA(isA<OperationCancelled>()),
    );
    expect(await localFile('data/accounts').readAsString(), 'local');
    expect(await localFile('data/backups/nested/saved').readAsString(), 'keep');
    expect(
      await local.base
          .list()
          .where((f) => p.basename(f.path).startsWith('.data-sync-staging'))
          .isEmpty,
      isTrue,
    );
  });

  test('preserves both directory trees on ambiguous recovery', () async {
    await put(localFile('data.previous/accounts'), 'previous');
    await expectLater(
      local.importServerDataArchive(
        archive,
        cancellation: OperationCancellation(),
        onProgress: (_) {},
        onReplacing: () => fail('Ambiguous import reached the replacement'),
      ),
      throwsStateError,
    );
    expect(await localFile('data/accounts').readAsString(), 'local');
    expect(
      await localFile('data.previous/accounts').readAsString(),
      'previous',
    );
  });

  test('another manager cannot reuse an active staging directory', () async {
    late Future<void> overlap;
    await local.importServerDataArchive(
      archive,
      cancellation: OperationCancellation(),
      onProgress: (progress) {
        if (progress == 0.1) {
          overlap = expectLater(
            _LocalInstall(local.base).importServerDataArchive(
              archive,
              cancellation: OperationCancellation(),
              onProgress: (_) => fail('Concurrent import entered staging'),
            ),
            throwsStateError,
          );
        }
      },
    );
    await overlap;
    expect(await localFile('data/accounts').readAsString(), 'remote');
    expect(await localFile('data/backups/nested/saved').readAsString(), 'keep');
  });
}
