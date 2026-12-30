import 'dart:async';
import 'dart:io';

import 'package:postgres/postgres.dart';

/// Configuration for PostgreSQL connection.
class PostgresConfig {
  const PostgresConfig({
    required this.host,
    required this.port,
    required this.database,
    required this.username,
    required this.password,
    this.requireTls = true,
    this.verifyCertificate = true,
  });

  final String host;
  final int port;
  final String database;
  final String username;
  final String password;
  final bool requireTls;

  /// Whether the server's TLS certificate is validated. Only relevant
  /// when [requireTls] is on; switch off for self-signed certificates.
  final bool verifyCertificate;
}

/// The sync server's schema is older than this client requires.
class SyncSchemaOutdatedException implements Exception {
  const SyncSchemaOutdatedException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Direct PostgreSQL connection client for sync operations.
class PostgresSyncClient {
  PostgresSyncClient({required this.config});

  /// Maximum number of records per batched INSERT statement.
  static const batchSize = 50;

  /// Maximum number of records one [pullRecords] call returns. A page is
  /// saved in one local transaction, during which the rest of the app
  /// waits for the database, so it should stay small.
  static const pullPageSize = 200;

  /// Whitelist of table names the sync pipeline is allowed to touch.
  /// Table and column names are interpolated into SQL (they can't be bound
  /// as parameters), so we restrict them here to prevent any future code
  /// path from piping user-controlled strings into the DDL surface.
  static const _allowedTables = {
    'media_items',
    'shelves',
    'shelf_items',
    'tags',
    'media_item_tags',
    'borrowers',
    'loans',
    'locations',
    'series',
  };

  /// Singular `sync_log.entity_type` → remote table name mapping.
  ///
  /// The previous implementation appended a literal `s` to derive the
  /// table, which silently produced `shelfs` / `seriess` (rejected by
  /// the allow-list above) and broke every push for those entities.
  /// Maintain this map alongside `_allowedTables` whenever a new
  /// syncable entity is added.
  ///
  /// The order is the order of upload: a table comes after those its
  /// foreign keys refer to, or the server would reject its rows.
  static const _tableByEntityType = <String, String>{
    'location': 'locations',
    'series': 'series',
    'shelf': 'shelves',
    'tag': 'tags',
    'borrower': 'borrowers',
    'media_item': 'media_items',
    'loan': 'loans',
    'shelf_item': 'shelf_items',
    'media_item_tag': 'media_item_tags',
  };

  /// Every `sync_log.entity_type`, in the order to upload them.
  static final List<String> entityTypesInUploadOrder =
      List.unmodifiable(_tableByEntityType.keys);

  /// Resolve the remote table name for a `sync_log.entity_type` value.
  /// Throws [ArgumentError] if [entityType] is unknown — pushing such a
  /// row would fail at the SQL layer anyway, but failing here surfaces
  /// the typo earlier with a clearer message.
  static String tableForEntityType(String entityType) {
    final table = _tableByEntityType[entityType];
    if (table == null) {
      throw ArgumentError.value(
        entityType,
        'entityType',
        'No remote table mapping (sync_log entity_type unrecognised)',
      );
    }
    return table;
  }

  /// Conflict target (primary-key column list) per table for upserts.
  /// The join tables have composite keys and no `id` column; everything
  /// else conflicts on `id`.
  static const _conflictTargetByTable = <String, List<String>>{
    'shelf_items': ['shelf_id', 'media_item_id'],
    'media_item_tags': ['media_item_id', 'tag_id'],
  };

  static const _defaultConflictTarget = ['id'];

  /// Matches a valid SQL identifier (column or table name).
  static final _identifierRegex = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');

  final PostgresConfig config;
  Connection? _connection;

  /// Serialises concurrent calls on the shared [Connection]. The `postgres`
  /// package runs one query at a time per connection; overlapping awaits
  /// from different callers would otherwise interleave and raise.
  final _connectionLock = _AsyncMutex();

  static void _assertSafeTable(String table) {
    if (!_allowedTables.contains(table)) {
      throw ArgumentError.value(
        table,
        'table',
        'Table not in the sync allow-list',
      );
    }
  }

