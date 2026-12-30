import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Pliki tymczasowe panelu: kolejka zmian czekających na bazę, kopia rachunków i ostatnie odczyty.
abstract class OfflineFiles {
  /// Linie kolejki, kopia rachunków i odczyty zapisane wcześniej.
  Future<({List<String> queue, String? book, Map<String, String> reads})> load();

  /// Dopisuje linię do kolejki i czeka, aż dysk ją zapisze.
  Future<void> append(String line);
  Future<void> rewriteQueue(List<String> lines);
  Future<void> saveBook(String json);

  /// Zapisuje odczyt [name]; null usuwa plik.
  Future<void> saveRead(String name, String? json);

  /// Usuwa kopię danych lokalu (wylogowanie konta). Kolejka zostaje: to zmiany, których nie ma jeszcze w bazie.
  Future<void> clearCopies();
}

/// Pliki na dysku komputera, w folderze danych aplikacji (`offline/`).
class DiskOfflineFiles implements OfflineFiles {
  DiskOfflineFiles._(this._dir, this._lock);

  final Directory _dir;

  /// Otwarty plik blokady: drugi panel na tym samym komputerze dostaje własny folder.
  final RandomAccessFile _lock;
  Future<void> _tail = Future.value();
  int _temp = 0;

  static const _folders = 4;

  /// Pliki `lock` zajęte przez ten program. Na macOS, Linuksie i Androidzie blokada pliku działa na cały program, więc
  /// drugie otwarcie w tym samym dostałoby zajęty folder.
  static final _taken = <String>{};

  static Future<DiskOfflineFiles> open(Directory support) async {
    DiskOfflineFiles? own;
    for (var n = 1; n <= _folders; n++) {
      final dir = Directory('${support.path}${Platform.pathSeparator}offline${n == 1 ? '' : '_$n'}');
      if (own != null && !await dir.exists()) continue;
      await dir.create(recursive: true);
      final lock = await _tryLock(File('${dir.path}${Platform.pathSeparator}lock'));
      if (lock == null) continue;
      if (own == null) {
        own = DiskOfflineFiles._(dir, lock);
        continue;
      }
      // Kolejka po drugim panelu, który już nie działa.
      final left = DiskOfflineFiles._(dir, lock);
      final lines = await left._lines();
      for (final line in lines) {
        await own.append(line);
      }
      if (lines.isNotEmpty) await left.rewriteQueue(const []);
      await left.close();
    }
    if (own == null) throw const FileSystemException('Brak wolnego folderu na pliki tymczasowe.');
    return own;
  }

  static Future<RandomAccessFile?> _tryLock(File file) async {
    if (!_taken.add(file.path)) return null;
    RandomAccessFile? handle;
    try {
      handle = await file.open(mode: FileMode.append);
      return await handle.lock(FileLock.exclusive);
    } on FileSystemException {
      _taken.remove(file.path);
      await handle?.close();
      return null;
    }
  }

  File _file(String name) => File('${_dir.path}${Platform.pathSeparator}$name');
  File get _queue => _file('kolejka.jsonl');
  File get _book => _file('kopia.json');
  Directory get _reads => Directory('${_dir.path}${Platform.pathSeparator}odczyty');

  /// Zapisy idą po kolei, żeby plik nie dostał dwóch naraz.
  Future<T> _serial<T>(Future<T> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.then((_) {}, onError: (_) {});
    return next;
  }

  Future<List<String>> _lines() async {
    if (!await _queue.exists()) return const [];
    final text = utf8.decode(await _queue.readAsBytes(), allowMalformed: true);
    return [
      for (final line in text.split('\n'))
        if (line.trim().isNotEmpty) line,
    ];
  }

  @override
  Future<({List<String> queue, String? book, Map<String, String> reads})> load() => _serial(() async {
    final reads = <String, String>{};
    if (await _reads.exists()) {
      await for (final f in _reads.list()) {
        if (f is! File || !f.path.endsWith('.json')) continue;
        try {
          reads[f.uri.pathSegments.last.replaceAll('.json', '')] = await f.readAsString();
        } catch (_) {
          // Uszkodzony odczyt: zastąpi go następny z bazy.
        }
      }
    }
    String? book;
    try {
      if (await _book.exists()) book = await _book.readAsString();
    } catch (_) {}
    return (queue: await _lines(), book: book, reads: reads);
  });

  @override
  Future<void> append(String line) => _serial(() async {
    final handle = await _queue.open(mode: FileMode.append);
    try {
      // Pusta linia na początku oddziela wpis od niedokończonego przy nagłym wyłączeniu komputera.
      await handle.writeString('\n$line\n');
      await handle.flush();
    } finally {
      await handle.close();
    }
  });

  Future<void> _write(File file, String text) async {
    // Najpierw plik obok, potem podmiana: przerwany zapis nie psuje poprzedniego.
    final temp = File('${file.path}.${_temp++}.tmp');
    await temp.writeAsString(text, flush: true);
    await temp.rename(file.path);
  }

  @override
  Future<void> rewriteQueue(List<String> lines) =>
      _serial(() => _write(_queue, lines.isEmpty ? '' : '${lines.join('\n')}\n'));

  @override
  Future<void> saveBook(String json) => _serial(() => _write(_book, json));

  @override
  Future<void> saveRead(String name, String? json) => _serial(() async {
    final file = File('${_reads.path}${Platform.pathSeparator}$name.json');
    if (json == null) {
      if (await file.exists()) await file.delete();
      return;
    }
    await _reads.create(recursive: true);
    await _write(file, json);
  });

  @override
  Future<void> clearCopies() => _serial(() async {
    if (await _reads.exists()) await _reads.delete(recursive: true);
    if (await _book.exists()) await _book.delete();
  });

  Future<void> close() => _serial(() async {
    await _lock.close();
    _taken.remove(_file('lock').path);
  });
}

/// Pliki w pamięci (testy i komputer bez dostępu do dysku).
class MemoryOfflineFiles implements OfflineFiles {
  List<String> queue = [];
  String? book;
  Map<String, String> reads = {};

  @override
  Future<({List<String> queue, String? book, Map<String, String> reads})> load() async =>
      (queue: [...queue], book: book, reads: {...reads});

  @override
  Future<void> append(String line) async => queue.add(line);

  @override
  Future<void> rewriteQueue(List<String> lines) async => queue = [...lines];

  @override
  Future<void> saveBook(String json) async => book = json;

  @override
  Future<void> saveRead(String name, String? json) async => json == null ? reads.remove(name) : reads[name] = json;

  @override
  Future<void> clearCopies() async {
    reads = {};
    book = null;
  }
}
