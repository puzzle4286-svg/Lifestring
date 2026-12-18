import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:time_tracker/services/sticky/obsidian_goal_store.dart';
import 'package:time_tracker/services/sticky/vault_files.dart';

const _yesterday = '''---
learn: true
---
## Today's Goals
![[2026-12-16#^tmr]]

---
## Tomorrow's Goals
- [x] Create excel sheet.
- [ ] Create proper readme.
- [ ] 

^tmr

---
[[2026-12-16|Previous day]]
''';

void main() {
  late Directory dir;
  late ObsidianGoalStore store;
  final now = DateTime(2026, 12, 18, 9);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('vault');
    await Directory('${dir.path}/Daily Notes').create();
    await File(
      '${dir.path}/Daily Notes/2026-12-17.md',
    ).writeAsString(_yesterday);
    store = ObsidianGoalStore(vault: () => DirectoryVaultFiles(dir.path));
  });
  tearDown(() => dir.delete(recursive: true));

  test(
    "reads today's goals from yesterday's note, without the empty placeholder",
    () async {
      final snap = await store.today(now);
      expect(snap.sourceDate, '2026-12-17');
      expect(snap.goals.map((g) => (g.text, g.done)), [
        ('Create excel sheet.', true),
        ('Create proper readme.', false),
      ]);
    },
  );

  test('a tick changes only the checkbox in the note file', () async {
    expect(
      await store.setDone(
        sourceDate: '2026-12-17',
        text: 'Create proper readme.',
        done: true,
      ),
      isTrue,
    );
    final text = await File(
      '${dir.path}/Daily Notes/2026-12-17.md',
    ).readAsString();
    expect(
      text,
      _yesterday.replaceFirst('- [ ] Create proper', '- [x] Create proper'),
    );
  });

  test('no note for that day means no goals and nothing to tick', () async {
    await File('${dir.path}/Daily Notes/2026-12-17.md').delete();
    expect((await store.today(now)).goals, isEmpty);
    expect(
      await store.setDone(sourceDate: '2026-12-17', text: 'x', done: true),
      isFalse,
    );
  });

  test('a goal that is no longer in the note is not applied', () async {
    expect(
      await store.setDone(sourceDate: '2026-12-17', text: 'Gone', done: true),
      isFalse,
    );
  });

  test('without a chosen vault there are no goals and ticks wait', () async {
    final none = ObsidianGoalStore(vault: () => null);
    expect((await none.today(now)).goals, isEmpty);
    expect(
      await none.setDone(sourceDate: '2026-12-17', text: 'x', done: true),
      isFalse,
    );
  });

  test(
    'ticking a goal that already has that state succeeds without writing',
    () async {
      final before = await File(
        '${dir.path}/Daily Notes/2026-12-17.md',
      ).lastModified();
      expect(
        await store.setDone(
          sourceDate: '2026-12-17',
          text: 'Create excel sheet.',
          done: true,
        ),
        isTrue,
      );
      expect(
        await File('${dir.path}/Daily Notes/2026-12-17.md').lastModified(),
        before,
      );
    },
  );
}