  static void _assertSafeColumns(Iterable<String> columns) {
    for (final c in columns) {
      if (!_identifierRegex.hasMatch(c)) {
        throw ArgumentError.value(
          c,
          'column',
          'Invalid SQL identifier',
        );
      }
    }
  }

  /// Builds a multi-row INSERT ... ON CONFLICT SQL statement for batch upserts.
  ///
  /// An existing row is replaced only if the record is at least as new,
  /// or if the row has not changed since the pull that [sinceTxid] comes
  /// from (#143). In the second case the edit was made with that version
  /// in view, so it counts as later even if this device's clock is behind.
  /// Equal timestamps must pass: a resolved conflict keeps the remote
  /// row's `updated_at`, and an upload may be repeated after a crash.
  ///
  /// The statement returns the key columns of every row it wrote.
  ///
  /// Returns the generated SQL string and ordered parameter list.
  /// Exposed as static for testability without requiring a live connection.
  static ({String sql, List<dynamic> params}) buildBatchUpsertSql(
    String table,
    List<Map<String, dynamic>> records, {
    int? sinceTxid,
  }) {
    _assertSafeTable(table);
    final columns = records.first.keys.toList();
    _assertSafeColumns(columns);
    final params = <dynamic>[];
    final valueClauses = <String>[];

    for (var i = 0; i < records.length; i++) {
      final placeholders = <String>[];
      for (var j = 0; j < columns.length; j++) {
        final paramIndex = i * columns.length + j + 1;
        placeholders.add('\$$paramIndex');
        params.add(records[i][columns[j]]);
      }
      valueClauses.add('(${placeholders.join(', ')})');
    }

    final conflictTarget =
        _conflictTargetByTable[table] ?? _defaultConflictTarget;
    final updates = columns
        .where((c) => !conflictTarget.contains(c))
        .map((c) => '$c = EXCLUDED.$c')
        .join(', ');

    var unchanged = '';
    if (sinceTxid != null) {
      params.add(sinceTxid);
      unchanged = '$table.change_txid < \$${params.length} OR ';
    }

    final sql = 'INSERT INTO $table (${columns.join(', ')}) '
        'VALUES ${valueClauses.join(', ')} '
        'ON CONFLICT (${conflictTarget.join(', ')}) DO UPDATE SET $updates '
        'WHERE $unchanged$table.updated_at <= EXCLUDED.updated_at '
        'RETURNING ${conflictTarget.join(', ')}';

    return (sql: sql, params: params);
  }

  /// Builds a `SELECT * ... WHERE id IN (...)` statement with one named
  /// parameter per id. Exposed as static for testability without
  /// requiring a live connection.
  static ({String sql, Map<String, dynamic> params}) buildSelectByIdsSql(
    String table,
    List<String> ids,
  ) {
    _assertSafeTable(table);
    final params = <String, dynamic>{};
    final placeholders = <String>[];
    for (var i = 0; i < ids.length; i++) {
      params['id$i'] = ids[i];
      placeholders.add('@id$i');
    }
    final sql =
        'SELECT * FROM $table WHERE id IN (${placeholders.join(', ')})';
    return (sql: sql, params: params);
  }

  /// Builds the statement for one [pullRecords] page. Exposed as static
  /// for testability without requiring a live connection.
  ///
  /// The pages are cut by key rather than by OFFSET: a key never changes,
  /// so a row written between two pages cannot shift others out of view.
  static ({String sql, Map<String, dynamic> params}) buildPullPageSql(
    String table, {
    int? sinceTxid,
    Map<String, dynamic>? after,
  }) {
    _assertSafeTable(table);
    final key = _conflictTargetByTable[table] ?? _defaultConflictTarget;
    final columns = key.join(', ');
    final conditions = [
      if (sinceTxid != null) 'change_txid >= @txid',
      if (after != null)
        '($columns) > (${key.map((c) => '@after_$c').join(', ')})',
    ];
    final where =
        conditions.isEmpty ? '' : 'WHERE ${conditions.join(' AND ')} ';
    return (
      sql: 'SELECT * FROM $table ${where}ORDER BY $columns LIMIT $pullPageSize',
      params: {
        'txid': ?sinceTxid,
        if (after != null)
          for (final c in key) 'after_$c': after[c],
      },
    );
  }

