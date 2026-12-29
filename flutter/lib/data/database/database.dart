import 'dart:convert';

import 'package:buff_lisa/data/database/account_session.dart';

import 'package:buff_lisa/data/entity/image_entity.dart';
import 'package:buff_lisa/data/entity/season_entity.dart';
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path_provider/path_provider.dart';

part 'database.g.dart';

class SeasonConverter extends TypeConverter<SeasonEntity, String> {
  const SeasonConverter();
  @override
  SeasonEntity fromSql(String fromDb) {
    final map = jsonDecode(fromDb) as Map<String, dynamic>;
    return SeasonEntity(
      seasonId: map['seasonId'] as String? ?? "",
      month: map['month'] as int? ?? 0,
      year: map['year'] as int? ?? 0,
      seasonNumber: map['seasonNumber'] as int? ?? 0,
      rank: map['rank'] as int? ?? 0,
      points: map['points'] as int? ?? 0,
    );
  }

  @override
  String toSql(SeasonEntity value) {
    return jsonEncode({
      'seasonId': value.seasonId,
      'month': value.month,
      'year': value.year,
      'seasonNumber': value.seasonNumber,
      'rank': value.rank,
      'points': value.points,
    });
  }
}

class MembersConverter
    extends TypeConverter<List<Map<String, dynamic>>, String> {
  const MembersConverter();
  @override
  List<Map<String, dynamic>> fromSql(String fromDb) {
    return List<Map<String, dynamic>>.from(jsonDecode(fromDb) as List);
  }

  @override
  String toSql(List<Map<String, dynamic>> value) {
    return jsonEncode(value);
  }
}

class StringListConverter extends TypeConverter<List<String>, String> {
  const StringListConverter();
  @override
  List<String> fromSql(String fromDb) {
    return List<String>.from(jsonDecode(fromDb) as List);
  }

  @override
  String toSql(List<String> value) {
    return jsonEncode(value);
  }
}

mixin CacheTable on Table {
  IntColumn get isarId => integer()();
  DateTimeColumn get ttl => dateTime()();
  IntColumn get hits => integer().withDefault(const Constant(1))();
  BoolColumn get keepAlive => boolean().withDefault(const Constant(false))();
  BoolColumn get onlySession => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {isarId};
}

@DataClassName('GroupDb')
class GroupEntities extends Table with CacheTable {
  TextColumn get groupId => text()();
  TextColumn get name => text()();
  IntColumn get visibility => integer()();
  BoolColumn get userIsMember => boolean()();
  TextColumn get inviteUrl => text().nullable()();
  TextColumn get groupAdmin => text().nullable()();
  TextColumn get description => text().nullable()();
  BoolColumn get isActivated => boolean().withDefault(const Constant(false))();
  DateTimeColumn get lastUpdated => dateTime().nullable()();
  TextColumn get link => text().nullable()();
  TextColumn get pinStyle => text().withDefault(const Constant('classic'))();
  TextColumn get bestSeason => text().map(const SeasonConverter()).nullable()();
}

@DataClassName('ImageDb')
class ImageEntities extends Table with CacheTable {
  TextColumn get cacheKey => text()();
  TextColumn get id => text()();
  IntColumn get type => intEnum<ImageType>()();
  BlobColumn get image => blob().nullable()();
  DateTimeColumn get lastAccessedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {cacheKey};
}

@DataClassName('MemberDb')
class MemberEntities extends Table with CacheTable {
  TextColumn get groupId => text()();
  TextColumn get members => text().map(const MembersConverter())();
}

@DataClassName('PinDb')
class PinEntities extends Table with CacheTable {
  TextColumn get pinId => text()();
  RealColumn get latitude => real()();
  RealColumn get longitude => real()();
  DateTimeColumn get creationDate => dateTime()();
  TextColumn get title => text().nullable()();
  TextColumn get description => text().nullable()();
  TextColumn get imageBlurhash => text().nullable()();
  TextColumn get creator => text()();
  TextColumn get groupId => text()();
  BoolColumn get isHidden => boolean().withDefault(const Constant(false))();
  BoolColumn get isGone => boolean().withDefault(const Constant(false))();
  DateTimeColumn get lastSynced => dateTime().nullable()();
}

