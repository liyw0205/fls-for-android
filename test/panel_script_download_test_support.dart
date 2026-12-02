import 'dart:convert';
import 'dart:io';

import 'package:fls_for_android/models/panel_script_file.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

const downloadFile = PanelScriptFileItem(
  name: '跨区域归档数据与完整性核对结果.bin',
  path: 'regional/跨区域归档数据与完整性核对结果.bin',
  kind: 'file',
  sizeBytes: 8 * 1024 * 1024,
  modifiedAt: '2026-12-03T10:00:00+08:00',
);

Map<String, Object?> downloadTree() => {
  'ok': true,
  'path': '',
  'parent': null,
  'items': [
    {
      'name': downloadFile.name,
      'path': downloadFile.path,
      'kind': 'file',
      'size_bytes': downloadFile.sizeBytes,
      'modified_at': downloadFile.modifiedAt,
    },
  ],
  'page': 1,
  'pages': 1,
  'total': 1,
};

http.StreamedResponse downloadJson(Object value, [int status = 200]) =>
    http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(value))),
      status,
      headers: {'content-type': 'application/json'},
    );

class DownloadClient extends http.BaseClient {
  DownloadClient(this.handler);
  final Future<http.StreamedResponse> Function(http.BaseRequest) handler;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      handler(request);
}

Future<Directory> prepareDownloadCache(
  WidgetTester tester, {
  required Future<bool> Function(String path, String filename) save,
}) async {
  final directory = (await tester.runAsync(
    () => Directory.systemTemp.createTemp('script-download-test-'),
  ))!;
  final original = PathProviderPlatform.instance;
  PathProviderPlatform.instance = _Cache(directory.path);
  const bridge = MethodChannel('top.fls/file_bridge');
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(bridge, (
    call,
  ) async {
    expect(call.method, 'saveFile');
    final arguments = call.arguments as Map;
    return save(arguments['path'] as String, arguments['filename'] as String);
  });
  addTearDown(() async {
    PathProviderPlatform.instance = original;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      bridge,
      null,
    );
    await directory.delete(recursive: true);
  });
  return directory;
}

class _Cache extends PathProviderPlatform {
  _Cache(this.path);
  final String path;
  @override
  Future<String?> getTemporaryPath() async => path;
}