  /// Maps [config] to an [SslMode]. `SslMode.require` encrypts but skips
  /// certificate validation, so it is only used when the user has
  /// explicitly opted out of verification (e.g. self-signed certs).
  static SslMode resolveSslMode(PostgresConfig config) {
    if (!config.requireTls) return SslMode.disable;
    return config.verifyCertificate ? SslMode.verifyFull : SslMode.require;
  }

  Future<Connection> _getConnection() async {
    final existing = _connection;
    if (existing != null && existing.isOpen) return existing;

    // Either first connect or the cached Connection was closed by the
    // server (Postgres idle-timeout: 5-30 min). Re-open either way.
    _connection = null;

    final endpoint = Endpoint(
      host: config.host,
      port: config.port,
      database: config.database,
      username: config.username,
      password: config.password,
    );

    final conn = await Connection.open(
      endpoint,
      settings: ConnectionSettings(sslMode: resolveSslMode(config)),
    );
    _connection = conn;
    return conn;
  }

  /// Test connectivity and return true if successful.
  Future<bool> testConnection() async {
    try {
      final conn = await _getConnection();
      final result = await conn.execute('SELECT 1');
      return result.isNotEmpty;
    } on Exception {
      return false;
    }
  }

  /// Whether [error] means that the server could not be reached, rather
  /// than that it rejected what it was sent.
  static bool isConnectionFailure(Object error) =>
      error is SocketException ||
      error is TimeoutException ||
      (error is PgException &&
          (error.severity == Severity.fatal ||
              error.severity == Severity.panic));

  /// Push a batch of records to Postgres using multi-row INSERT statements.
  ///
  /// The columns are taken from the first record, so every record must
  /// have the same ones, and no two may be the same row.
  ///
  /// Records are split into chunks of [batchSize] to avoid overly large
  /// queries whilst still minimising round-trips.
  ///
  /// Returns the records the server refused because another device has
  /// written a newer version since the pull that [sinceTxid] comes from
  /// (null if there has been none). See [buildBatchUpsertSql].
  Future<List<Map<String, dynamic>>> upsertRecords(
    String table,
    List<Map<String, dynamic>> records, {
    int? sinceTxid,
  }) async {
    if (records.isEmpty) return const [];
    _assertSafeTable(table);
    final keyColumns = _conflictTargetByTable[table] ?? _defaultConflictTarget;
    String keyOf(Map<String, dynamic> row) =>
        keyColumns.map((c) => row[c]).join('|');
    return _connectionLock.synchronized(() async {
      final conn = await _getConnection();
      final refused = <Map<String, dynamic>>[];
      for (var i = 0; i < records.length; i += batchSize) {
        final batch = records.sublist(
          i,
          i + batchSize > records.length ? records.length : i + batchSize,
        );
        final (:sql, :params) =
            buildBatchUpsertSql(table, batch, sinceTxid: sinceTxid);
        final result = await conn.execute(sql, parameters: params);
        final written = {for (final row in result) keyOf(row.toColumnMap())};
        refused.addAll(batch.where((r) => !written.contains(keyOf(r))));
      }
      return refused;
    });
  }

  /// Pull one page of the rows written by a transaction at or after
  /// [sinceTxid] (the horizon stored by the previous pull), or of the
  /// whole table when [sinceTxid] is null. See [fetchPullHorizon].
  ///
  /// Returns at most [pullPageSize] rows, in key order. If the page is
  /// full, pass its last row as [after] to get the next one.
  Future<List<Map<String, dynamic>>> pullRecords(
    String table, {
    int? sinceTxid,
    Map<String, dynamic>? after,
  }) async {
    final (:sql, :params) =
        buildPullPageSql(table, sinceTxid: sinceTxid, after: after);
    return _connectionLock.synchronized(() async {
      final conn = await _getConnection();
      final result = await conn.execute(Sql.named(sql), parameters: params);
      return result.map((row) => row.toColumnMap()).toList();
    });
  }

