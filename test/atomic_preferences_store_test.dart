import 'dart:convert';
import 'dart:io';

import 'package:apexduanju/data/local/atomic_preferences_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('atomic_prefs_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  File mainFile() => File('${tempDir.path}${Platform.pathSeparator}shared_preferences.json');
  File bakFile() => File('${mainFile().path}.bak');

  AtomicPreferencesStore buildStore({PrefsTempWriter? writer}) {
    return AtomicPreferencesStore(
      directoryProvider: () async => tempDir,
      writeTempFile: writer,
    );
  }

  Map<String, dynamic> readJson(File file) =>
      json.decode(file.readAsStringSync()) as Map<String, dynamic>;

  test('正常读写、前缀过滤与 clear 语义与官方一致并持久化', () async {
    final store = buildStore();
    expect(await store.setValue('String', 'flutter.name', '夜'), isTrue);
    expect(await store.setValue('Bool', 'flutter.flag', true), isTrue);
    expect(await store.setValue('String', 'other.keep', '外部'), isTrue);

    expect((await store.getAll())['flutter.name'], '夜');
    expect((await store.getAll()).containsKey('other.keep'), isFalse);
    expect(
      (await store.getAllWithParameters(
        GetAllParameters(
          filter: PreferencesFilter(prefix: 'flutter.', allowList: <String>{'flutter.flag'}),
        ),
      )).keys,
      <String>['flutter.flag'],
    );
    expect(readJson(mainFile())['flutter.name'], '夜');

    // 重新建实例验证读的是磁盘而非内存。
    final reopened = buildStore();
    expect((await reopened.getAll())['flutter.flag'], isTrue);

    expect(await reopened.clear(), isTrue);
    // getAll() 按官方语义只返回 flutter. 前缀键；非前缀键仍保留在磁盘 JSON 里不被误清。
    expect(readJson(mainFile())['other.keep'], '外部');
    expect(readJson(mainFile()).containsKey('flutter.name'), isFalse);
    final afterClear = await buildStore().getAll();
    expect(afterClear, isEmpty);
  });

  test('半写入后磁盘满抛错：原主文件与备份分毫不动、清理 tmp 且返回 false', () async {
    final seed = buildStore();
    await seed.setValue('String', 'flutter.history', 'old-history');
    await seed.setValue('String', 'flutter.theme', 'dark');
    final goodMain = mainFile().readAsStringSync();
    final goodBak = bakFile().readAsStringSync();

    final broken = buildStore(
      writer: (File file, String content) {
        // 模拟真实 FileMode.write：先写一小段再因 ENOSPC 抛错。
        file.writeAsStringSync(content.substring(0, 8), flush: true);
        throw const FileSystemException('No space left on device');
      },
    );

    expect(await broken.setValue('String', 'flutter.history', 'NEW'), isFalse);
    expect(await broken.remove('flutter.theme'), isFalse);
    expect(await broken.clear(), isFalse);

    expect(mainFile().readAsStringSync(), goodMain);
    expect(bakFile().readAsStringSync(), goodBak);
    final leftovers = tempDir
        .listSync()
        .where((e) => e.path.endsWith('.tmp'))
        .toList();
    expect(leftovers, isEmpty);

    final fresh = await buildStore().getAll();
    expect(fresh['flutter.history'], 'old-history');
    expect(fresh['flutter.theme'], 'dark');
  });

  test('rename 失败时同样保留旧主文件且返回 false', () async {
    await buildStore().setValue('String', 'flutter.a', 'first');
    final goodMain = mainFile().readAsStringSync();
    // 目标写入成功、但在覆盖主文件前目录权限异常导致失败：注入 tmp 改名异常较难直接模拟，
    // 这里用「tmp 写入后把 tmp 移走」制造 rename 目标缺失失败。
    final failing = buildStore(
      writer: (File file, String content) {
        file.writeAsStringSync(content, flush: true);
        file.renameSync('${file.path}.moved');
      },
    );
    expect(await failing.setValue('String', 'flutter.a', 'second'), isFalse);
    expect(mainFile().readAsStringSync(), goodMain);
  });

  test('主文件为 0 字节或半截 JSON 时自动从 .bak 恢复并重建主文件', () async {
    for (final badContent in <String>['', '{"flutter.history": "[{"']) {
      final dir = await Directory.systemTemp.createTemp('atomic_prefs_bad_');
      try {
        final store = AtomicPreferencesStore(directoryProvider: () async => dir);
        await store.setValue('String', 'flutter.history', 'saved-items');
        await store.setValue('Int', 'flutter.ep', 12);

        File('${dir.path}${Platform.pathSeparator}shared_preferences.json')
            .writeAsStringSync(badContent);

        final reopened = AtomicPreferencesStore(directoryProvider: () async => dir);
        expect((await reopened.getAll())['flutter.history'], 'saved-items');
        expect((await reopened.getAll())['flutter.ep'], 12);

        final rebuilt = readJson(
          File('${dir.path}${Platform.pathSeparator}shared_preferences.json'),
        );
        expect(rebuilt['flutter.history'], 'saved-items');
      } finally {
        await dir.delete(recursive: true);
      }
    }
  });

  test('主动清空落盘为 {} 时不误判损坏、不从旧备份复活数据', () async {
    final store = buildStore();
    await store.setValue('String', 'flutter.temp', 'should-go');
    expect(await store.remove('flutter.temp'), isTrue);

    expect(mainFile().readAsStringSync(), '{}');
    final reopened = await buildStore().getAll();
    expect(reopened, isEmpty);
  });

  test('主文件损坏且无 .bak 时留档 .corrupt 并初始化空库，盘上不留坏文件', () async {
    mainFile().writeAsStringSync('{"broken');
    final store = buildStore();
    expect(await store.getAll(), isEmpty);

    expect(mainFile().readAsStringSync(), '{}');
    final archived = tempDir
        .listSync()
        .where((e) => e.path.contains('.corrupt'))
        .toList();
    expect(archived, hasLength(1));
    expect((archived.single as File).readAsStringSync(), '{"broken');
  });

  test('并发写入串行落盘不丢键', () async {
    final store = buildStore();
    await Future.wait(<Future<bool>>[
      for (var i = 0; i < 20; i++) store.setValue('Int', 'flutter.k$i', i),
    ]);
    final reopened = await buildStore().getAll();
    for (var i = 0; i < 20; i++) {
      expect(reopened['flutter.k$i'], i);
    }
  });

  test('接入 SharedPreferences.getInstance 时 flutter. 前缀与官方一致', () async {
    final original = SharedPreferencesStorePlatform.instance;
    SharedPreferences.resetStatic();
    SharedPreferencesStorePlatform.instance = buildStore();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('watch.history.v1', 'value-1');
      expect(prefs.getString('watch.history.v1'), 'value-1');
      expect(readJson(mainFile())['flutter.watch.history.v1'], 'value-1');
    } finally {
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = original;
    }
  });
}