@DataClassName('PendingPinCreateDb')
class PendingPinCreates extends Table {
  TextColumn get pinId => text()();
  TextColumn get ownerId => text()();
  TextColumn get groupId => text()();
  RealColumn get latitude => real()();
  RealColumn get longitude => real()();
  DateTimeColumn get creationDate => dateTime()();
  TextColumn get title => text().nullable()();
  TextColumn get description => text().nullable()();
  BlobColumn get image => blob()();
  BoolColumn get cancelRequested =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get attempted => boolean().withDefault(const Constant(false))();
  TextColumn get lastError => text().nullable()();

  @override
  Set<Column> get primaryKey => {pinId};
}

@DataClassName('PinLikeDb')
class PinLikeEntities extends Table with CacheTable {
  TextColumn get id => text()();
  IntColumn get likeCount => integer()();
  BoolColumn get hasLike => boolean()();
}

@DataClassName('UserDb')
class UserEntities extends Table with CacheTable {
  TextColumn get userId => text()();
  TextColumn get username => text()();
  IntColumn get selectedBatch => integer().nullable()();
  TextColumn get selectedBatchColor =>
      text().withDefault(const Constant('default'))();
  TextColumn get description => text().nullable()();
  TextColumn get bestSeason => text().map(const SeasonConverter()).nullable()();
}

@DataClassName('UserLikeDb')
class UserLikeEntities extends Table with CacheTable {
  TextColumn get userId => text()();
  IntColumn get likeCount => integer()();
}

@DataClassName('UserPinsDb')
class UserPinsEntities extends Table with CacheTable {
  TextColumn get userId => text()();
  TextColumn get pins => text().map(const StringListConverter())();
}

@DataClassName('PinPhotoHistoryDb')
class PinPhotoHistoryEntities extends Table {
  TextColumn get pinId => text()();
  TextColumn get photosJson => text()();
  DateTimeColumn get fetchedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {pinId};
}

