import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdah_app/data/agenda_repository.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/diary_repository.dart';
import 'package:tdah_app/data/tag_repository.dart';
import 'package:tdah_app/data/task_repository.dart';

void main() {
  late AppDatabase db;
  late TagRepository tags;
  late TaskRepository tasks;
  var now = DateTime(2026, 12, 1, 9);

  setUp(() {
    now = DateTime(2026, 12, 1, 9);
    db = AppDatabase(NativeDatabase.memory());
    tags = TagRepository(db, clock: () => now);
    tasks = TaskRepository(db, clock: () => now);
  });

  tearDown(() => db.close());

  test('cria com nome limpo e cores variadas', () async {
    final a = await tags.create('  trabalho   remoto ');
    final b = await tags.create('Casa');
    final ta = (await tags.getById(a))!;
    final tb = (await tags.getById(b))!;
    expect(ta.name, 'trabalho remoto');
    expect(ta.color, isNot(tb.color));
    expect((await tags.watchAll().first).map((t) => t.name), [
      'Casa',
      'trabalho remoto',
    ]);
  });

  test('não deixa nome repetido (sem diferenciar maiúsculas)', () async {
    final id = await tags.create('Saúde');
    expect(
      () => tags.create('saúde'),
      throwsA(
        isA<DuplicateTagException>().having((e) => e.existing.id, 'id', id),
      ),
    );
    final other = await tags.create('Casa');
    expect(
      () => tags.update(other, name: 'SAÚDE'),
      throwsA(isA<DuplicateTagException>()),
    );
    // Mudar só maiúsculas do próprio nome pode.
    await tags.update(id, name: 'saúde');
    expect((await tags.getById(id))!.name, 'saúde');
  });

  test('nome vazio não é aceito', () async {
    expect(() => tags.create('   '), throwsArgumentError);
  });

  test('tags em task, evento e diário, com contagem de uso', () async {
    final agenda = AgendaRepository(db, tasks, clock: () => now);
    final diary = DiaryRepository(db, clock: () => now);
    final work = await tags.create('Trabalho');
    final home = await tags.create('Casa');

    final task = await tasks.add(title: 'planilha');
    final event = await agenda.addEvent(
      title: 'reunião',
      startAt: DateTime(2026, 12, 2, 10),
    );
    final entry = await diary.add(body: 'dia cheio');

    now = now.add(const Duration(minutes: 1));
    await tags.setTags(TagTarget.task, task, [work, home]);
    await tags.setTags(TagTarget.event, event, [work]);
    await tags.setTags(TagTarget.diary, entry, [work]);

    // Task fica com uma tag só: a primeira em ordem alfabética.
    expect((await tags.tagsOf(TagTarget.task, task)).map((t) => t.name), [
      'Casa',
    ]);
    // Mudar as tags atualiza o item (para a sincronização).
    expect((await tasks.getById(task))!.updatedAt, now);

    final usage = await tags.watchUsage().first;
    expect(
      {for (final u in usage) u.tag.name: u.count},
      {'Casa': 1, 'Trabalho': 1},
    );

    // Apagar a tag tira dos itens, mas os itens ficam.
    await tags.delete(work);
    expect((await tags.tagsOf(TagTarget.task, task)).map((t) => t.name), [
      'Casa',
    ]);
    expect(await tags.tagsOf(TagTarget.event, event), isEmpty);
    expect(await diary.getById(entry), isNotNull);
    final tombs = await db.select(db.syncTombstones).get();
    expect(tombs.single.kind, 'tag');
  });

  test('mesmas tags de novo não mexem no item', () async {
    final work = await tags.create('Trabalho');
    final task = await tasks.add(title: 'x');
    await tags.setTags(TagTarget.task, task, [work]);
    final before = (await tasks.getById(task))!.updatedAt;
    now = now.add(const Duration(minutes: 5));
    await tags.setTags(TagTarget.task, task, [work]);
    expect((await tasks.getById(task))!.updatedAt, before);
  });

  test('task tem no máximo uma tag', () async {
    final work = await tags.create('Trabalho');
    final home = await tags.create('Casa');
    final task = await tasks.add(title: 'x');
    await tags.setTags(TagTarget.task, task, [work]);
    await tags.setTags(TagTarget.task, task, [home]);
    expect((await tags.tagsOf(TagTarget.task, task)).map((t) => t.name), [
      'Casa',
    ]);
    // A sincronização (arquivo de versão antiga) também fica com uma só.
    await tags.replaceLinksForSync(TagTarget.task, task, [work, home]);
    expect(await db.select(db.taskTags).get(), hasLength(1));
    // O próprio banco recusa uma segunda tag na mesma task.
    await expectLater(
      db
          .into(db.taskTags)
          .insert(TaskTagsCompanion.insert(taskId: task, tagId: work)),
      throwsA(isA<Exception>()),
    );
    // Eventos continuam com várias.
    final agenda = AgendaRepository(db, tasks, clock: () => now);
    final event = await agenda.addEvent(
      title: 'reunião',
      startAt: DateTime(2026, 12, 2, 10),
    );
    await tags.setTags(TagTarget.event, event, [work, home]);
    expect(await tags.tagsOf(TagTarget.event, event), hasLength(2));
  });

  test('migração da versão 12 deixa a primeira tag de cada task', () async {
    final dir = await Directory.systemTemp.createTemp('tdah_v12_');
    final file = File('${dir.path}/v12.sqlite');
    final old = AppDatabase(NativeDatabase(file));
    final oldTags = TagRepository(old);
    final oldTasks = TaskRepository(old);
    final zeta = await oldTags.create('zeta');
    final alfa = await oldTags.create('Alfa');
    final duas = await oldTasks.add(title: 'duas');
    final uma = await oldTasks.add(title: 'uma');
    await oldTasks.add(title: 'nenhuma');
    for (final sql in [
      'DROP INDEX task_tags_one_per_task',
      'INSERT INTO task_tags (task_id, tag_id) VALUES ($duas, $zeta)',
      'INSERT INTO task_tags (task_id, tag_id) VALUES ($duas, $alfa)',
      'INSERT INTO task_tags (task_id, tag_id) VALUES ($uma, $zeta)',
      'PRAGMA user_version = 12',
    ]) {
      await old.customStatement(sql);
    }
    await old.close();

    final migrated = AppDatabase(NativeDatabase(file));
    final repo = TagRepository(migrated);
    expect(await migrated.select(migrated.tasks).get(), hasLength(3));
    expect(await migrated.select(migrated.tags).get(), hasLength(2));
    expect((await repo.tagsOf(TagTarget.task, duas)).map((t) => t.name), [
      'Alfa',
    ]);
    expect((await repo.tagsOf(TagTarget.task, uma)).map((t) => t.name), [
      'zeta',
    ]);
    await expectLater(
      migrated.customStatement(
        'INSERT INTO task_tags (task_id, tag_id) VALUES ($uma, $alfa)',
      ),
      throwsA(isA<Exception>()),
    );
    await migrated.close();
    await dir.delete(recursive: true);
  });

  test('apagar task leva junto as ligações, não a tag', () async {
    final work = await tags.create('Trabalho');
    final task = await tasks.add(title: 'x');
    await tags.setTags(TagTarget.task, task, [work]);
    await tasks.delete(task);
    expect(await db.select(db.taskTags).get(), isEmpty);
    expect(await tags.getById(work), isNotNull);
  });

  test('migração da versão 4 mantém tags antigas e ligações', () async {
    final dir = await Directory.systemTemp.createTemp('tdah_tags_');
    final file = File('${dir.path}/v4.sqlite');
    final old = AppDatabase(NativeDatabase(file));
    final taskId = await TaskRepository(old).add(title: 'antiga');
    // Volta a tabela de tags para como era (nome UNIQUE, sem sync_id).
    for (final sql in [
      'DROP TABLE diary_tags',
      'DROP TABLE task_tags',
      'DROP TABLE event_tags',
      'DROP TABLE tags',
      'CREATE TABLE tags (id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
          'name TEXT NOT NULL UNIQUE, color INTEGER NOT NULL DEFAULT 4288585374)',
      'CREATE TABLE task_tags (task_id INTEGER NOT NULL REFERENCES tasks (id) '
          'ON DELETE CASCADE, tag_id INTEGER NOT NULL REFERENCES tags (id) '
          'ON DELETE CASCADE, PRIMARY KEY (task_id, tag_id))',
      'CREATE TABLE event_tags (event_id INTEGER NOT NULL REFERENCES events '
          '(id) ON DELETE CASCADE, tag_id INTEGER NOT NULL REFERENCES tags '
          '(id) ON DELETE CASCADE, PRIMARY KEY (event_id, tag_id))',
      "INSERT INTO tags (name, color) VALUES ('Antiga', 4282549465)",
      'INSERT INTO task_tags (task_id, tag_id) VALUES ($taskId, 1)',
      'DROP INDEX tasks_parent',
      'ALTER TABLE tasks DROP COLUMN parent_id',
      'PRAGMA user_version = 4',
    ]) {
      await old.customStatement(sql);
    }
    await old.close();

    final migrated = AppDatabase(NativeDatabase(file));
    final repo = TagRepository(migrated, clock: () => now);
    final tag = (await repo.findByName('antiga'))!;
    expect(tag.color, 4282549465);
    expect(tag.syncId, hasLength(32));
    expect((await repo.tagsOf(TagTarget.task, taskId)).map((t) => t.name), [
      'Antiga',
    ]);
    final entry = await DiaryRepository(migrated).add(body: 'nova');
    await repo.setTags(TagTarget.diary, entry, [tag.id]);
    expect(await repo.tagsOf(TagTarget.diary, entry), hasLength(1));
    await migrated.close();
    await dir.delete(recursive: true);
  });
}
