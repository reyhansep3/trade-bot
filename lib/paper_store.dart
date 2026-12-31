import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'managed_paper.dart';

/// App-private durable state plus a CSV journal. Writes are serialized.
class PaperStore {
  PaperStore({Directory? directory}) : _directory = directory;
  final Directory? _directory;
  Future<void> _pending = Future.value();

  Future<Directory> _folder() async =>
      _directory ?? await getApplicationDocumentsDirectory();

  Future<Map<String, dynamic>?> load() async {
    await _pending;
    final file = File('${(await _folder()).path}/paper_state.json');
    if (!await file.exists()) return null;
    final data = jsonDecode(await file.readAsString());
    return data is Map<String, dynamic> ? data : null;
  }

  Future<void> save(ManagedPaperBroker broker) {
    final snapshot = broker.toJson();
    _pending = _pending.catchError((_) {}).then((_) async {
      final folder = await _folder();
      await folder.create(recursive: true);
      final file = File('${folder.path}/paper_state.json');
      final temporary = File('${folder.path}/paper_state.json.tmp');
      await temporary.writeAsString(jsonEncode(snapshot), flush: true);
      await temporary.rename(file.path);
      const columns = [
        'entry_time',
        'exit_time',
        'symbol',
        'direction',
        'entry',
        'sl',
        'tp',
        'size',
        'exit',
        'pnl',
        'reason',
        'old_signal',
        'mtf_bias',
        'news_bias',
        'regime',
        'entry_reason',
      ];
      String csv(Object? value) =>
          '"${(value ?? '').toString().replaceAll('"', '""')}"';
      final journal = StringBuffer('${columns.join(',')}\n');
      for (final row in snapshot['journal'] as List) {
        if (row is! Map) continue;
        journal.writeln(columns.map((key) => csv(row[key])).join(','));
      }
      await File(
        '${folder.path}/paper_journal.csv',
      ).writeAsString(journal.toString(), flush: true);
    });
    return _pending;
  }

  Future<String> journalPath() async =>
      '${(await _folder()).path}/paper_journal.csv';
}
