import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

/// 写入临时文件的底层动作；测试可注入磁盘满 / 半写入失败。
typedef PrefsTempWriter = void Function(File file, String content);

/// 默认临时文件写入：刷盘后再关闭，尽量保证后续 rename 时数据已落介质。
void defaultPrefsTempWriter(File file, String content) {
  file.writeAsStringSync(content, flush: true);
}

/// Windows 专用原子写入 SharedPreferences 存储。
///
/// 官方 `shared_preferences_windows` 直接 `writeAsStringSync` 覆盖原文件，
/// 磁盘满或进程被杀发生在「截断之后、写完之前」时会把全部偏好变成 0 字节空文件，
/// 下次启动读到空字符串又静默当成 `{}`，把旧数据永久覆盖。
///
/// 这里改为：
/// 1. 先写同目录 `.tmp` 临时文件并刷盘，再用 `renameSync` 原子替换正式文件——
///    写失败 / 磁盘满时原文件与 `.bak` 一个字节不动，返回 false；
/// 2. 主文件替换成功后再原子刷新一份 `.bak` 已知良好快照；
/// 3. 启动时主文件缺失、0 字节或非法 JSON 才尝试从 `.bak` 恢复；
///    合法 `{}`（用户主动清空）绝不从旧备份复活；无备份时坏文件改名 `.corrupt` 留档。
///
/// 文件路径与 JSON 结构（含 `flutter.` 前缀键）与官方实现完全一致，无迁移成本。
class AtomicPreferencesStore extends SharedPreferencesStorePlatform {
  AtomicPreferencesStore({
    Future<Directory> Function()? directoryProvider,
    PrefsTempWriter? writeTempFile,
  }) : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory,
       _writeTempFile = writeTempFile ?? defaultPrefsTempWriter;

  static const String _defaultPrefix = 'flutter.';

  final Future<Directory> Function() _directoryProvider;
  final PrefsTempWriter _writeTempFile;

  // 进程内所有读写串行排队：_cached 只在一个动作里读写，也不会并发写同一个 tmp。
  Future<void> _tail = Future<void>.value();
  Map<String, Object>? _cached;
  late final File _mainFile;
  late final File _bakFile;

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final Completer<T> completer = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<void> _ensureLoadedAsync() async {
    if (_cached != null) {
      return;
    }
    final Directory dir = await _directoryProvider();
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    final String sep = Platform.pathSeparator;
    _mainFile = File('${dir.path}${sep}shared_preferences.json');
    _bakFile = File('${_mainFile.path}.bak');

    final Map<String, Object>? fromMain = _readValidMap(_mainFile);
    if (fromMain != null) {
      _cached = fromMain;
      if (!_bakFile.existsSync()) {
        _writeAtomically(_bakFile, json.encode(fromMain));
      }
      return;
    }

    final Map<String, Object>? fromBak = _readValidMap(_bakFile);
    if (fromBak != null) {
      _cached = fromBak;
      _writeAtomically(_mainFile, json.encode(fromBak));
      return;
    }

    if (_mainFile.existsSync()) {
      final DateTime now = DateTime.now();
      String pad(int v, int width) => v.toString().padLeft(width, '0');
      final String stamp =
          '${pad(now.year, 4)}${pad(now.month, 2)}${pad(now.day, 2)}'
          '${pad(now.hour, 2)}${pad(now.minute, 2)}${pad(now.second, 2)}'
          '${pad(now.millisecond, 3)}';
      try {
        _mainFile.renameSync('${_mainFile.path}.corrupt-$stamp');
      } on Object {
        // 留档失败不阻塞启动；后续首次写入会用原子替换覆盖它。
      }
      if (!_mainFile.existsSync()) {
        _writeAtomically(_mainFile, '{}');
      }
    }
    _cached = <String, Object>{};
  }

  /// 返回非 null Map 表示文件是合法 JSON 对象（含 `{}`）；0 字节/解析失败返回 null。
  Map<String, Object>? _readValidMap(File file) {
    try {
      if (!file.existsSync()) {
        return null;
      }
      final String text = file.readAsStringSync();
      if (text.isEmpty) {
        return null;
      }
      final Object? decoded = json.decode(text);
      if (decoded is! Map) {
        return null;
      }
      return <String, Object>{
        for (final MapEntry<Object?, Object?> e in decoded.entries)
          if (e.key is String && e.value != null)
            e.key as String: e.value as Object,
      };
    } on Object {
      return null;
    }
  }

  bool _writeAtomically(File target, String content) {
    final File tmp = File('${target.path}.$pid.tmp');
    try {
      _writeTempFile(tmp, content);
      if (!tmp.existsSync()) {
        return false;
      }
      tmp.renameSync(target.path);
      return true;
    } on Object {
      try {
        if (tmp.existsSync()) {
          tmp.deleteSync();
        }
      } on Object {
        // 清理临时文件失败不影响正式文件安全。
      }
      return false;
    }
  }

  Future<bool> _mutate(Map<String, Object> Function(Map<String, Object>) change) {
    return _enqueue(() async {
      await _ensureLoadedAsync();
      final Map<String, Object> next = change(
        Map<String, Object>.of(_cached!),
      );
      _cached = next;
      final String encoded = json.encode(next);
      if (!_writeAtomically(_mainFile, encoded)) {
        return false;
      }
      // 主文件已安全落盘，备份刷新尽力而为：磁盘满时备份失败不影响主文件成功事实。
      _writeAtomically(_bakFile, encoded);
      return true;
    });
  }

  bool _matchKey(String key, PreferencesFilter filter) {
    return key.startsWith(filter.prefix) &&
        (filter.allowList == null || filter.allowList!.contains(key));
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    return _mutate((Map<String, Object> map) {
      map[key] = value is List<String> ? List<String>.of(value) : value;
      return map;
    });
  }

  @override
  Future<bool> remove(String key) {
    return _mutate((Map<String, Object> map) {
      map.remove(key);
      return map;
    });
  }

  @override
  Future<bool> clear() {
    return clearWithParameters(
      ClearParameters(filter: PreferencesFilter(prefix: _defaultPrefix)),
    );
  }

  @override
  Future<bool> clearWithParameters(ClearParameters parameters) {
    return _mutate((Map<String, Object> map) {
      map.removeWhere(
        (String k, Object _) => _matchKey(k, parameters.filter),
      );
      return map;
    });
  }

  @override
  @Deprecated('Use clearWithParameters instead')
  Future<bool> clearWithPrefix(String prefix) {
    return clearWithParameters(
      ClearParameters(filter: PreferencesFilter(prefix: prefix)),
    );
  }

  @override
  Future<Map<String, Object>> getAll() {
    return getAllWithParameters(
      GetAllParameters(filter: PreferencesFilter(prefix: _defaultPrefix)),
    );
  }

  @override
  Future<Map<String, Object>> getAllWithParameters(
    GetAllParameters parameters,
  ) {
    return _enqueue(() async {
      await _ensureLoadedAsync();
      final Map<String, Object> result = Map<String, Object>.from(_cached!)
        ..removeWhere((String k, Object _) => !_matchKey(k, parameters.filter));
      return result;
    });
  }

  @override
  @Deprecated('Use getAllWithParameters instead')
  Future<Map<String, Object>> getAllWithPrefix(String prefix) {
    return getAllWithParameters(
      GetAllParameters(filter: PreferencesFilter(prefix: prefix)),
    );
  }
}