  /// The number of rows [pullRecords] would return over all its pages.
  Future<int> countRecords(String table, {int? sinceTxid}) async {
    _assertSafeTable(table);
    final where = sinceTxid == null ? '' : ' WHERE change_txid >= @txid';
    return _connectionLock.synchronized(() async {
      final conn = await _getConnection();
      final result = await conn.execute(
        Sql.named('SELECT count(*) FROM $table$where'),
        parameters: {'txid': ?sinceTxid},
      );
      return result.first.first! as int;
    });
  }

  /// Pull only the rows whose ids appear in [ids]. Used by conflict
  /// resolution to fetch the conflicted rows directly instead of
  /// downloading the whole table.
  Future<List<Map<String, dynamic>>> pullRecordsByIds(
    String table,
    List<String> ids,
  ) async {
    _assertSafeTable(table);
    if (ids.isEmpty) return const [];
    return _connectionLock.synchronized(() async {
      final conn = await _getConnection();
      final (:sql, :params) = buildSelectByIdsSql(table, ids);
      final result = await conn.execute(
        Sql.named(sql),
        parameters: params,
      );
      return result.map((row) => row.toColumnMap()).toList();
    });
  }

  /// Reads the pull horizon and whether migration 008 (the change
  /// cursor) has been applied. Exposed for testability.
  static const String pullHorizonSql =
      'SELECT pg_snapshot_xmin(pg_current_snapshot())::text::bigint AS txid, '
      'EXISTS (SELECT 1 FROM information_schema.columns '
      "WHERE table_schema = current_schema() AND table_name = 'media_items' "
      "AND column_name = 'change_txid') AS ready";

  /// Returns the pull horizon: every transaction with a lower id has
  /// finished, so rows they wrote are visible now. Must be read before
  /// any table in a pull; the next pull fetches `change_txid >= horizon`,
  /// which includes every transaction still running at this moment —
  /// however late it commits (#131).
  ///
  /// Throws [SyncSchemaOutdatedException] when the server has not had
  /// migration 008 applied.
  Future<int> fetchPullHorizon() {
    return _connectionLock.synchronized(() async {
      final conn = await _getConnection();
      final row = (await conn.execute(pullHorizonSql)).first.toColumnMap();
      if (row['ready'] != true) {
        throw const SyncSchemaOutdatedException(
          'The sync server needs migration 008_change_cursor.sql '
          '(PostgreSQL 13 or later) before this version can sync.',
        );
      }
      final value = row['txid'];
      if (value is int) return value;
      if (value is BigInt) return value.toInt();
      throw StateError('Unexpected pull horizon result: $value');
    });
  }

  /// Lightweight connectivity check using `SELECT 1` with a 5-second timeout.
  /// Returns a [ConnectionHealth] status.
  Future<ConnectionHealth> ping() async {
    try {
      final conn = await _getConnection().timeout(
        const Duration(seconds: 5),
        onTimeout: () => throw TimeoutException('Connection timed out'),
      );
      final result = await conn
          .execute('SELECT 1')
          .timeout(const Duration(seconds: 5));
      return result.isNotEmpty
          ? ConnectionHealth.connected
          : ConnectionHealth.disconnected;
    } on TimeoutException {
      return ConnectionHealth.timeout;
    } on Exception {
      // Reset connection so next attempt creates a fresh one
      _connection = null;
      return ConnectionHealth.disconnected;
    }
  }

  /// Close the connection.
  Future<void> close() async {
    await _connection?.close();
    _connection = null;
  }
}

/// The health status of the PostgreSQL connection.
enum ConnectionHealth {
  connected,
  disconnected,
  timeout,
  unconfigured,
}

/// Minimal single-slot async mutex. Serialises access to the shared
/// `postgres` [Connection] (the package is single-threaded per connection,
/// so overlapping awaits from different callers can't safely interleave).
class _AsyncMutex {
  Future<void>? _head;

  Future<T> synchronized<T>(Future<T> Function() body) {
    final prev = _head;
    final completer = Completer<void>();
    _head = completer.future;

    return () async {
      if (prev != null) {
        try {
          await prev;
        } catch (_) {
          // Ignore prior-block errors; our body runs on a clean slate.
        }
      }
      try {
        return await body();
      } finally {
        completer.complete();
        if (identical(_head, completer.future)) _head = null;
      }
    }();
  }
}