@DriftDatabase(
  tables: [
    GroupEntities,
    ImageEntities,
    MemberEntities,
    PinEntities,
    PendingPinCreates,
    PinLikeEntities,
    UserEntities,
    UserLikeEntities,
    UserPinsEntities,
    PinPhotoHistoryEntities,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _openConnection());

  AccountSession? get session => null;

  @override
  int get schemaVersion => 12;

  static Future<void> _createPerformanceIndexes(Migrator m) async {
    final pinCols =
        (await m.database.customSelect('PRAGMA table_info(pin_entities)').get())
            .map((row) => row.read<String>('name'))
            .toSet();
    if (pinCols.contains('group_id')) {
      await m.database.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_pin_entities_group_id ON pin_entities (group_id)',
      );
    }
    if (pinCols.contains('creator')) {
      await m.database.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_pin_entities_creator ON pin_entities (creator)',
      );
    }
    if (pinCols.contains('creator') && pinCols.contains('last_synced')) {
      await m.database.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_pin_entities_unsynced ON pin_entities (creator) WHERE last_synced IS NULL',
      );
    }
    if (pinCols.contains('keep_alive') &&
        pinCols.contains('only_session') &&
        pinCols.contains('ttl')) {
      await m.database.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_pin_entities_expiry ON pin_entities (keep_alive, only_session, ttl)',
      );
    }
    final groupCols =
        (await m.database
                .customSelect('PRAGMA table_info(group_entities)')
                .get())
            .map((row) => row.read<String>('name'))
            .toSet();
    if (groupCols.contains('user_is_member')) {
      await m.database.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_group_entities_user_is_member ON group_entities (user_is_member)',
      );
    }
    final imageCols =
        (await m.database
                .customSelect('PRAGMA table_info(image_entities)')
                .get())
            .map((row) => row.read<String>('name'))
            .toSet();
    if (imageCols.contains('type')) {
      await m.database.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_image_entities_type ON image_entities (type)',
      );
    }
    final pendingCols =
        (await m.database
                .customSelect('PRAGMA table_info(pending_pin_creates)')
                .get())
            .map((row) => row.read<String>('name'))
            .toSet();
    if (pendingCols.contains('owner_id') &&
        pendingCols.contains('creation_date')) {
      await m.database.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_pending_pin_creates_owner ON pending_pin_creates (owner_id, creation_date)',
      );
    }
  }

  @override
  MigrationStrategy get migration => MigrationStrategy(
    beforeOpen: (details) async {
      if (!kIsWeb) {
        await customStatement('PRAGMA journal_mode = WAL');
        await customStatement('PRAGMA synchronous = NORMAL');
        await customStatement('PRAGMA temp_store = MEMORY');
        await customStatement('PRAGMA busy_timeout = 5000');
      }
    },
    onCreate: (m) async {
      await m.createAll();
      await _createPerformanceIndexes(m);
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.database.customStatement('''
          CREATE TABLE image_entities_new (
            cache_key TEXT NOT NULL PRIMARY KEY,
            isar_id INTEGER NOT NULL,
            ttl INTEGER NOT NULL,
            hits INTEGER NOT NULL DEFAULT 1,
            keep_alive INTEGER NOT NULL DEFAULT 0,
            only_session INTEGER NOT NULL DEFAULT 0,
            id TEXT NOT NULL,
            type INTEGER NOT NULL,
            image BLOB,
            last_accessed_at INTEGER
          )
        ''');
        await m.database.customStatement('''
          INSERT OR REPLACE INTO image_entities_new
            (cache_key, isar_id, ttl, hits, keep_alive, only_session, id, type, image, last_accessed_at)
          SELECT
            CASE type
              WHEN 0 THEN 'pin:'
              WHEN 1 THEN 'user:'
              WHEN 2 THEN 'userSmall:'
              WHEN 3 THEN 'group:'
              WHEN 4 THEN 'groupSmall:'
              WHEN 5 THEN 'groupPin:'
              ELSE 'unknown:'
            END || id,
            isar_id,
            ttl,
            hits,
            keep_alive,
            only_session,
            id,
            type,
            image,
            NULL
          FROM image_entities
        ''');
        await m.database.customStatement('DROP TABLE image_entities');
        await m.database.customStatement(
          'ALTER TABLE image_entities_new RENAME TO image_entities',
        );
      }
      if (from < 3) {
        await m.database.customStatement(
          'ALTER TABLE pin_entities ADD COLUMN is_gone INTEGER NOT NULL DEFAULT 0',
        );
      }
      if (from < 4) {
        await m.addColumn(groupEntities, groupEntities.pinStyle);
      }
      if (from < 5) {
        await m.addColumn(pinEntities, pinEntities.title);
      }
      if (from < 6) {
        await m.addColumn(userEntities, userEntities.selectedBatchColor);
      }
      if (from < 7) {
        await m.createTable(pendingPinCreates);
      }
      if (from < 9) {
        await m.database.customStatement(
          'DROP TABLE IF EXISTS pin_like_entities',
        );
        await m.database.customStatement(
          'DROP TABLE IF EXISTS user_like_entities',
        );
        await m.createTable(pinLikeEntities);
        await m.createTable(userLikeEntities);
        final pinColumns = await m.database
            .customSelect('PRAGMA table_info(pin_entities)')
            .get();
        final hasImageBlurhash = pinColumns.any(
          (column) => column.read<String>('name') == 'image_blurhash',
        );
        if (pinColumns.isNotEmpty && !hasImageBlurhash) {
          await m.addColumn(pinEntities, pinEntities.imageBlurhash);
        }
      }
      if (from < 10) {
        await m.createTable(pinPhotoHistoryEntities);
      }
      if (from < 12) {
        await _createPerformanceIndexes(m);
      }
    },
  );

  static QueryExecutor _openConnection() {
    return driftDatabase(
      name: 'my_database',
      web: DriftWebOptions(
        sqlite3Wasm: Uri.parse('sqlite3.wasm'),
        driftWorker: Uri.parse('drift_worker.js'),
      ),
      native: const DriftNativeOptions(
        databaseDirectory: getApplicationSupportDirectory,
      ),
    );
  }
}
