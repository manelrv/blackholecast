// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_database.dart';

// ignore_for_file: type=lint
class TranscriptLines extends Table
    with TableInfo<TranscriptLines, TranscriptLineRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  TranscriptLines(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'NOT NULL PRIMARY KEY',
  );
  static const VerificationMeta _feedUrlMeta = const VerificationMeta(
    'feedUrl',
  );
  late final GeneratedColumn<String> feedUrl = GeneratedColumn<String>(
    'feed_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _guidMeta = const VerificationMeta('guid');
  late final GeneratedColumn<String> guid = GeneratedColumn<String>(
    'guid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _startMsMeta = const VerificationMeta(
    'startMs',
  );
  late final GeneratedColumn<int> startMs = GeneratedColumn<int>(
    'start_ms',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _text$Meta = const VerificationMeta('text\$');
  late final GeneratedColumn<String> text$ = GeneratedColumn<String>(
    'text',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [id, feedUrl, guid, startMs, text$];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'transcript_lines';
  @override
  VerificationContext validateIntegrity(
    Insertable<TranscriptLineRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('feed_url')) {
      context.handle(
        _feedUrlMeta,
        feedUrl.isAcceptableOrUnknown(data['feed_url']!, _feedUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_feedUrlMeta);
    }
    if (data.containsKey('guid')) {
      context.handle(
        _guidMeta,
        guid.isAcceptableOrUnknown(data['guid']!, _guidMeta),
      );
    } else if (isInserting) {
      context.missing(_guidMeta);
    }
    if (data.containsKey('start_ms')) {
      context.handle(
        _startMsMeta,
        startMs.isAcceptableOrUnknown(data['start_ms']!, _startMsMeta),
      );
    }
    if (data.containsKey('text')) {
      context.handle(
        _text$Meta,
        text$.isAcceptableOrUnknown(data['text']!, _text$Meta),
      );
    } else if (isInserting) {
      context.missing(_text$Meta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  TranscriptLineRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return TranscriptLineRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      feedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_url'],
      )!,
      guid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}guid'],
      )!,
      startMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}start_ms'],
      ),
      text$: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}text'],
      )!,
    );
  }

  @override
  TranscriptLines createAlias(String alias) {
    return TranscriptLines(attachedDatabase, alias);
  }

  @override
  bool get dontWriteConstraints => true;
}

class TranscriptLineRow extends DataClass
    implements Insertable<TranscriptLineRow> {
  final int id;
  final String feedUrl;
  final String guid;
  final int? startMs;
  final String text$;
  const TranscriptLineRow({
    required this.id,
    required this.feedUrl,
    required this.guid,
    this.startMs,
    required this.text$,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['feed_url'] = Variable<String>(feedUrl);
    map['guid'] = Variable<String>(guid);
    if (!nullToAbsent || startMs != null) {
      map['start_ms'] = Variable<int>(startMs);
    }
    map['text'] = Variable<String>(text$);
    return map;
  }

  TranscriptLinesCompanion toCompanion(bool nullToAbsent) {
    return TranscriptLinesCompanion(
      id: Value(id),
      feedUrl: Value(feedUrl),
      guid: Value(guid),
      startMs: startMs == null && nullToAbsent
          ? const Value.absent()
          : Value(startMs),
      text$: Value(text$),
    );
  }

  factory TranscriptLineRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return TranscriptLineRow(
      id: serializer.fromJson<int>(json['id']),
      feedUrl: serializer.fromJson<String>(json['feed_url']),
      guid: serializer.fromJson<String>(json['guid']),
      startMs: serializer.fromJson<int?>(json['start_ms']),
      text$: serializer.fromJson<String>(json['text']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'feed_url': serializer.toJson<String>(feedUrl),
      'guid': serializer.toJson<String>(guid),
      'start_ms': serializer.toJson<int?>(startMs),
      'text': serializer.toJson<String>(text$),
    };
  }

  TranscriptLineRow copyWith({
    int? id,
    String? feedUrl,
    String? guid,
    Value<int?> startMs = const Value.absent(),
    String? text$,
  }) => TranscriptLineRow(
    id: id ?? this.id,
    feedUrl: feedUrl ?? this.feedUrl,
    guid: guid ?? this.guid,
    startMs: startMs.present ? startMs.value : this.startMs,
    text$: text$ ?? this.text$,
  );
  TranscriptLineRow copyWithCompanion(TranscriptLinesCompanion data) {
    return TranscriptLineRow(
      id: data.id.present ? data.id.value : this.id,
      feedUrl: data.feedUrl.present ? data.feedUrl.value : this.feedUrl,
      guid: data.guid.present ? data.guid.value : this.guid,
      startMs: data.startMs.present ? data.startMs.value : this.startMs,
      text$: data.text$.present ? data.text$.value : this.text$,
    );
  }

  @override
  String toString() {
    return (StringBuffer('TranscriptLineRow(')
          ..write('id: $id, ')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('startMs: $startMs, ')
          ..write('text\$: ${text$}')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, feedUrl, guid, startMs, text$);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TranscriptLineRow &&
          other.id == this.id &&
          other.feedUrl == this.feedUrl &&
          other.guid == this.guid &&
          other.startMs == this.startMs &&
          other.text$ == this.text$);
}

class TranscriptLinesCompanion extends UpdateCompanion<TranscriptLineRow> {
  final Value<int> id;
  final Value<String> feedUrl;
  final Value<String> guid;
  final Value<int?> startMs;
  final Value<String> text$;
  const TranscriptLinesCompanion({
    this.id = const Value.absent(),
    this.feedUrl = const Value.absent(),
    this.guid = const Value.absent(),
    this.startMs = const Value.absent(),
    this.text$ = const Value.absent(),
  });
  TranscriptLinesCompanion.insert({
    this.id = const Value.absent(),
    required String feedUrl,
    required String guid,
    this.startMs = const Value.absent(),
    required String text$,
  }) : feedUrl = Value(feedUrl),
       guid = Value(guid),
       text$ = Value(text$);
  static Insertable<TranscriptLineRow> custom({
    Expression<int>? id,
    Expression<String>? feedUrl,
    Expression<String>? guid,
    Expression<int>? startMs,
    Expression<String>? text$,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (feedUrl != null) 'feed_url': feedUrl,
      if (guid != null) 'guid': guid,
      if (startMs != null) 'start_ms': startMs,
      if (text$ != null) 'text': text$,
    });
  }

  TranscriptLinesCompanion copyWith({
    Value<int>? id,
    Value<String>? feedUrl,
    Value<String>? guid,
    Value<int?>? startMs,
    Value<String>? text$,
  }) {
    return TranscriptLinesCompanion(
      id: id ?? this.id,
      feedUrl: feedUrl ?? this.feedUrl,
      guid: guid ?? this.guid,
      startMs: startMs ?? this.startMs,
      text$: text$ ?? this.text$,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (feedUrl.present) {
      map['feed_url'] = Variable<String>(feedUrl.value);
    }
    if (guid.present) {
      map['guid'] = Variable<String>(guid.value);
    }
    if (startMs.present) {
      map['start_ms'] = Variable<int>(startMs.value);
    }
    if (text$.present) {
      map['text'] = Variable<String>(text$.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TranscriptLinesCompanion(')
          ..write('id: $id, ')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('startMs: $startMs, ')
          ..write('text\$: ${text$}')
          ..write(')'))
        .toString();
  }
}

class TranscriptSearch extends Table
    with
        TableInfo<TranscriptSearch, TranscriptSearchData>,
        VirtualTableInfo<TranscriptSearch, TranscriptSearchData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  TranscriptSearch(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _text$Meta = const VerificationMeta('text\$');
  late final GeneratedColumn<String> text$ = GeneratedColumn<String>(
    'text',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: '',
  );
  @override
  List<GeneratedColumn> get $columns => [text$];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'transcript_search';
  @override
  VerificationContext validateIntegrity(
    Insertable<TranscriptSearchData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('text')) {
      context.handle(
        _text$Meta,
        text$.isAcceptableOrUnknown(data['text']!, _text$Meta),
      );
    } else if (isInserting) {
      context.missing(_text$Meta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => const {};
  @override
  TranscriptSearchData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return TranscriptSearchData(
      text$: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}text'],
      )!,
    );
  }

  @override
  TranscriptSearch createAlias(String alias) {
    return TranscriptSearch(attachedDatabase, alias);
  }

  @override
  bool get dontWriteConstraints => true;
  @override
  String get moduleAndArgs =>
      'fts5(text, content = \'transcript_lines\', content_rowid = \'id\', tokenize = \'unicode61 remove_diacritics 2\', prefix = \'2 3\')';
}

class TranscriptSearchData extends DataClass
    implements Insertable<TranscriptSearchData> {
  final String text$;
  const TranscriptSearchData({required this.text$});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['text'] = Variable<String>(text$);
    return map;
  }

  TranscriptSearchCompanion toCompanion(bool nullToAbsent) {
    return TranscriptSearchCompanion(text$: Value(text$));
  }

  factory TranscriptSearchData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return TranscriptSearchData(
      text$: serializer.fromJson<String>(json['text']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{'text': serializer.toJson<String>(text$)};
  }

  TranscriptSearchData copyWith({String? text$}) =>
      TranscriptSearchData(text$: text$ ?? this.text$);
  TranscriptSearchData copyWithCompanion(TranscriptSearchCompanion data) {
    return TranscriptSearchData(
      text$: data.text$.present ? data.text$.value : this.text$,
    );
  }

  @override
  String toString() {
    return (StringBuffer('TranscriptSearchData(')
          ..write('text\$: ${text$}')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => text$.hashCode;
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TranscriptSearchData && other.text$ == this.text$);
}

class TranscriptSearchCompanion extends UpdateCompanion<TranscriptSearchData> {
  final Value<String> text$;
  final Value<int> rowid;
  const TranscriptSearchCompanion({
    this.text$ = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  TranscriptSearchCompanion.insert({
    required String text$,
    this.rowid = const Value.absent(),
  }) : text$ = Value(text$);
  static Insertable<TranscriptSearchData> custom({
    Expression<String>? text$,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (text$ != null) 'text': text$,
      if (rowid != null) 'rowid': rowid,
    });
  }

  TranscriptSearchCompanion copyWith({
    Value<String>? text$,
    Value<int>? rowid,
  }) {
    return TranscriptSearchCompanion(
      text$: text$ ?? this.text$,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (text$.present) {
      map['text'] = Variable<String>(text$.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TranscriptSearchCompanion(')
          ..write('text\$: ${text$}, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class TranscriptIndexed extends Table
    with TableInfo<TranscriptIndexed, TranscriptIndexedRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  TranscriptIndexed(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _feedUrlMeta = const VerificationMeta(
    'feedUrl',
  );
  late final GeneratedColumn<String> feedUrl = GeneratedColumn<String>(
    'feed_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _guidMeta = const VerificationMeta('guid');
  late final GeneratedColumn<String> guid = GeneratedColumn<String>(
    'guid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _sourceMeta = const VerificationMeta('source');
  late final GeneratedColumn<String> source = GeneratedColumn<String>(
    'source',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _lineCountMeta = const VerificationMeta(
    'lineCount',
  );
  late final GeneratedColumn<int> lineCount = GeneratedColumn<int>(
    'line_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _fileStampMeta = const VerificationMeta(
    'fileStamp',
  );
  late final GeneratedColumn<String> fileStamp = GeneratedColumn<String>(
    'file_stamp',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [
    feedUrl,
    guid,
    source,
    lineCount,
    fileStamp,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'transcript_indexed';
  @override
  VerificationContext validateIntegrity(
    Insertable<TranscriptIndexedRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('feed_url')) {
      context.handle(
        _feedUrlMeta,
        feedUrl.isAcceptableOrUnknown(data['feed_url']!, _feedUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_feedUrlMeta);
    }
    if (data.containsKey('guid')) {
      context.handle(
        _guidMeta,
        guid.isAcceptableOrUnknown(data['guid']!, _guidMeta),
      );
    } else if (isInserting) {
      context.missing(_guidMeta);
    }
    if (data.containsKey('source')) {
      context.handle(
        _sourceMeta,
        source.isAcceptableOrUnknown(data['source']!, _sourceMeta),
      );
    } else if (isInserting) {
      context.missing(_sourceMeta);
    }
    if (data.containsKey('line_count')) {
      context.handle(
        _lineCountMeta,
        lineCount.isAcceptableOrUnknown(data['line_count']!, _lineCountMeta),
      );
    } else if (isInserting) {
      context.missing(_lineCountMeta);
    }
    if (data.containsKey('file_stamp')) {
      context.handle(
        _fileStampMeta,
        fileStamp.isAcceptableOrUnknown(data['file_stamp']!, _fileStampMeta),
      );
    } else if (isInserting) {
      context.missing(_fileStampMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {feedUrl, guid};
  @override
  TranscriptIndexedRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return TranscriptIndexedRow(
      feedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_url'],
      )!,
      guid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}guid'],
      )!,
      source: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source'],
      )!,
      lineCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}line_count'],
      )!,
      fileStamp: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}file_stamp'],
      )!,
    );
  }

  @override
  TranscriptIndexed createAlias(String alias) {
    return TranscriptIndexed(attachedDatabase, alias);
  }

  @override
  bool get withoutRowId => true;
  @override
  List<String> get customConstraints => const ['PRIMARY KEY(feed_url, guid)'];
  @override
  bool get dontWriteConstraints => true;
}

class TranscriptIndexedRow extends DataClass
    implements Insertable<TranscriptIndexedRow> {
  final String feedUrl;
  final String guid;
  final String source;
  final int lineCount;
  final String fileStamp;
  const TranscriptIndexedRow({
    required this.feedUrl,
    required this.guid,
    required this.source,
    required this.lineCount,
    required this.fileStamp,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['feed_url'] = Variable<String>(feedUrl);
    map['guid'] = Variable<String>(guid);
    map['source'] = Variable<String>(source);
    map['line_count'] = Variable<int>(lineCount);
    map['file_stamp'] = Variable<String>(fileStamp);
    return map;
  }

  TranscriptIndexedCompanion toCompanion(bool nullToAbsent) {
    return TranscriptIndexedCompanion(
      feedUrl: Value(feedUrl),
      guid: Value(guid),
      source: Value(source),
      lineCount: Value(lineCount),
      fileStamp: Value(fileStamp),
    );
  }

  factory TranscriptIndexedRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return TranscriptIndexedRow(
      feedUrl: serializer.fromJson<String>(json['feed_url']),
      guid: serializer.fromJson<String>(json['guid']),
      source: serializer.fromJson<String>(json['source']),
      lineCount: serializer.fromJson<int>(json['line_count']),
      fileStamp: serializer.fromJson<String>(json['file_stamp']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'feed_url': serializer.toJson<String>(feedUrl),
      'guid': serializer.toJson<String>(guid),
      'source': serializer.toJson<String>(source),
      'line_count': serializer.toJson<int>(lineCount),
      'file_stamp': serializer.toJson<String>(fileStamp),
    };
  }

  TranscriptIndexedRow copyWith({
    String? feedUrl,
    String? guid,
    String? source,
    int? lineCount,
    String? fileStamp,
  }) => TranscriptIndexedRow(
    feedUrl: feedUrl ?? this.feedUrl,
    guid: guid ?? this.guid,
    source: source ?? this.source,
    lineCount: lineCount ?? this.lineCount,
    fileStamp: fileStamp ?? this.fileStamp,
  );
  TranscriptIndexedRow copyWithCompanion(TranscriptIndexedCompanion data) {
    return TranscriptIndexedRow(
      feedUrl: data.feedUrl.present ? data.feedUrl.value : this.feedUrl,
      guid: data.guid.present ? data.guid.value : this.guid,
      source: data.source.present ? data.source.value : this.source,
      lineCount: data.lineCount.present ? data.lineCount.value : this.lineCount,
      fileStamp: data.fileStamp.present ? data.fileStamp.value : this.fileStamp,
    );
  }

  @override
  String toString() {
    return (StringBuffer('TranscriptIndexedRow(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('source: $source, ')
          ..write('lineCount: $lineCount, ')
          ..write('fileStamp: $fileStamp')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(feedUrl, guid, source, lineCount, fileStamp);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TranscriptIndexedRow &&
          other.feedUrl == this.feedUrl &&
          other.guid == this.guid &&
          other.source == this.source &&
          other.lineCount == this.lineCount &&
          other.fileStamp == this.fileStamp);
}

class TranscriptIndexedCompanion extends UpdateCompanion<TranscriptIndexedRow> {
  final Value<String> feedUrl;
  final Value<String> guid;
  final Value<String> source;
  final Value<int> lineCount;
  final Value<String> fileStamp;
  const TranscriptIndexedCompanion({
    this.feedUrl = const Value.absent(),
    this.guid = const Value.absent(),
    this.source = const Value.absent(),
    this.lineCount = const Value.absent(),
    this.fileStamp = const Value.absent(),
  });
  TranscriptIndexedCompanion.insert({
    required String feedUrl,
    required String guid,
    required String source,
    required int lineCount,
    required String fileStamp,
  }) : feedUrl = Value(feedUrl),
       guid = Value(guid),
       source = Value(source),
       lineCount = Value(lineCount),
       fileStamp = Value(fileStamp);
  static Insertable<TranscriptIndexedRow> custom({
    Expression<String>? feedUrl,
    Expression<String>? guid,
    Expression<String>? source,
    Expression<int>? lineCount,
    Expression<String>? fileStamp,
  }) {
    return RawValuesInsertable({
      if (feedUrl != null) 'feed_url': feedUrl,
      if (guid != null) 'guid': guid,
      if (source != null) 'source': source,
      if (lineCount != null) 'line_count': lineCount,
      if (fileStamp != null) 'file_stamp': fileStamp,
    });
  }

  TranscriptIndexedCompanion copyWith({
    Value<String>? feedUrl,
    Value<String>? guid,
    Value<String>? source,
    Value<int>? lineCount,
    Value<String>? fileStamp,
  }) {
    return TranscriptIndexedCompanion(
      feedUrl: feedUrl ?? this.feedUrl,
      guid: guid ?? this.guid,
      source: source ?? this.source,
      lineCount: lineCount ?? this.lineCount,
      fileStamp: fileStamp ?? this.fileStamp,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (feedUrl.present) {
      map['feed_url'] = Variable<String>(feedUrl.value);
    }
    if (guid.present) {
      map['guid'] = Variable<String>(guid.value);
    }
    if (source.present) {
      map['source'] = Variable<String>(source.value);
    }
    if (lineCount.present) {
      map['line_count'] = Variable<int>(lineCount.value);
    }
    if (fileStamp.present) {
      map['file_stamp'] = Variable<String>(fileStamp.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TranscriptIndexedCompanion(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('source: $source, ')
          ..write('lineCount: $lineCount, ')
          ..write('fileStamp: $fileStamp')
          ..write(')'))
        .toString();
  }
}

class EpisodeSearch extends Table
    with
        TableInfo<EpisodeSearch, EpisodeSearchData>,
        VirtualTableInfo<EpisodeSearch, EpisodeSearchData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  EpisodeSearch(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _feedUrlMeta = const VerificationMeta(
    'feedUrl',
  );
  late final GeneratedColumn<String> feedUrl = GeneratedColumn<String>(
    'feed_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: '',
  );
  static const VerificationMeta _guidMeta = const VerificationMeta('guid');
  late final GeneratedColumn<String> guid = GeneratedColumn<String>(
    'guid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: '',
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: '',
  );
  static const VerificationMeta _notesMeta = const VerificationMeta('notes');
  late final GeneratedColumn<String> notes = GeneratedColumn<String>(
    'notes',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: '',
  );
  @override
  List<GeneratedColumn> get $columns => [feedUrl, guid, title, notes];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'episode_search';
  @override
  VerificationContext validateIntegrity(
    Insertable<EpisodeSearchData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('feed_url')) {
      context.handle(
        _feedUrlMeta,
        feedUrl.isAcceptableOrUnknown(data['feed_url']!, _feedUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_feedUrlMeta);
    }
    if (data.containsKey('guid')) {
      context.handle(
        _guidMeta,
        guid.isAcceptableOrUnknown(data['guid']!, _guidMeta),
      );
    } else if (isInserting) {
      context.missing(_guidMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('notes')) {
      context.handle(
        _notesMeta,
        notes.isAcceptableOrUnknown(data['notes']!, _notesMeta),
      );
    } else if (isInserting) {
      context.missing(_notesMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => const {};
  @override
  EpisodeSearchData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return EpisodeSearchData(
      feedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_url'],
      )!,
      guid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}guid'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      notes: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}notes'],
      )!,
    );
  }

  @override
  EpisodeSearch createAlias(String alias) {
    return EpisodeSearch(attachedDatabase, alias);
  }

  @override
  bool get dontWriteConstraints => true;
  @override
  String get moduleAndArgs =>
      'fts5(feed_url UNINDEXED, guid UNINDEXED, title, notes, tokenize = \'unicode61 remove_diacritics 2\')';
}

class EpisodeSearchData extends DataClass
    implements Insertable<EpisodeSearchData> {
  final String feedUrl;
  final String guid;
  final String title;
  final String notes;
  const EpisodeSearchData({
    required this.feedUrl,
    required this.guid,
    required this.title,
    required this.notes,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['feed_url'] = Variable<String>(feedUrl);
    map['guid'] = Variable<String>(guid);
    map['title'] = Variable<String>(title);
    map['notes'] = Variable<String>(notes);
    return map;
  }

  EpisodeSearchCompanion toCompanion(bool nullToAbsent) {
    return EpisodeSearchCompanion(
      feedUrl: Value(feedUrl),
      guid: Value(guid),
      title: Value(title),
      notes: Value(notes),
    );
  }

  factory EpisodeSearchData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return EpisodeSearchData(
      feedUrl: serializer.fromJson<String>(json['feed_url']),
      guid: serializer.fromJson<String>(json['guid']),
      title: serializer.fromJson<String>(json['title']),
      notes: serializer.fromJson<String>(json['notes']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'feed_url': serializer.toJson<String>(feedUrl),
      'guid': serializer.toJson<String>(guid),
      'title': serializer.toJson<String>(title),
      'notes': serializer.toJson<String>(notes),
    };
  }

  EpisodeSearchData copyWith({
    String? feedUrl,
    String? guid,
    String? title,
    String? notes,
  }) => EpisodeSearchData(
    feedUrl: feedUrl ?? this.feedUrl,
    guid: guid ?? this.guid,
    title: title ?? this.title,
    notes: notes ?? this.notes,
  );
  EpisodeSearchData copyWithCompanion(EpisodeSearchCompanion data) {
    return EpisodeSearchData(
      feedUrl: data.feedUrl.present ? data.feedUrl.value : this.feedUrl,
      guid: data.guid.present ? data.guid.value : this.guid,
      title: data.title.present ? data.title.value : this.title,
      notes: data.notes.present ? data.notes.value : this.notes,
    );
  }

  @override
  String toString() {
    return (StringBuffer('EpisodeSearchData(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('title: $title, ')
          ..write('notes: $notes')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(feedUrl, guid, title, notes);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is EpisodeSearchData &&
          other.feedUrl == this.feedUrl &&
          other.guid == this.guid &&
          other.title == this.title &&
          other.notes == this.notes);
}

class EpisodeSearchCompanion extends UpdateCompanion<EpisodeSearchData> {
  final Value<String> feedUrl;
  final Value<String> guid;
  final Value<String> title;
  final Value<String> notes;
  final Value<int> rowid;
  const EpisodeSearchCompanion({
    this.feedUrl = const Value.absent(),
    this.guid = const Value.absent(),
    this.title = const Value.absent(),
    this.notes = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  EpisodeSearchCompanion.insert({
    required String feedUrl,
    required String guid,
    required String title,
    required String notes,
    this.rowid = const Value.absent(),
  }) : feedUrl = Value(feedUrl),
       guid = Value(guid),
       title = Value(title),
       notes = Value(notes);
  static Insertable<EpisodeSearchData> custom({
    Expression<String>? feedUrl,
    Expression<String>? guid,
    Expression<String>? title,
    Expression<String>? notes,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (feedUrl != null) 'feed_url': feedUrl,
      if (guid != null) 'guid': guid,
      if (title != null) 'title': title,
      if (notes != null) 'notes': notes,
      if (rowid != null) 'rowid': rowid,
    });
  }

  EpisodeSearchCompanion copyWith({
    Value<String>? feedUrl,
    Value<String>? guid,
    Value<String>? title,
    Value<String>? notes,
    Value<int>? rowid,
  }) {
    return EpisodeSearchCompanion(
      feedUrl: feedUrl ?? this.feedUrl,
      guid: guid ?? this.guid,
      title: title ?? this.title,
      notes: notes ?? this.notes,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (feedUrl.present) {
      map['feed_url'] = Variable<String>(feedUrl.value);
    }
    if (guid.present) {
      map['guid'] = Variable<String>(guid.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (notes.present) {
      map['notes'] = Variable<String>(notes.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('EpisodeSearchCompanion(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('title: $title, ')
          ..write('notes: $notes, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $PodcastsTable extends Podcasts
    with TableInfo<$PodcastsTable, PodcastRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PodcastsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _feedUrlMeta = const VerificationMeta(
    'feedUrl',
  );
  @override
  late final GeneratedColumn<String> feedUrl = GeneratedColumn<String>(
    'feed_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _authorMeta = const VerificationMeta('author');
  @override
  late final GeneratedColumn<String> author = GeneratedColumn<String>(
    'author',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _descriptionMeta = const VerificationMeta(
    'description',
  );
  @override
  late final GeneratedColumn<String> description = GeneratedColumn<String>(
    'description',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _linkMeta = const VerificationMeta('link');
  @override
  late final GeneratedColumn<String> link = GeneratedColumn<String>(
    'link',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _imageUrlMeta = const VerificationMeta(
    'imageUrl',
  );
  @override
  late final GeneratedColumn<String> imageUrl = GeneratedColumn<String>(
    'image_url',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _languageMeta = const VerificationMeta(
    'language',
  );
  @override
  late final GeneratedColumn<String> language = GeneratedColumn<String>(
    'language',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _typeMeta = const VerificationMeta('type');
  @override
  late final GeneratedColumn<String> type = GeneratedColumn<String>(
    'type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _addedAtMeta = const VerificationMeta(
    'addedAt',
  );
  @override
  late final GeneratedColumn<DateTime> addedAt = GeneratedColumn<DateTime>(
    'added_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _removedMeta = const VerificationMeta(
    'removed',
  );
  @override
  late final GeneratedColumn<bool> removed = GeneratedColumn<bool>(
    'removed',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("removed" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deviceIdMeta = const VerificationMeta(
    'deviceId',
  );
  @override
  late final GeneratedColumn<String> deviceId = GeneratedColumn<String>(
    'device_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _etagMeta = const VerificationMeta('etag');
  @override
  late final GeneratedColumn<String> etag = GeneratedColumn<String>(
    'etag',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _lastModifiedMeta = const VerificationMeta(
    'lastModified',
  );
  @override
  late final GeneratedColumn<String> lastModified = GeneratedColumn<String>(
    'last_modified',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _bodyHashMeta = const VerificationMeta(
    'bodyHash',
  );
  @override
  late final GeneratedColumn<String> bodyHash = GeneratedColumn<String>(
    'body_hash',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _lastRefreshedAtMeta = const VerificationMeta(
    'lastRefreshedAt',
  );
  @override
  late final GeneratedColumn<DateTime> lastRefreshedAt =
      GeneratedColumn<DateTime>(
        'last_refreshed_at',
        aliasedName,
        true,
        type: DriftSqlType.dateTime,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _refreshErrorMeta = const VerificationMeta(
    'refreshError',
  );
  @override
  late final GeneratedColumn<String> refreshError = GeneratedColumn<String>(
    'refresh_error',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _revisionMeta = const VerificationMeta(
    'revision',
  );
  @override
  late final GeneratedColumn<int> revision = GeneratedColumn<int>(
    'revision',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _usesCredentialsMeta = const VerificationMeta(
    'usesCredentials',
  );
  @override
  late final GeneratedColumn<bool> usesCredentials = GeneratedColumn<bool>(
    'uses_credentials',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("uses_credentials" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _fundingUrlMeta = const VerificationMeta(
    'fundingUrl',
  );
  @override
  late final GeneratedColumn<String> fundingUrl = GeneratedColumn<String>(
    'funding_url',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _fundingTextMeta = const VerificationMeta(
    'fundingText',
  );
  @override
  late final GeneratedColumn<String> fundingText = GeneratedColumn<String>(
    'funding_text',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _episodeCapMeta = const VerificationMeta(
    'episodeCap',
  );
  @override
  late final GeneratedColumn<int> episodeCap = GeneratedColumn<int>(
    'episode_cap',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _feedEpisodeCountMeta = const VerificationMeta(
    'feedEpisodeCount',
  );
  @override
  late final GeneratedColumn<int> feedEpisodeCount = GeneratedColumn<int>(
    'feed_episode_count',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    feedUrl,
    title,
    author,
    description,
    link,
    imageUrl,
    language,
    type,
    addedAt,
    removed,
    updatedAt,
    deviceId,
    etag,
    lastModified,
    bodyHash,
    lastRefreshedAt,
    refreshError,
    revision,
    usesCredentials,
    fundingUrl,
    fundingText,
    episodeCap,
    feedEpisodeCount,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'podcasts';
  @override
  VerificationContext validateIntegrity(
    Insertable<PodcastRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('feed_url')) {
      context.handle(
        _feedUrlMeta,
        feedUrl.isAcceptableOrUnknown(data['feed_url']!, _feedUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_feedUrlMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('author')) {
      context.handle(
        _authorMeta,
        author.isAcceptableOrUnknown(data['author']!, _authorMeta),
      );
    }
    if (data.containsKey('description')) {
      context.handle(
        _descriptionMeta,
        description.isAcceptableOrUnknown(
          data['description']!,
          _descriptionMeta,
        ),
      );
    }
    if (data.containsKey('link')) {
      context.handle(
        _linkMeta,
        link.isAcceptableOrUnknown(data['link']!, _linkMeta),
      );
    }
    if (data.containsKey('image_url')) {
      context.handle(
        _imageUrlMeta,
        imageUrl.isAcceptableOrUnknown(data['image_url']!, _imageUrlMeta),
      );
    }
    if (data.containsKey('language')) {
      context.handle(
        _languageMeta,
        language.isAcceptableOrUnknown(data['language']!, _languageMeta),
      );
    }
    if (data.containsKey('type')) {
      context.handle(
        _typeMeta,
        type.isAcceptableOrUnknown(data['type']!, _typeMeta),
      );
    } else if (isInserting) {
      context.missing(_typeMeta);
    }
    if (data.containsKey('added_at')) {
      context.handle(
        _addedAtMeta,
        addedAt.isAcceptableOrUnknown(data['added_at']!, _addedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_addedAtMeta);
    }
    if (data.containsKey('removed')) {
      context.handle(
        _removedMeta,
        removed.isAcceptableOrUnknown(data['removed']!, _removedMeta),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('device_id')) {
      context.handle(
        _deviceIdMeta,
        deviceId.isAcceptableOrUnknown(data['device_id']!, _deviceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceIdMeta);
    }
    if (data.containsKey('etag')) {
      context.handle(
        _etagMeta,
        etag.isAcceptableOrUnknown(data['etag']!, _etagMeta),
      );
    }
    if (data.containsKey('last_modified')) {
      context.handle(
        _lastModifiedMeta,
        lastModified.isAcceptableOrUnknown(
          data['last_modified']!,
          _lastModifiedMeta,
        ),
      );
    }
    if (data.containsKey('body_hash')) {
      context.handle(
        _bodyHashMeta,
        bodyHash.isAcceptableOrUnknown(data['body_hash']!, _bodyHashMeta),
      );
    }
    if (data.containsKey('last_refreshed_at')) {
      context.handle(
        _lastRefreshedAtMeta,
        lastRefreshedAt.isAcceptableOrUnknown(
          data['last_refreshed_at']!,
          _lastRefreshedAtMeta,
        ),
      );
    }
    if (data.containsKey('refresh_error')) {
      context.handle(
        _refreshErrorMeta,
        refreshError.isAcceptableOrUnknown(
          data['refresh_error']!,
          _refreshErrorMeta,
        ),
      );
    }
    if (data.containsKey('revision')) {
      context.handle(
        _revisionMeta,
        revision.isAcceptableOrUnknown(data['revision']!, _revisionMeta),
      );
    }
    if (data.containsKey('uses_credentials')) {
      context.handle(
        _usesCredentialsMeta,
        usesCredentials.isAcceptableOrUnknown(
          data['uses_credentials']!,
          _usesCredentialsMeta,
        ),
      );
    }
    if (data.containsKey('funding_url')) {
      context.handle(
        _fundingUrlMeta,
        fundingUrl.isAcceptableOrUnknown(data['funding_url']!, _fundingUrlMeta),
      );
    }
    if (data.containsKey('funding_text')) {
      context.handle(
        _fundingTextMeta,
        fundingText.isAcceptableOrUnknown(
          data['funding_text']!,
          _fundingTextMeta,
        ),
      );
    }
    if (data.containsKey('episode_cap')) {
      context.handle(
        _episodeCapMeta,
        episodeCap.isAcceptableOrUnknown(data['episode_cap']!, _episodeCapMeta),
      );
    }
    if (data.containsKey('feed_episode_count')) {
      context.handle(
        _feedEpisodeCountMeta,
        feedEpisodeCount.isAcceptableOrUnknown(
          data['feed_episode_count']!,
          _feedEpisodeCountMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {feedUrl};
  @override
  PodcastRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PodcastRow(
      feedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_url'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      author: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}author'],
      ),
      description: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}description'],
      ),
      link: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}link'],
      ),
      imageUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}image_url'],
      ),
      language: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}language'],
      ),
      type: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}type'],
      )!,
      addedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}added_at'],
      )!,
      removed: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}removed'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      deviceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_id'],
      )!,
      etag: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}etag'],
      ),
      lastModified: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}last_modified'],
      ),
      bodyHash: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}body_hash'],
      ),
      lastRefreshedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}last_refreshed_at'],
      ),
      refreshError: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}refresh_error'],
      ),
      revision: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}revision'],
      )!,
      usesCredentials: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}uses_credentials'],
      )!,
      fundingUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}funding_url'],
      ),
      fundingText: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}funding_text'],
      ),
      episodeCap: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}episode_cap'],
      ),
      feedEpisodeCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}feed_episode_count'],
      ),
    );
  }

  @override
  $PodcastsTable createAlias(String alias) {
    return $PodcastsTable(attachedDatabase, alias);
  }
}

class PodcastRow extends DataClass implements Insertable<PodcastRow> {
  final String feedUrl;
  final String title;
  final String? author;
  final String? description;
  final String? link;
  final String? imageUrl;
  final String? language;

  /// `PodcastType.name`.
  final String type;
  final DateTime addedAt;
  final bool removed;
  final DateTime updatedAt;
  final String deviceId;

  /// Feed refresh state (S13, v4). Device-local, never synced: the cache
  /// validators of the last download, the SHA-256 of its body (many hosts
  /// ignore conditional requests), the time of the last successful fetch and
  /// the `FeedFetchErrorKind.name` of the last failed one (null after a
  /// success).
  final String? etag;
  final String? lastModified;
  final String? bodyHash;
  final DateTime? lastRefreshedAt;
  final String? refreshError;

  /// Change counter of this row (v4): every write that changes it adds 1.
  /// A refresh remembers the value it started from and writes nothing when it
  /// changed meanwhile (also across isolates). Device-local, never synced.
  final int revision;

  /// Whether the current subscription has a login in the keychain (v4): set
  /// when a login was saved by subscribe or sign-in, cleared when a subscribe
  /// succeeds without one and on unsubscribe. A refresh reads the keychain only
  /// when it is true, so a login left behind by a failed delete is never used.
  final bool usesCredentials;

  /// The creator support link of the feed (D23, v15, `podcast:funding`): the
  /// http(s) URL and its text (at most 128 characters). Null when the feed has
  /// none. Device-local: every device reads it from the feed.
  final String? fundingUrl;
  final String? fundingText;

  /// How many of the newest episodes are kept when the feed is too large to
  /// read whole (D43, v20): the number the listener raised it to with "Load
  /// more", null for the default ([defaultEpisodeCap]). Device-local, never
  /// synced.
  final int? episodeCap;

  /// How many episodes the feed has, set only while the stored episodes are
  /// just the newest of them (D43, v20); null when every episode is stored.
  /// Written with the episodes by every subscribe and refresh.
  final int? feedEpisodeCount;
  const PodcastRow({
    required this.feedUrl,
    required this.title,
    this.author,
    this.description,
    this.link,
    this.imageUrl,
    this.language,
    required this.type,
    required this.addedAt,
    required this.removed,
    required this.updatedAt,
    required this.deviceId,
    this.etag,
    this.lastModified,
    this.bodyHash,
    this.lastRefreshedAt,
    this.refreshError,
    required this.revision,
    required this.usesCredentials,
    this.fundingUrl,
    this.fundingText,
    this.episodeCap,
    this.feedEpisodeCount,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['feed_url'] = Variable<String>(feedUrl);
    map['title'] = Variable<String>(title);
    if (!nullToAbsent || author != null) {
      map['author'] = Variable<String>(author);
    }
    if (!nullToAbsent || description != null) {
      map['description'] = Variable<String>(description);
    }
    if (!nullToAbsent || link != null) {
      map['link'] = Variable<String>(link);
    }
    if (!nullToAbsent || imageUrl != null) {
      map['image_url'] = Variable<String>(imageUrl);
    }
    if (!nullToAbsent || language != null) {
      map['language'] = Variable<String>(language);
    }
    map['type'] = Variable<String>(type);
    map['added_at'] = Variable<DateTime>(addedAt);
    map['removed'] = Variable<bool>(removed);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    map['device_id'] = Variable<String>(deviceId);
    if (!nullToAbsent || etag != null) {
      map['etag'] = Variable<String>(etag);
    }
    if (!nullToAbsent || lastModified != null) {
      map['last_modified'] = Variable<String>(lastModified);
    }
    if (!nullToAbsent || bodyHash != null) {
      map['body_hash'] = Variable<String>(bodyHash);
    }
    if (!nullToAbsent || lastRefreshedAt != null) {
      map['last_refreshed_at'] = Variable<DateTime>(lastRefreshedAt);
    }
    if (!nullToAbsent || refreshError != null) {
      map['refresh_error'] = Variable<String>(refreshError);
    }
    map['revision'] = Variable<int>(revision);
    map['uses_credentials'] = Variable<bool>(usesCredentials);
    if (!nullToAbsent || fundingUrl != null) {
      map['funding_url'] = Variable<String>(fundingUrl);
    }
    if (!nullToAbsent || fundingText != null) {
      map['funding_text'] = Variable<String>(fundingText);
    }
    if (!nullToAbsent || episodeCap != null) {
      map['episode_cap'] = Variable<int>(episodeCap);
    }
    if (!nullToAbsent || feedEpisodeCount != null) {
      map['feed_episode_count'] = Variable<int>(feedEpisodeCount);
    }
    return map;
  }

  PodcastsCompanion toCompanion(bool nullToAbsent) {
    return PodcastsCompanion(
      feedUrl: Value(feedUrl),
      title: Value(title),
      author: author == null && nullToAbsent
          ? const Value.absent()
          : Value(author),
      description: description == null && nullToAbsent
          ? const Value.absent()
          : Value(description),
      link: link == null && nullToAbsent ? const Value.absent() : Value(link),
      imageUrl: imageUrl == null && nullToAbsent
          ? const Value.absent()
          : Value(imageUrl),
      language: language == null && nullToAbsent
          ? const Value.absent()
          : Value(language),
      type: Value(type),
      addedAt: Value(addedAt),
      removed: Value(removed),
      updatedAt: Value(updatedAt),
      deviceId: Value(deviceId),
      etag: etag == null && nullToAbsent ? const Value.absent() : Value(etag),
      lastModified: lastModified == null && nullToAbsent
          ? const Value.absent()
          : Value(lastModified),
      bodyHash: bodyHash == null && nullToAbsent
          ? const Value.absent()
          : Value(bodyHash),
      lastRefreshedAt: lastRefreshedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(lastRefreshedAt),
      refreshError: refreshError == null && nullToAbsent
          ? const Value.absent()
          : Value(refreshError),
      revision: Value(revision),
      usesCredentials: Value(usesCredentials),
      fundingUrl: fundingUrl == null && nullToAbsent
          ? const Value.absent()
          : Value(fundingUrl),
      fundingText: fundingText == null && nullToAbsent
          ? const Value.absent()
          : Value(fundingText),
      episodeCap: episodeCap == null && nullToAbsent
          ? const Value.absent()
          : Value(episodeCap),
      feedEpisodeCount: feedEpisodeCount == null && nullToAbsent
          ? const Value.absent()
          : Value(feedEpisodeCount),
    );
  }

  factory PodcastRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PodcastRow(
      feedUrl: serializer.fromJson<String>(json['feedUrl']),
      title: serializer.fromJson<String>(json['title']),
      author: serializer.fromJson<String?>(json['author']),
      description: serializer.fromJson<String?>(json['description']),
      link: serializer.fromJson<String?>(json['link']),
      imageUrl: serializer.fromJson<String?>(json['imageUrl']),
      language: serializer.fromJson<String?>(json['language']),
      type: serializer.fromJson<String>(json['type']),
      addedAt: serializer.fromJson<DateTime>(json['addedAt']),
      removed: serializer.fromJson<bool>(json['removed']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      deviceId: serializer.fromJson<String>(json['deviceId']),
      etag: serializer.fromJson<String?>(json['etag']),
      lastModified: serializer.fromJson<String?>(json['lastModified']),
      bodyHash: serializer.fromJson<String?>(json['bodyHash']),
      lastRefreshedAt: serializer.fromJson<DateTime?>(json['lastRefreshedAt']),
      refreshError: serializer.fromJson<String?>(json['refreshError']),
      revision: serializer.fromJson<int>(json['revision']),
      usesCredentials: serializer.fromJson<bool>(json['usesCredentials']),
      fundingUrl: serializer.fromJson<String?>(json['fundingUrl']),
      fundingText: serializer.fromJson<String?>(json['fundingText']),
      episodeCap: serializer.fromJson<int?>(json['episodeCap']),
      feedEpisodeCount: serializer.fromJson<int?>(json['feedEpisodeCount']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'feedUrl': serializer.toJson<String>(feedUrl),
      'title': serializer.toJson<String>(title),
      'author': serializer.toJson<String?>(author),
      'description': serializer.toJson<String?>(description),
      'link': serializer.toJson<String?>(link),
      'imageUrl': serializer.toJson<String?>(imageUrl),
      'language': serializer.toJson<String?>(language),
      'type': serializer.toJson<String>(type),
      'addedAt': serializer.toJson<DateTime>(addedAt),
      'removed': serializer.toJson<bool>(removed),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'deviceId': serializer.toJson<String>(deviceId),
      'etag': serializer.toJson<String?>(etag),
      'lastModified': serializer.toJson<String?>(lastModified),
      'bodyHash': serializer.toJson<String?>(bodyHash),
      'lastRefreshedAt': serializer.toJson<DateTime?>(lastRefreshedAt),
      'refreshError': serializer.toJson<String?>(refreshError),
      'revision': serializer.toJson<int>(revision),
      'usesCredentials': serializer.toJson<bool>(usesCredentials),
      'fundingUrl': serializer.toJson<String?>(fundingUrl),
      'fundingText': serializer.toJson<String?>(fundingText),
      'episodeCap': serializer.toJson<int?>(episodeCap),
      'feedEpisodeCount': serializer.toJson<int?>(feedEpisodeCount),
    };
  }

  PodcastRow copyWith({
    String? feedUrl,
    String? title,
    Value<String?> author = const Value.absent(),
    Value<String?> description = const Value.absent(),
    Value<String?> link = const Value.absent(),
    Value<String?> imageUrl = const Value.absent(),
    Value<String?> language = const Value.absent(),
    String? type,
    DateTime? addedAt,
    bool? removed,
    DateTime? updatedAt,
    String? deviceId,
    Value<String?> etag = const Value.absent(),
    Value<String?> lastModified = const Value.absent(),
    Value<String?> bodyHash = const Value.absent(),
    Value<DateTime?> lastRefreshedAt = const Value.absent(),
    Value<String?> refreshError = const Value.absent(),
    int? revision,
    bool? usesCredentials,
    Value<String?> fundingUrl = const Value.absent(),
    Value<String?> fundingText = const Value.absent(),
    Value<int?> episodeCap = const Value.absent(),
    Value<int?> feedEpisodeCount = const Value.absent(),
  }) => PodcastRow(
    feedUrl: feedUrl ?? this.feedUrl,
    title: title ?? this.title,
    author: author.present ? author.value : this.author,
    description: description.present ? description.value : this.description,
    link: link.present ? link.value : this.link,
    imageUrl: imageUrl.present ? imageUrl.value : this.imageUrl,
    language: language.present ? language.value : this.language,
    type: type ?? this.type,
    addedAt: addedAt ?? this.addedAt,
    removed: removed ?? this.removed,
    updatedAt: updatedAt ?? this.updatedAt,
    deviceId: deviceId ?? this.deviceId,
    etag: etag.present ? etag.value : this.etag,
    lastModified: lastModified.present ? lastModified.value : this.lastModified,
    bodyHash: bodyHash.present ? bodyHash.value : this.bodyHash,
    lastRefreshedAt: lastRefreshedAt.present
        ? lastRefreshedAt.value
        : this.lastRefreshedAt,
    refreshError: refreshError.present ? refreshError.value : this.refreshError,
    revision: revision ?? this.revision,
    usesCredentials: usesCredentials ?? this.usesCredentials,
    fundingUrl: fundingUrl.present ? fundingUrl.value : this.fundingUrl,
    fundingText: fundingText.present ? fundingText.value : this.fundingText,
    episodeCap: episodeCap.present ? episodeCap.value : this.episodeCap,
    feedEpisodeCount: feedEpisodeCount.present
        ? feedEpisodeCount.value
        : this.feedEpisodeCount,
  );
  PodcastRow copyWithCompanion(PodcastsCompanion data) {
    return PodcastRow(
      feedUrl: data.feedUrl.present ? data.feedUrl.value : this.feedUrl,
      title: data.title.present ? data.title.value : this.title,
      author: data.author.present ? data.author.value : this.author,
      description: data.description.present
          ? data.description.value
          : this.description,
      link: data.link.present ? data.link.value : this.link,
      imageUrl: data.imageUrl.present ? data.imageUrl.value : this.imageUrl,
      language: data.language.present ? data.language.value : this.language,
      type: data.type.present ? data.type.value : this.type,
      addedAt: data.addedAt.present ? data.addedAt.value : this.addedAt,
      removed: data.removed.present ? data.removed.value : this.removed,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      deviceId: data.deviceId.present ? data.deviceId.value : this.deviceId,
      etag: data.etag.present ? data.etag.value : this.etag,
      lastModified: data.lastModified.present
          ? data.lastModified.value
          : this.lastModified,
      bodyHash: data.bodyHash.present ? data.bodyHash.value : this.bodyHash,
      lastRefreshedAt: data.lastRefreshedAt.present
          ? data.lastRefreshedAt.value
          : this.lastRefreshedAt,
      refreshError: data.refreshError.present
          ? data.refreshError.value
          : this.refreshError,
      revision: data.revision.present ? data.revision.value : this.revision,
      usesCredentials: data.usesCredentials.present
          ? data.usesCredentials.value
          : this.usesCredentials,
      fundingUrl: data.fundingUrl.present
          ? data.fundingUrl.value
          : this.fundingUrl,
      fundingText: data.fundingText.present
          ? data.fundingText.value
          : this.fundingText,
      episodeCap: data.episodeCap.present
          ? data.episodeCap.value
          : this.episodeCap,
      feedEpisodeCount: data.feedEpisodeCount.present
          ? data.feedEpisodeCount.value
          : this.feedEpisodeCount,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PodcastRow(')
          ..write('feedUrl: $feedUrl, ')
          ..write('title: $title, ')
          ..write('author: $author, ')
          ..write('description: $description, ')
          ..write('link: $link, ')
          ..write('imageUrl: $imageUrl, ')
          ..write('language: $language, ')
          ..write('type: $type, ')
          ..write('addedAt: $addedAt, ')
          ..write('removed: $removed, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId, ')
          ..write('etag: $etag, ')
          ..write('lastModified: $lastModified, ')
          ..write('bodyHash: $bodyHash, ')
          ..write('lastRefreshedAt: $lastRefreshedAt, ')
          ..write('refreshError: $refreshError, ')
          ..write('revision: $revision, ')
          ..write('usesCredentials: $usesCredentials, ')
          ..write('fundingUrl: $fundingUrl, ')
          ..write('fundingText: $fundingText, ')
          ..write('episodeCap: $episodeCap, ')
          ..write('feedEpisodeCount: $feedEpisodeCount')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hashAll([
    feedUrl,
    title,
    author,
    description,
    link,
    imageUrl,
    language,
    type,
    addedAt,
    removed,
    updatedAt,
    deviceId,
    etag,
    lastModified,
    bodyHash,
    lastRefreshedAt,
    refreshError,
    revision,
    usesCredentials,
    fundingUrl,
    fundingText,
    episodeCap,
    feedEpisodeCount,
  ]);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PodcastRow &&
          other.feedUrl == this.feedUrl &&
          other.title == this.title &&
          other.author == this.author &&
          other.description == this.description &&
          other.link == this.link &&
          other.imageUrl == this.imageUrl &&
          other.language == this.language &&
          other.type == this.type &&
          other.addedAt == this.addedAt &&
          other.removed == this.removed &&
          other.updatedAt == this.updatedAt &&
          other.deviceId == this.deviceId &&
          other.etag == this.etag &&
          other.lastModified == this.lastModified &&
          other.bodyHash == this.bodyHash &&
          other.lastRefreshedAt == this.lastRefreshedAt &&
          other.refreshError == this.refreshError &&
          other.revision == this.revision &&
          other.usesCredentials == this.usesCredentials &&
          other.fundingUrl == this.fundingUrl &&
          other.fundingText == this.fundingText &&
          other.episodeCap == this.episodeCap &&
          other.feedEpisodeCount == this.feedEpisodeCount);
}

class PodcastsCompanion extends UpdateCompanion<PodcastRow> {
  final Value<String> feedUrl;
  final Value<String> title;
  final Value<String?> author;
  final Value<String?> description;
  final Value<String?> link;
  final Value<String?> imageUrl;
  final Value<String?> language;
  final Value<String> type;
  final Value<DateTime> addedAt;
  final Value<bool> removed;
  final Value<DateTime> updatedAt;
  final Value<String> deviceId;
  final Value<String?> etag;
  final Value<String?> lastModified;
  final Value<String?> bodyHash;
  final Value<DateTime?> lastRefreshedAt;
  final Value<String?> refreshError;
  final Value<int> revision;
  final Value<bool> usesCredentials;
  final Value<String?> fundingUrl;
  final Value<String?> fundingText;
  final Value<int?> episodeCap;
  final Value<int?> feedEpisodeCount;
  final Value<int> rowid;
  const PodcastsCompanion({
    this.feedUrl = const Value.absent(),
    this.title = const Value.absent(),
    this.author = const Value.absent(),
    this.description = const Value.absent(),
    this.link = const Value.absent(),
    this.imageUrl = const Value.absent(),
    this.language = const Value.absent(),
    this.type = const Value.absent(),
    this.addedAt = const Value.absent(),
    this.removed = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.deviceId = const Value.absent(),
    this.etag = const Value.absent(),
    this.lastModified = const Value.absent(),
    this.bodyHash = const Value.absent(),
    this.lastRefreshedAt = const Value.absent(),
    this.refreshError = const Value.absent(),
    this.revision = const Value.absent(),
    this.usesCredentials = const Value.absent(),
    this.fundingUrl = const Value.absent(),
    this.fundingText = const Value.absent(),
    this.episodeCap = const Value.absent(),
    this.feedEpisodeCount = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PodcastsCompanion.insert({
    required String feedUrl,
    required String title,
    this.author = const Value.absent(),
    this.description = const Value.absent(),
    this.link = const Value.absent(),
    this.imageUrl = const Value.absent(),
    this.language = const Value.absent(),
    required String type,
    required DateTime addedAt,
    this.removed = const Value.absent(),
    required DateTime updatedAt,
    required String deviceId,
    this.etag = const Value.absent(),
    this.lastModified = const Value.absent(),
    this.bodyHash = const Value.absent(),
    this.lastRefreshedAt = const Value.absent(),
    this.refreshError = const Value.absent(),
    this.revision = const Value.absent(),
    this.usesCredentials = const Value.absent(),
    this.fundingUrl = const Value.absent(),
    this.fundingText = const Value.absent(),
    this.episodeCap = const Value.absent(),
    this.feedEpisodeCount = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : feedUrl = Value(feedUrl),
       title = Value(title),
       type = Value(type),
       addedAt = Value(addedAt),
       updatedAt = Value(updatedAt),
       deviceId = Value(deviceId);
  static Insertable<PodcastRow> custom({
    Expression<String>? feedUrl,
    Expression<String>? title,
    Expression<String>? author,
    Expression<String>? description,
    Expression<String>? link,
    Expression<String>? imageUrl,
    Expression<String>? language,
    Expression<String>? type,
    Expression<DateTime>? addedAt,
    Expression<bool>? removed,
    Expression<DateTime>? updatedAt,
    Expression<String>? deviceId,
    Expression<String>? etag,
    Expression<String>? lastModified,
    Expression<String>? bodyHash,
    Expression<DateTime>? lastRefreshedAt,
    Expression<String>? refreshError,
    Expression<int>? revision,
    Expression<bool>? usesCredentials,
    Expression<String>? fundingUrl,
    Expression<String>? fundingText,
    Expression<int>? episodeCap,
    Expression<int>? feedEpisodeCount,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (feedUrl != null) 'feed_url': feedUrl,
      if (title != null) 'title': title,
      if (author != null) 'author': author,
      if (description != null) 'description': description,
      if (link != null) 'link': link,
      if (imageUrl != null) 'image_url': imageUrl,
      if (language != null) 'language': language,
      if (type != null) 'type': type,
      if (addedAt != null) 'added_at': addedAt,
      if (removed != null) 'removed': removed,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (deviceId != null) 'device_id': deviceId,
      if (etag != null) 'etag': etag,
      if (lastModified != null) 'last_modified': lastModified,
      if (bodyHash != null) 'body_hash': bodyHash,
      if (lastRefreshedAt != null) 'last_refreshed_at': lastRefreshedAt,
      if (refreshError != null) 'refresh_error': refreshError,
      if (revision != null) 'revision': revision,
      if (usesCredentials != null) 'uses_credentials': usesCredentials,
      if (fundingUrl != null) 'funding_url': fundingUrl,
      if (fundingText != null) 'funding_text': fundingText,
      if (episodeCap != null) 'episode_cap': episodeCap,
      if (feedEpisodeCount != null) 'feed_episode_count': feedEpisodeCount,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PodcastsCompanion copyWith({
    Value<String>? feedUrl,
    Value<String>? title,
    Value<String?>? author,
    Value<String?>? description,
    Value<String?>? link,
    Value<String?>? imageUrl,
    Value<String?>? language,
    Value<String>? type,
    Value<DateTime>? addedAt,
    Value<bool>? removed,
    Value<DateTime>? updatedAt,
    Value<String>? deviceId,
    Value<String?>? etag,
    Value<String?>? lastModified,
    Value<String?>? bodyHash,
    Value<DateTime?>? lastRefreshedAt,
    Value<String?>? refreshError,
    Value<int>? revision,
    Value<bool>? usesCredentials,
    Value<String?>? fundingUrl,
    Value<String?>? fundingText,
    Value<int?>? episodeCap,
    Value<int?>? feedEpisodeCount,
    Value<int>? rowid,
  }) {
    return PodcastsCompanion(
      feedUrl: feedUrl ?? this.feedUrl,
      title: title ?? this.title,
      author: author ?? this.author,
      description: description ?? this.description,
      link: link ?? this.link,
      imageUrl: imageUrl ?? this.imageUrl,
      language: language ?? this.language,
      type: type ?? this.type,
      addedAt: addedAt ?? this.addedAt,
      removed: removed ?? this.removed,
      updatedAt: updatedAt ?? this.updatedAt,
      deviceId: deviceId ?? this.deviceId,
      etag: etag ?? this.etag,
      lastModified: lastModified ?? this.lastModified,
      bodyHash: bodyHash ?? this.bodyHash,
      lastRefreshedAt: lastRefreshedAt ?? this.lastRefreshedAt,
      refreshError: refreshError ?? this.refreshError,
      revision: revision ?? this.revision,
      usesCredentials: usesCredentials ?? this.usesCredentials,
      fundingUrl: fundingUrl ?? this.fundingUrl,
      fundingText: fundingText ?? this.fundingText,
      episodeCap: episodeCap ?? this.episodeCap,
      feedEpisodeCount: feedEpisodeCount ?? this.feedEpisodeCount,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (feedUrl.present) {
      map['feed_url'] = Variable<String>(feedUrl.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (author.present) {
      map['author'] = Variable<String>(author.value);
    }
    if (description.present) {
      map['description'] = Variable<String>(description.value);
    }
    if (link.present) {
      map['link'] = Variable<String>(link.value);
    }
    if (imageUrl.present) {
      map['image_url'] = Variable<String>(imageUrl.value);
    }
    if (language.present) {
      map['language'] = Variable<String>(language.value);
    }
    if (type.present) {
      map['type'] = Variable<String>(type.value);
    }
    if (addedAt.present) {
      map['added_at'] = Variable<DateTime>(addedAt.value);
    }
    if (removed.present) {
      map['removed'] = Variable<bool>(removed.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (deviceId.present) {
      map['device_id'] = Variable<String>(deviceId.value);
    }
    if (etag.present) {
      map['etag'] = Variable<String>(etag.value);
    }
    if (lastModified.present) {
      map['last_modified'] = Variable<String>(lastModified.value);
    }
    if (bodyHash.present) {
      map['body_hash'] = Variable<String>(bodyHash.value);
    }
    if (lastRefreshedAt.present) {
      map['last_refreshed_at'] = Variable<DateTime>(lastRefreshedAt.value);
    }
    if (refreshError.present) {
      map['refresh_error'] = Variable<String>(refreshError.value);
    }
    if (revision.present) {
      map['revision'] = Variable<int>(revision.value);
    }
    if (usesCredentials.present) {
      map['uses_credentials'] = Variable<bool>(usesCredentials.value);
    }
    if (fundingUrl.present) {
      map['funding_url'] = Variable<String>(fundingUrl.value);
    }
    if (fundingText.present) {
      map['funding_text'] = Variable<String>(fundingText.value);
    }
    if (episodeCap.present) {
      map['episode_cap'] = Variable<int>(episodeCap.value);
    }
    if (feedEpisodeCount.present) {
      map['feed_episode_count'] = Variable<int>(feedEpisodeCount.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PodcastsCompanion(')
          ..write('feedUrl: $feedUrl, ')
          ..write('title: $title, ')
          ..write('author: $author, ')
          ..write('description: $description, ')
          ..write('link: $link, ')
          ..write('imageUrl: $imageUrl, ')
          ..write('language: $language, ')
          ..write('type: $type, ')
          ..write('addedAt: $addedAt, ')
          ..write('removed: $removed, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId, ')
          ..write('etag: $etag, ')
          ..write('lastModified: $lastModified, ')
          ..write('bodyHash: $bodyHash, ')
          ..write('lastRefreshedAt: $lastRefreshedAt, ')
          ..write('refreshError: $refreshError, ')
          ..write('revision: $revision, ')
          ..write('usesCredentials: $usesCredentials, ')
          ..write('fundingUrl: $fundingUrl, ')
          ..write('fundingText: $fundingText, ')
          ..write('episodeCap: $episodeCap, ')
          ..write('feedEpisodeCount: $feedEpisodeCount, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $EpisodesTable extends Episodes
    with TableInfo<$EpisodesTable, EpisodeRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $EpisodesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _feedUrlMeta = const VerificationMeta(
    'feedUrl',
  );
  @override
  late final GeneratedColumn<String> feedUrl = GeneratedColumn<String>(
    'feed_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _guidMeta = const VerificationMeta('guid');
  @override
  late final GeneratedColumn<String> guid = GeneratedColumn<String>(
    'guid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _feedIndexMeta = const VerificationMeta(
    'feedIndex',
  );
  @override
  late final GeneratedColumn<int> feedIndex = GeneratedColumn<int>(
    'feed_index',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _descriptionMeta = const VerificationMeta(
    'description',
  );
  @override
  late final GeneratedColumn<String> description = GeneratedColumn<String>(
    'description',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _linkMeta = const VerificationMeta('link');
  @override
  late final GeneratedColumn<String> link = GeneratedColumn<String>(
    'link',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _imageUrlMeta = const VerificationMeta(
    'imageUrl',
  );
  @override
  late final GeneratedColumn<String> imageUrl = GeneratedColumn<String>(
    'image_url',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _enclosureUrlMeta = const VerificationMeta(
    'enclosureUrl',
  );
  @override
  late final GeneratedColumn<String> enclosureUrl = GeneratedColumn<String>(
    'enclosure_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _enclosureLengthBytesMeta =
      const VerificationMeta('enclosureLengthBytes');
  @override
  late final GeneratedColumn<int> enclosureLengthBytes = GeneratedColumn<int>(
    'enclosure_length_bytes',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _enclosureMimeTypeMeta = const VerificationMeta(
    'enclosureMimeType',
  );
  @override
  late final GeneratedColumn<String> enclosureMimeType =
      GeneratedColumn<String>(
        'enclosure_mime_type',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _publishedAtMeta = const VerificationMeta(
    'publishedAt',
  );
  @override
  late final GeneratedColumn<DateTime> publishedAt = GeneratedColumn<DateTime>(
    'published_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _durationMsMeta = const VerificationMeta(
    'durationMs',
  );
  @override
  late final GeneratedColumn<int> durationMs = GeneratedColumn<int>(
    'duration_ms',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _seasonMeta = const VerificationMeta('season');
  @override
  late final GeneratedColumn<int> season = GeneratedColumn<int>(
    'season',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _seasonNameMeta = const VerificationMeta(
    'seasonName',
  );
  @override
  late final GeneratedColumn<String> seasonName = GeneratedColumn<String>(
    'season_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _numberMeta = const VerificationMeta('number');
  @override
  late final GeneratedColumn<double> number = GeneratedColumn<double>(
    'number',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _numberDisplayMeta = const VerificationMeta(
    'numberDisplay',
  );
  @override
  late final GeneratedColumn<String> numberDisplay = GeneratedColumn<String>(
    'number_display',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _typeMeta = const VerificationMeta('type');
  @override
  late final GeneratedColumn<String> type = GeneratedColumn<String>(
    'type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _explicitMeta = const VerificationMeta(
    'explicit',
  );
  @override
  late final GeneratedColumn<bool> explicit = GeneratedColumn<bool>(
    'explicit',
    aliasedName,
    true,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("explicit" IN (0, 1))',
    ),
  );
  static const VerificationMeta _transcriptsMeta = const VerificationMeta(
    'transcripts',
  );
  @override
  late final GeneratedColumn<String> transcripts = GeneratedColumn<String>(
    'transcripts',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('[]'),
  );
  static const VerificationMeta _chaptersUrlMeta = const VerificationMeta(
    'chaptersUrl',
  );
  @override
  late final GeneratedColumn<String> chaptersUrl = GeneratedColumn<String>(
    'chapters_url',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _chaptersMimeTypeMeta = const VerificationMeta(
    'chaptersMimeType',
  );
  @override
  late final GeneratedColumn<String> chaptersMimeType = GeneratedColumn<String>(
    'chapters_mime_type',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _firstSeenAtMeta = const VerificationMeta(
    'firstSeenAt',
  );
  @override
  late final GeneratedColumn<DateTime> firstSeenAt = GeneratedColumn<DateTime>(
    'first_seen_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    feedUrl,
    guid,
    feedIndex,
    title,
    description,
    link,
    imageUrl,
    enclosureUrl,
    enclosureLengthBytes,
    enclosureMimeType,
    publishedAt,
    durationMs,
    season,
    seasonName,
    number,
    numberDisplay,
    type,
    explicit,
    transcripts,
    chaptersUrl,
    chaptersMimeType,
    firstSeenAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'episodes';
  @override
  VerificationContext validateIntegrity(
    Insertable<EpisodeRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('feed_url')) {
      context.handle(
        _feedUrlMeta,
        feedUrl.isAcceptableOrUnknown(data['feed_url']!, _feedUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_feedUrlMeta);
    }
    if (data.containsKey('guid')) {
      context.handle(
        _guidMeta,
        guid.isAcceptableOrUnknown(data['guid']!, _guidMeta),
      );
    } else if (isInserting) {
      context.missing(_guidMeta);
    }
    if (data.containsKey('feed_index')) {
      context.handle(
        _feedIndexMeta,
        feedIndex.isAcceptableOrUnknown(data['feed_index']!, _feedIndexMeta),
      );
    } else if (isInserting) {
      context.missing(_feedIndexMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('description')) {
      context.handle(
        _descriptionMeta,
        description.isAcceptableOrUnknown(
          data['description']!,
          _descriptionMeta,
        ),
      );
    }
    if (data.containsKey('link')) {
      context.handle(
        _linkMeta,
        link.isAcceptableOrUnknown(data['link']!, _linkMeta),
      );
    }
    if (data.containsKey('image_url')) {
      context.handle(
        _imageUrlMeta,
        imageUrl.isAcceptableOrUnknown(data['image_url']!, _imageUrlMeta),
      );
    }
    if (data.containsKey('enclosure_url')) {
      context.handle(
        _enclosureUrlMeta,
        enclosureUrl.isAcceptableOrUnknown(
          data['enclosure_url']!,
          _enclosureUrlMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_enclosureUrlMeta);
    }
    if (data.containsKey('enclosure_length_bytes')) {
      context.handle(
        _enclosureLengthBytesMeta,
        enclosureLengthBytes.isAcceptableOrUnknown(
          data['enclosure_length_bytes']!,
          _enclosureLengthBytesMeta,
        ),
      );
    }
    if (data.containsKey('enclosure_mime_type')) {
      context.handle(
        _enclosureMimeTypeMeta,
        enclosureMimeType.isAcceptableOrUnknown(
          data['enclosure_mime_type']!,
          _enclosureMimeTypeMeta,
        ),
      );
    }
    if (data.containsKey('published_at')) {
      context.handle(
        _publishedAtMeta,
        publishedAt.isAcceptableOrUnknown(
          data['published_at']!,
          _publishedAtMeta,
        ),
      );
    }
    if (data.containsKey('duration_ms')) {
      context.handle(
        _durationMsMeta,
        durationMs.isAcceptableOrUnknown(data['duration_ms']!, _durationMsMeta),
      );
    }
    if (data.containsKey('season')) {
      context.handle(
        _seasonMeta,
        season.isAcceptableOrUnknown(data['season']!, _seasonMeta),
      );
    }
    if (data.containsKey('season_name')) {
      context.handle(
        _seasonNameMeta,
        seasonName.isAcceptableOrUnknown(data['season_name']!, _seasonNameMeta),
      );
    }
    if (data.containsKey('number')) {
      context.handle(
        _numberMeta,
        number.isAcceptableOrUnknown(data['number']!, _numberMeta),
      );
    }
    if (data.containsKey('number_display')) {
      context.handle(
        _numberDisplayMeta,
        numberDisplay.isAcceptableOrUnknown(
          data['number_display']!,
          _numberDisplayMeta,
        ),
      );
    }
    if (data.containsKey('type')) {
      context.handle(
        _typeMeta,
        type.isAcceptableOrUnknown(data['type']!, _typeMeta),
      );
    } else if (isInserting) {
      context.missing(_typeMeta);
    }
    if (data.containsKey('explicit')) {
      context.handle(
        _explicitMeta,
        explicit.isAcceptableOrUnknown(data['explicit']!, _explicitMeta),
      );
    }
    if (data.containsKey('transcripts')) {
      context.handle(
        _transcriptsMeta,
        transcripts.isAcceptableOrUnknown(
          data['transcripts']!,
          _transcriptsMeta,
        ),
      );
    }
    if (data.containsKey('chapters_url')) {
      context.handle(
        _chaptersUrlMeta,
        chaptersUrl.isAcceptableOrUnknown(
          data['chapters_url']!,
          _chaptersUrlMeta,
        ),
      );
    }
    if (data.containsKey('chapters_mime_type')) {
      context.handle(
        _chaptersMimeTypeMeta,
        chaptersMimeType.isAcceptableOrUnknown(
          data['chapters_mime_type']!,
          _chaptersMimeTypeMeta,
        ),
      );
    }
    if (data.containsKey('first_seen_at')) {
      context.handle(
        _firstSeenAtMeta,
        firstSeenAt.isAcceptableOrUnknown(
          data['first_seen_at']!,
          _firstSeenAtMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {feedUrl, guid};
  @override
  EpisodeRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return EpisodeRow(
      feedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_url'],
      )!,
      guid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}guid'],
      )!,
      feedIndex: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}feed_index'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      description: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}description'],
      ),
      link: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}link'],
      ),
      imageUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}image_url'],
      ),
      enclosureUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}enclosure_url'],
      )!,
      enclosureLengthBytes: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}enclosure_length_bytes'],
      ),
      enclosureMimeType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}enclosure_mime_type'],
      ),
      publishedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}published_at'],
      ),
      durationMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}duration_ms'],
      ),
      season: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}season'],
      ),
      seasonName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}season_name'],
      ),
      number: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}number'],
      ),
      numberDisplay: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}number_display'],
      ),
      type: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}type'],
      )!,
      explicit: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}explicit'],
      ),
      transcripts: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}transcripts'],
      )!,
      chaptersUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}chapters_url'],
      ),
      chaptersMimeType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}chapters_mime_type'],
      ),
      firstSeenAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}first_seen_at'],
      ),
    );
  }

  @override
  $EpisodesTable createAlias(String alias) {
    return $EpisodesTable(attachedDatabase, alias);
  }
}

class EpisodeRow extends DataClass implements Insertable<EpisodeRow> {
  final String feedUrl;
  final String guid;

  /// Position in the feed, 0 first.
  final int feedIndex;
  final String title;
  final String? description;
  final String? link;
  final String? imageUrl;
  final String enclosureUrl;
  final int? enclosureLengthBytes;
  final String? enclosureMimeType;
  final DateTime? publishedAt;
  final int? durationMs;
  final int? season;
  final String? seasonName;
  final double? number;
  final String? numberDisplay;

  /// `EpisodeType.name`.
  final String type;
  final bool? explicit;

  /// JSON list of transcript references.
  final String transcripts;
  final String? chaptersUrl;
  final String? chaptersMimeType;

  /// When this device first stored the episode (v4); kept by later refreshes.
  /// Null for episodes stored before v4.
  final DateTime? firstSeenAt;
  const EpisodeRow({
    required this.feedUrl,
    required this.guid,
    required this.feedIndex,
    required this.title,
    this.description,
    this.link,
    this.imageUrl,
    required this.enclosureUrl,
    this.enclosureLengthBytes,
    this.enclosureMimeType,
    this.publishedAt,
    this.durationMs,
    this.season,
    this.seasonName,
    this.number,
    this.numberDisplay,
    required this.type,
    this.explicit,
    required this.transcripts,
    this.chaptersUrl,
    this.chaptersMimeType,
    this.firstSeenAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['feed_url'] = Variable<String>(feedUrl);
    map['guid'] = Variable<String>(guid);
    map['feed_index'] = Variable<int>(feedIndex);
    map['title'] = Variable<String>(title);
    if (!nullToAbsent || description != null) {
      map['description'] = Variable<String>(description);
    }
    if (!nullToAbsent || link != null) {
      map['link'] = Variable<String>(link);
    }
    if (!nullToAbsent || imageUrl != null) {
      map['image_url'] = Variable<String>(imageUrl);
    }
    map['enclosure_url'] = Variable<String>(enclosureUrl);
    if (!nullToAbsent || enclosureLengthBytes != null) {
      map['enclosure_length_bytes'] = Variable<int>(enclosureLengthBytes);
    }
    if (!nullToAbsent || enclosureMimeType != null) {
      map['enclosure_mime_type'] = Variable<String>(enclosureMimeType);
    }
    if (!nullToAbsent || publishedAt != null) {
      map['published_at'] = Variable<DateTime>(publishedAt);
    }
    if (!nullToAbsent || durationMs != null) {
      map['duration_ms'] = Variable<int>(durationMs);
    }
    if (!nullToAbsent || season != null) {
      map['season'] = Variable<int>(season);
    }
    if (!nullToAbsent || seasonName != null) {
      map['season_name'] = Variable<String>(seasonName);
    }
    if (!nullToAbsent || number != null) {
      map['number'] = Variable<double>(number);
    }
    if (!nullToAbsent || numberDisplay != null) {
      map['number_display'] = Variable<String>(numberDisplay);
    }
    map['type'] = Variable<String>(type);
    if (!nullToAbsent || explicit != null) {
      map['explicit'] = Variable<bool>(explicit);
    }
    map['transcripts'] = Variable<String>(transcripts);
    if (!nullToAbsent || chaptersUrl != null) {
      map['chapters_url'] = Variable<String>(chaptersUrl);
    }
    if (!nullToAbsent || chaptersMimeType != null) {
      map['chapters_mime_type'] = Variable<String>(chaptersMimeType);
    }
    if (!nullToAbsent || firstSeenAt != null) {
      map['first_seen_at'] = Variable<DateTime>(firstSeenAt);
    }
    return map;
  }

  EpisodesCompanion toCompanion(bool nullToAbsent) {
    return EpisodesCompanion(
      feedUrl: Value(feedUrl),
      guid: Value(guid),
      feedIndex: Value(feedIndex),
      title: Value(title),
      description: description == null && nullToAbsent
          ? const Value.absent()
          : Value(description),
      link: link == null && nullToAbsent ? const Value.absent() : Value(link),
      imageUrl: imageUrl == null && nullToAbsent
          ? const Value.absent()
          : Value(imageUrl),
      enclosureUrl: Value(enclosureUrl),
      enclosureLengthBytes: enclosureLengthBytes == null && nullToAbsent
          ? const Value.absent()
          : Value(enclosureLengthBytes),
      enclosureMimeType: enclosureMimeType == null && nullToAbsent
          ? const Value.absent()
          : Value(enclosureMimeType),
      publishedAt: publishedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(publishedAt),
      durationMs: durationMs == null && nullToAbsent
          ? const Value.absent()
          : Value(durationMs),
      season: season == null && nullToAbsent
          ? const Value.absent()
          : Value(season),
      seasonName: seasonName == null && nullToAbsent
          ? const Value.absent()
          : Value(seasonName),
      number: number == null && nullToAbsent
          ? const Value.absent()
          : Value(number),
      numberDisplay: numberDisplay == null && nullToAbsent
          ? const Value.absent()
          : Value(numberDisplay),
      type: Value(type),
      explicit: explicit == null && nullToAbsent
          ? const Value.absent()
          : Value(explicit),
      transcripts: Value(transcripts),
      chaptersUrl: chaptersUrl == null && nullToAbsent
          ? const Value.absent()
          : Value(chaptersUrl),
      chaptersMimeType: chaptersMimeType == null && nullToAbsent
          ? const Value.absent()
          : Value(chaptersMimeType),
      firstSeenAt: firstSeenAt == null && nullToAbsent
          ? const Value.absent()
          : Value(firstSeenAt),
    );
  }

  factory EpisodeRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return EpisodeRow(
      feedUrl: serializer.fromJson<String>(json['feedUrl']),
      guid: serializer.fromJson<String>(json['guid']),
      feedIndex: serializer.fromJson<int>(json['feedIndex']),
      title: serializer.fromJson<String>(json['title']),
      description: serializer.fromJson<String?>(json['description']),
      link: serializer.fromJson<String?>(json['link']),
      imageUrl: serializer.fromJson<String?>(json['imageUrl']),
      enclosureUrl: serializer.fromJson<String>(json['enclosureUrl']),
      enclosureLengthBytes: serializer.fromJson<int?>(
        json['enclosureLengthBytes'],
      ),
      enclosureMimeType: serializer.fromJson<String?>(
        json['enclosureMimeType'],
      ),
      publishedAt: serializer.fromJson<DateTime?>(json['publishedAt']),
      durationMs: serializer.fromJson<int?>(json['durationMs']),
      season: serializer.fromJson<int?>(json['season']),
      seasonName: serializer.fromJson<String?>(json['seasonName']),
      number: serializer.fromJson<double?>(json['number']),
      numberDisplay: serializer.fromJson<String?>(json['numberDisplay']),
      type: serializer.fromJson<String>(json['type']),
      explicit: serializer.fromJson<bool?>(json['explicit']),
      transcripts: serializer.fromJson<String>(json['transcripts']),
      chaptersUrl: serializer.fromJson<String?>(json['chaptersUrl']),
      chaptersMimeType: serializer.fromJson<String?>(json['chaptersMimeType']),
      firstSeenAt: serializer.fromJson<DateTime?>(json['firstSeenAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'feedUrl': serializer.toJson<String>(feedUrl),
      'guid': serializer.toJson<String>(guid),
      'feedIndex': serializer.toJson<int>(feedIndex),
      'title': serializer.toJson<String>(title),
      'description': serializer.toJson<String?>(description),
      'link': serializer.toJson<String?>(link),
      'imageUrl': serializer.toJson<String?>(imageUrl),
      'enclosureUrl': serializer.toJson<String>(enclosureUrl),
      'enclosureLengthBytes': serializer.toJson<int?>(enclosureLengthBytes),
      'enclosureMimeType': serializer.toJson<String?>(enclosureMimeType),
      'publishedAt': serializer.toJson<DateTime?>(publishedAt),
      'durationMs': serializer.toJson<int?>(durationMs),
      'season': serializer.toJson<int?>(season),
      'seasonName': serializer.toJson<String?>(seasonName),
      'number': serializer.toJson<double?>(number),
      'numberDisplay': serializer.toJson<String?>(numberDisplay),
      'type': serializer.toJson<String>(type),
      'explicit': serializer.toJson<bool?>(explicit),
      'transcripts': serializer.toJson<String>(transcripts),
      'chaptersUrl': serializer.toJson<String?>(chaptersUrl),
      'chaptersMimeType': serializer.toJson<String?>(chaptersMimeType),
      'firstSeenAt': serializer.toJson<DateTime?>(firstSeenAt),
    };
  }

  EpisodeRow copyWith({
    String? feedUrl,
    String? guid,
    int? feedIndex,
    String? title,
    Value<String?> description = const Value.absent(),
    Value<String?> link = const Value.absent(),
    Value<String?> imageUrl = const Value.absent(),
    String? enclosureUrl,
    Value<int?> enclosureLengthBytes = const Value.absent(),
    Value<String?> enclosureMimeType = const Value.absent(),
    Value<DateTime?> publishedAt = const Value.absent(),
    Value<int?> durationMs = const Value.absent(),
    Value<int?> season = const Value.absent(),
    Value<String?> seasonName = const Value.absent(),
    Value<double?> number = const Value.absent(),
    Value<String?> numberDisplay = const Value.absent(),
    String? type,
    Value<bool?> explicit = const Value.absent(),
    String? transcripts,
    Value<String?> chaptersUrl = const Value.absent(),
    Value<String?> chaptersMimeType = const Value.absent(),
    Value<DateTime?> firstSeenAt = const Value.absent(),
  }) => EpisodeRow(
    feedUrl: feedUrl ?? this.feedUrl,
    guid: guid ?? this.guid,
    feedIndex: feedIndex ?? this.feedIndex,
    title: title ?? this.title,
    description: description.present ? description.value : this.description,
    link: link.present ? link.value : this.link,
    imageUrl: imageUrl.present ? imageUrl.value : this.imageUrl,
    enclosureUrl: enclosureUrl ?? this.enclosureUrl,
    enclosureLengthBytes: enclosureLengthBytes.present
        ? enclosureLengthBytes.value
        : this.enclosureLengthBytes,
    enclosureMimeType: enclosureMimeType.present
        ? enclosureMimeType.value
        : this.enclosureMimeType,
    publishedAt: publishedAt.present ? publishedAt.value : this.publishedAt,
    durationMs: durationMs.present ? durationMs.value : this.durationMs,
    season: season.present ? season.value : this.season,
    seasonName: seasonName.present ? seasonName.value : this.seasonName,
    number: number.present ? number.value : this.number,
    numberDisplay: numberDisplay.present
        ? numberDisplay.value
        : this.numberDisplay,
    type: type ?? this.type,
    explicit: explicit.present ? explicit.value : this.explicit,
    transcripts: transcripts ?? this.transcripts,
    chaptersUrl: chaptersUrl.present ? chaptersUrl.value : this.chaptersUrl,
    chaptersMimeType: chaptersMimeType.present
        ? chaptersMimeType.value
        : this.chaptersMimeType,
    firstSeenAt: firstSeenAt.present ? firstSeenAt.value : this.firstSeenAt,
  );
  EpisodeRow copyWithCompanion(EpisodesCompanion data) {
    return EpisodeRow(
      feedUrl: data.feedUrl.present ? data.feedUrl.value : this.feedUrl,
      guid: data.guid.present ? data.guid.value : this.guid,
      feedIndex: data.feedIndex.present ? data.feedIndex.value : this.feedIndex,
      title: data.title.present ? data.title.value : this.title,
      description: data.description.present
          ? data.description.value
          : this.description,
      link: data.link.present ? data.link.value : this.link,
      imageUrl: data.imageUrl.present ? data.imageUrl.value : this.imageUrl,
      enclosureUrl: data.enclosureUrl.present
          ? data.enclosureUrl.value
          : this.enclosureUrl,
      enclosureLengthBytes: data.enclosureLengthBytes.present
          ? data.enclosureLengthBytes.value
          : this.enclosureLengthBytes,
      enclosureMimeType: data.enclosureMimeType.present
          ? data.enclosureMimeType.value
          : this.enclosureMimeType,
      publishedAt: data.publishedAt.present
          ? data.publishedAt.value
          : this.publishedAt,
      durationMs: data.durationMs.present
          ? data.durationMs.value
          : this.durationMs,
      season: data.season.present ? data.season.value : this.season,
      seasonName: data.seasonName.present
          ? data.seasonName.value
          : this.seasonName,
      number: data.number.present ? data.number.value : this.number,
      numberDisplay: data.numberDisplay.present
          ? data.numberDisplay.value
          : this.numberDisplay,
      type: data.type.present ? data.type.value : this.type,
      explicit: data.explicit.present ? data.explicit.value : this.explicit,
      transcripts: data.transcripts.present
          ? data.transcripts.value
          : this.transcripts,
      chaptersUrl: data.chaptersUrl.present
          ? data.chaptersUrl.value
          : this.chaptersUrl,
      chaptersMimeType: data.chaptersMimeType.present
          ? data.chaptersMimeType.value
          : this.chaptersMimeType,
      firstSeenAt: data.firstSeenAt.present
          ? data.firstSeenAt.value
          : this.firstSeenAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('EpisodeRow(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('feedIndex: $feedIndex, ')
          ..write('title: $title, ')
          ..write('description: $description, ')
          ..write('link: $link, ')
          ..write('imageUrl: $imageUrl, ')
          ..write('enclosureUrl: $enclosureUrl, ')
          ..write('enclosureLengthBytes: $enclosureLengthBytes, ')
          ..write('enclosureMimeType: $enclosureMimeType, ')
          ..write('publishedAt: $publishedAt, ')
          ..write('durationMs: $durationMs, ')
          ..write('season: $season, ')
          ..write('seasonName: $seasonName, ')
          ..write('number: $number, ')
          ..write('numberDisplay: $numberDisplay, ')
          ..write('type: $type, ')
          ..write('explicit: $explicit, ')
          ..write('transcripts: $transcripts, ')
          ..write('chaptersUrl: $chaptersUrl, ')
          ..write('chaptersMimeType: $chaptersMimeType, ')
          ..write('firstSeenAt: $firstSeenAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hashAll([
    feedUrl,
    guid,
    feedIndex,
    title,
    description,
    link,
    imageUrl,
    enclosureUrl,
    enclosureLengthBytes,
    enclosureMimeType,
    publishedAt,
    durationMs,
    season,
    seasonName,
    number,
    numberDisplay,
    type,
    explicit,
    transcripts,
    chaptersUrl,
    chaptersMimeType,
    firstSeenAt,
  ]);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is EpisodeRow &&
          other.feedUrl == this.feedUrl &&
          other.guid == this.guid &&
          other.feedIndex == this.feedIndex &&
          other.title == this.title &&
          other.description == this.description &&
          other.link == this.link &&
          other.imageUrl == this.imageUrl &&
          other.enclosureUrl == this.enclosureUrl &&
          other.enclosureLengthBytes == this.enclosureLengthBytes &&
          other.enclosureMimeType == this.enclosureMimeType &&
          other.publishedAt == this.publishedAt &&
          other.durationMs == this.durationMs &&
          other.season == this.season &&
          other.seasonName == this.seasonName &&
          other.number == this.number &&
          other.numberDisplay == this.numberDisplay &&
          other.type == this.type &&
          other.explicit == this.explicit &&
          other.transcripts == this.transcripts &&
          other.chaptersUrl == this.chaptersUrl &&
          other.chaptersMimeType == this.chaptersMimeType &&
          other.firstSeenAt == this.firstSeenAt);
}

class EpisodesCompanion extends UpdateCompanion<EpisodeRow> {
  final Value<String> feedUrl;
  final Value<String> guid;
  final Value<int> feedIndex;
  final Value<String> title;
  final Value<String?> description;
  final Value<String?> link;
  final Value<String?> imageUrl;
  final Value<String> enclosureUrl;
  final Value<int?> enclosureLengthBytes;
  final Value<String?> enclosureMimeType;
  final Value<DateTime?> publishedAt;
  final Value<int?> durationMs;
  final Value<int?> season;
  final Value<String?> seasonName;
  final Value<double?> number;
  final Value<String?> numberDisplay;
  final Value<String> type;
  final Value<bool?> explicit;
  final Value<String> transcripts;
  final Value<String?> chaptersUrl;
  final Value<String?> chaptersMimeType;
  final Value<DateTime?> firstSeenAt;
  final Value<int> rowid;
  const EpisodesCompanion({
    this.feedUrl = const Value.absent(),
    this.guid = const Value.absent(),
    this.feedIndex = const Value.absent(),
    this.title = const Value.absent(),
    this.description = const Value.absent(),
    this.link = const Value.absent(),
    this.imageUrl = const Value.absent(),
    this.enclosureUrl = const Value.absent(),
    this.enclosureLengthBytes = const Value.absent(),
    this.enclosureMimeType = const Value.absent(),
    this.publishedAt = const Value.absent(),
    this.durationMs = const Value.absent(),
    this.season = const Value.absent(),
    this.seasonName = const Value.absent(),
    this.number = const Value.absent(),
    this.numberDisplay = const Value.absent(),
    this.type = const Value.absent(),
    this.explicit = const Value.absent(),
    this.transcripts = const Value.absent(),
    this.chaptersUrl = const Value.absent(),
    this.chaptersMimeType = const Value.absent(),
    this.firstSeenAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  EpisodesCompanion.insert({
    required String feedUrl,
    required String guid,
    required int feedIndex,
    required String title,
    this.description = const Value.absent(),
    this.link = const Value.absent(),
    this.imageUrl = const Value.absent(),
    required String enclosureUrl,
    this.enclosureLengthBytes = const Value.absent(),
    this.enclosureMimeType = const Value.absent(),
    this.publishedAt = const Value.absent(),
    this.durationMs = const Value.absent(),
    this.season = const Value.absent(),
    this.seasonName = const Value.absent(),
    this.number = const Value.absent(),
    this.numberDisplay = const Value.absent(),
    required String type,
    this.explicit = const Value.absent(),
    this.transcripts = const Value.absent(),
    this.chaptersUrl = const Value.absent(),
    this.chaptersMimeType = const Value.absent(),
    this.firstSeenAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : feedUrl = Value(feedUrl),
       guid = Value(guid),
       feedIndex = Value(feedIndex),
       title = Value(title),
       enclosureUrl = Value(enclosureUrl),
       type = Value(type);
  static Insertable<EpisodeRow> custom({
    Expression<String>? feedUrl,
    Expression<String>? guid,
    Expression<int>? feedIndex,
    Expression<String>? title,
    Expression<String>? description,
    Expression<String>? link,
    Expression<String>? imageUrl,
    Expression<String>? enclosureUrl,
    Expression<int>? enclosureLengthBytes,
    Expression<String>? enclosureMimeType,
    Expression<DateTime>? publishedAt,
    Expression<int>? durationMs,
    Expression<int>? season,
    Expression<String>? seasonName,
    Expression<double>? number,
    Expression<String>? numberDisplay,
    Expression<String>? type,
    Expression<bool>? explicit,
    Expression<String>? transcripts,
    Expression<String>? chaptersUrl,
    Expression<String>? chaptersMimeType,
    Expression<DateTime>? firstSeenAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (feedUrl != null) 'feed_url': feedUrl,
      if (guid != null) 'guid': guid,
      if (feedIndex != null) 'feed_index': feedIndex,
      if (title != null) 'title': title,
      if (description != null) 'description': description,
      if (link != null) 'link': link,
      if (imageUrl != null) 'image_url': imageUrl,
      if (enclosureUrl != null) 'enclosure_url': enclosureUrl,
      if (enclosureLengthBytes != null)
        'enclosure_length_bytes': enclosureLengthBytes,
      if (enclosureMimeType != null) 'enclosure_mime_type': enclosureMimeType,
      if (publishedAt != null) 'published_at': publishedAt,
      if (durationMs != null) 'duration_ms': durationMs,
      if (season != null) 'season': season,
      if (seasonName != null) 'season_name': seasonName,
      if (number != null) 'number': number,
      if (numberDisplay != null) 'number_display': numberDisplay,
      if (type != null) 'type': type,
      if (explicit != null) 'explicit': explicit,
      if (transcripts != null) 'transcripts': transcripts,
      if (chaptersUrl != null) 'chapters_url': chaptersUrl,
      if (chaptersMimeType != null) 'chapters_mime_type': chaptersMimeType,
      if (firstSeenAt != null) 'first_seen_at': firstSeenAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  EpisodesCompanion copyWith({
    Value<String>? feedUrl,
    Value<String>? guid,
    Value<int>? feedIndex,
    Value<String>? title,
    Value<String?>? description,
    Value<String?>? link,
    Value<String?>? imageUrl,
    Value<String>? enclosureUrl,
    Value<int?>? enclosureLengthBytes,
    Value<String?>? enclosureMimeType,
    Value<DateTime?>? publishedAt,
    Value<int?>? durationMs,
    Value<int?>? season,
    Value<String?>? seasonName,
    Value<double?>? number,
    Value<String?>? numberDisplay,
    Value<String>? type,
    Value<bool?>? explicit,
    Value<String>? transcripts,
    Value<String?>? chaptersUrl,
    Value<String?>? chaptersMimeType,
    Value<DateTime?>? firstSeenAt,
    Value<int>? rowid,
  }) {
    return EpisodesCompanion(
      feedUrl: feedUrl ?? this.feedUrl,
      guid: guid ?? this.guid,
      feedIndex: feedIndex ?? this.feedIndex,
      title: title ?? this.title,
      description: description ?? this.description,
      link: link ?? this.link,
      imageUrl: imageUrl ?? this.imageUrl,
      enclosureUrl: enclosureUrl ?? this.enclosureUrl,
      enclosureLengthBytes: enclosureLengthBytes ?? this.enclosureLengthBytes,
      enclosureMimeType: enclosureMimeType ?? this.enclosureMimeType,
      publishedAt: publishedAt ?? this.publishedAt,
      durationMs: durationMs ?? this.durationMs,
      season: season ?? this.season,
      seasonName: seasonName ?? this.seasonName,
      number: number ?? this.number,
      numberDisplay: numberDisplay ?? this.numberDisplay,
      type: type ?? this.type,
      explicit: explicit ?? this.explicit,
      transcripts: transcripts ?? this.transcripts,
      chaptersUrl: chaptersUrl ?? this.chaptersUrl,
      chaptersMimeType: chaptersMimeType ?? this.chaptersMimeType,
      firstSeenAt: firstSeenAt ?? this.firstSeenAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (feedUrl.present) {
      map['feed_url'] = Variable<String>(feedUrl.value);
    }
    if (guid.present) {
      map['guid'] = Variable<String>(guid.value);
    }
    if (feedIndex.present) {
      map['feed_index'] = Variable<int>(feedIndex.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (description.present) {
      map['description'] = Variable<String>(description.value);
    }
    if (link.present) {
      map['link'] = Variable<String>(link.value);
    }
    if (imageUrl.present) {
      map['image_url'] = Variable<String>(imageUrl.value);
    }
    if (enclosureUrl.present) {
      map['enclosure_url'] = Variable<String>(enclosureUrl.value);
    }
    if (enclosureLengthBytes.present) {
      map['enclosure_length_bytes'] = Variable<int>(enclosureLengthBytes.value);
    }
    if (enclosureMimeType.present) {
      map['enclosure_mime_type'] = Variable<String>(enclosureMimeType.value);
    }
    if (publishedAt.present) {
      map['published_at'] = Variable<DateTime>(publishedAt.value);
    }
    if (durationMs.present) {
      map['duration_ms'] = Variable<int>(durationMs.value);
    }
    if (season.present) {
      map['season'] = Variable<int>(season.value);
    }
    if (seasonName.present) {
      map['season_name'] = Variable<String>(seasonName.value);
    }
    if (number.present) {
      map['number'] = Variable<double>(number.value);
    }
    if (numberDisplay.present) {
      map['number_display'] = Variable<String>(numberDisplay.value);
    }
    if (type.present) {
      map['type'] = Variable<String>(type.value);
    }
    if (explicit.present) {
      map['explicit'] = Variable<bool>(explicit.value);
    }
    if (transcripts.present) {
      map['transcripts'] = Variable<String>(transcripts.value);
    }
    if (chaptersUrl.present) {
      map['chapters_url'] = Variable<String>(chaptersUrl.value);
    }
    if (chaptersMimeType.present) {
      map['chapters_mime_type'] = Variable<String>(chaptersMimeType.value);
    }
    if (firstSeenAt.present) {
      map['first_seen_at'] = Variable<DateTime>(firstSeenAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('EpisodesCompanion(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('feedIndex: $feedIndex, ')
          ..write('title: $title, ')
          ..write('description: $description, ')
          ..write('link: $link, ')
          ..write('imageUrl: $imageUrl, ')
          ..write('enclosureUrl: $enclosureUrl, ')
          ..write('enclosureLengthBytes: $enclosureLengthBytes, ')
          ..write('enclosureMimeType: $enclosureMimeType, ')
          ..write('publishedAt: $publishedAt, ')
          ..write('durationMs: $durationMs, ')
          ..write('season: $season, ')
          ..write('seasonName: $seasonName, ')
          ..write('number: $number, ')
          ..write('numberDisplay: $numberDisplay, ')
          ..write('type: $type, ')
          ..write('explicit: $explicit, ')
          ..write('transcripts: $transcripts, ')
          ..write('chaptersUrl: $chaptersUrl, ')
          ..write('chaptersMimeType: $chaptersMimeType, ')
          ..write('firstSeenAt: $firstSeenAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $EpisodeStatesTable extends EpisodeStates
    with TableInfo<$EpisodeStatesTable, EpisodeStateRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $EpisodeStatesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _feedUrlMeta = const VerificationMeta(
    'feedUrl',
  );
  @override
  late final GeneratedColumn<String> feedUrl = GeneratedColumn<String>(
    'feed_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _guidMeta = const VerificationMeta('guid');
  @override
  late final GeneratedColumn<String> guid = GeneratedColumn<String>(
    'guid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _positionMsMeta = const VerificationMeta(
    'positionMs',
  );
  @override
  late final GeneratedColumn<int> positionMs = GeneratedColumn<int>(
    'position_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _playedMeta = const VerificationMeta('played');
  @override
  late final GeneratedColumn<bool> played = GeneratedColumn<bool>(
    'played',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("played" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _playedAtMeta = const VerificationMeta(
    'playedAt',
  );
  @override
  late final GeneratedColumn<DateTime> playedAt = GeneratedColumn<DateTime>(
    'played_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deviceIdMeta = const VerificationMeta(
    'deviceId',
  );
  @override
  late final GeneratedColumn<String> deviceId = GeneratedColumn<String>(
    'device_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    feedUrl,
    guid,
    positionMs,
    played,
    playedAt,
    updatedAt,
    deviceId,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'episode_states';
  @override
  VerificationContext validateIntegrity(
    Insertable<EpisodeStateRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('feed_url')) {
      context.handle(
        _feedUrlMeta,
        feedUrl.isAcceptableOrUnknown(data['feed_url']!, _feedUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_feedUrlMeta);
    }
    if (data.containsKey('guid')) {
      context.handle(
        _guidMeta,
        guid.isAcceptableOrUnknown(data['guid']!, _guidMeta),
      );
    } else if (isInserting) {
      context.missing(_guidMeta);
    }
    if (data.containsKey('position_ms')) {
      context.handle(
        _positionMsMeta,
        positionMs.isAcceptableOrUnknown(data['position_ms']!, _positionMsMeta),
      );
    }
    if (data.containsKey('played')) {
      context.handle(
        _playedMeta,
        played.isAcceptableOrUnknown(data['played']!, _playedMeta),
      );
    }
    if (data.containsKey('played_at')) {
      context.handle(
        _playedAtMeta,
        playedAt.isAcceptableOrUnknown(data['played_at']!, _playedAtMeta),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('device_id')) {
      context.handle(
        _deviceIdMeta,
        deviceId.isAcceptableOrUnknown(data['device_id']!, _deviceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {feedUrl, guid};
  @override
  EpisodeStateRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return EpisodeStateRow(
      feedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_url'],
      )!,
      guid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}guid'],
      )!,
      positionMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position_ms'],
      )!,
      played: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}played'],
      )!,
      playedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}played_at'],
      ),
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      deviceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_id'],
      )!,
    );
  }

  @override
  $EpisodeStatesTable createAlias(String alias) {
    return $EpisodeStatesTable(attachedDatabase, alias);
  }
}

class EpisodeStateRow extends DataClass implements Insertable<EpisodeStateRow> {
  final String feedUrl;
  final String guid;
  final int positionMs;
  final bool played;
  final DateTime? playedAt;
  final DateTime updatedAt;
  final String deviceId;
  const EpisodeStateRow({
    required this.feedUrl,
    required this.guid,
    required this.positionMs,
    required this.played,
    this.playedAt,
    required this.updatedAt,
    required this.deviceId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['feed_url'] = Variable<String>(feedUrl);
    map['guid'] = Variable<String>(guid);
    map['position_ms'] = Variable<int>(positionMs);
    map['played'] = Variable<bool>(played);
    if (!nullToAbsent || playedAt != null) {
      map['played_at'] = Variable<DateTime>(playedAt);
    }
    map['updated_at'] = Variable<DateTime>(updatedAt);
    map['device_id'] = Variable<String>(deviceId);
    return map;
  }

  EpisodeStatesCompanion toCompanion(bool nullToAbsent) {
    return EpisodeStatesCompanion(
      feedUrl: Value(feedUrl),
      guid: Value(guid),
      positionMs: Value(positionMs),
      played: Value(played),
      playedAt: playedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(playedAt),
      updatedAt: Value(updatedAt),
      deviceId: Value(deviceId),
    );
  }

  factory EpisodeStateRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return EpisodeStateRow(
      feedUrl: serializer.fromJson<String>(json['feedUrl']),
      guid: serializer.fromJson<String>(json['guid']),
      positionMs: serializer.fromJson<int>(json['positionMs']),
      played: serializer.fromJson<bool>(json['played']),
      playedAt: serializer.fromJson<DateTime?>(json['playedAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      deviceId: serializer.fromJson<String>(json['deviceId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'feedUrl': serializer.toJson<String>(feedUrl),
      'guid': serializer.toJson<String>(guid),
      'positionMs': serializer.toJson<int>(positionMs),
      'played': serializer.toJson<bool>(played),
      'playedAt': serializer.toJson<DateTime?>(playedAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'deviceId': serializer.toJson<String>(deviceId),
    };
  }

  EpisodeStateRow copyWith({
    String? feedUrl,
    String? guid,
    int? positionMs,
    bool? played,
    Value<DateTime?> playedAt = const Value.absent(),
    DateTime? updatedAt,
    String? deviceId,
  }) => EpisodeStateRow(
    feedUrl: feedUrl ?? this.feedUrl,
    guid: guid ?? this.guid,
    positionMs: positionMs ?? this.positionMs,
    played: played ?? this.played,
    playedAt: playedAt.present ? playedAt.value : this.playedAt,
    updatedAt: updatedAt ?? this.updatedAt,
    deviceId: deviceId ?? this.deviceId,
  );
  EpisodeStateRow copyWithCompanion(EpisodeStatesCompanion data) {
    return EpisodeStateRow(
      feedUrl: data.feedUrl.present ? data.feedUrl.value : this.feedUrl,
      guid: data.guid.present ? data.guid.value : this.guid,
      positionMs: data.positionMs.present
          ? data.positionMs.value
          : this.positionMs,
      played: data.played.present ? data.played.value : this.played,
      playedAt: data.playedAt.present ? data.playedAt.value : this.playedAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      deviceId: data.deviceId.present ? data.deviceId.value : this.deviceId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('EpisodeStateRow(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('positionMs: $positionMs, ')
          ..write('played: $played, ')
          ..write('playedAt: $playedAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    feedUrl,
    guid,
    positionMs,
    played,
    playedAt,
    updatedAt,
    deviceId,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is EpisodeStateRow &&
          other.feedUrl == this.feedUrl &&
          other.guid == this.guid &&
          other.positionMs == this.positionMs &&
          other.played == this.played &&
          other.playedAt == this.playedAt &&
          other.updatedAt == this.updatedAt &&
          other.deviceId == this.deviceId);
}

class EpisodeStatesCompanion extends UpdateCompanion<EpisodeStateRow> {
  final Value<String> feedUrl;
  final Value<String> guid;
  final Value<int> positionMs;
  final Value<bool> played;
  final Value<DateTime?> playedAt;
  final Value<DateTime> updatedAt;
  final Value<String> deviceId;
  final Value<int> rowid;
  const EpisodeStatesCompanion({
    this.feedUrl = const Value.absent(),
    this.guid = const Value.absent(),
    this.positionMs = const Value.absent(),
    this.played = const Value.absent(),
    this.playedAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.deviceId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  EpisodeStatesCompanion.insert({
    required String feedUrl,
    required String guid,
    this.positionMs = const Value.absent(),
    this.played = const Value.absent(),
    this.playedAt = const Value.absent(),
    required DateTime updatedAt,
    required String deviceId,
    this.rowid = const Value.absent(),
  }) : feedUrl = Value(feedUrl),
       guid = Value(guid),
       updatedAt = Value(updatedAt),
       deviceId = Value(deviceId);
  static Insertable<EpisodeStateRow> custom({
    Expression<String>? feedUrl,
    Expression<String>? guid,
    Expression<int>? positionMs,
    Expression<bool>? played,
    Expression<DateTime>? playedAt,
    Expression<DateTime>? updatedAt,
    Expression<String>? deviceId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (feedUrl != null) 'feed_url': feedUrl,
      if (guid != null) 'guid': guid,
      if (positionMs != null) 'position_ms': positionMs,
      if (played != null) 'played': played,
      if (playedAt != null) 'played_at': playedAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (deviceId != null) 'device_id': deviceId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  EpisodeStatesCompanion copyWith({
    Value<String>? feedUrl,
    Value<String>? guid,
    Value<int>? positionMs,
    Value<bool>? played,
    Value<DateTime?>? playedAt,
    Value<DateTime>? updatedAt,
    Value<String>? deviceId,
    Value<int>? rowid,
  }) {
    return EpisodeStatesCompanion(
      feedUrl: feedUrl ?? this.feedUrl,
      guid: guid ?? this.guid,
      positionMs: positionMs ?? this.positionMs,
      played: played ?? this.played,
      playedAt: playedAt ?? this.playedAt,
      updatedAt: updatedAt ?? this.updatedAt,
      deviceId: deviceId ?? this.deviceId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (feedUrl.present) {
      map['feed_url'] = Variable<String>(feedUrl.value);
    }
    if (guid.present) {
      map['guid'] = Variable<String>(guid.value);
    }
    if (positionMs.present) {
      map['position_ms'] = Variable<int>(positionMs.value);
    }
    if (played.present) {
      map['played'] = Variable<bool>(played.value);
    }
    if (playedAt.present) {
      map['played_at'] = Variable<DateTime>(playedAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (deviceId.present) {
      map['device_id'] = Variable<String>(deviceId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('EpisodeStatesCompanion(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('positionMs: $positionMs, ')
          ..write('played: $played, ')
          ..write('playedAt: $playedAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SettingsTable extends Settings
    with TableInfo<$SettingsTable, SettingRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SettingsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _keyMeta = const VerificationMeta('key');
  @override
  late final GeneratedColumn<String> key = GeneratedColumn<String>(
    'key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _valueMeta = const VerificationMeta('value');
  @override
  late final GeneratedColumn<String> value = GeneratedColumn<String>(
    'value',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [key, value];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'settings';
  @override
  VerificationContext validateIntegrity(
    Insertable<SettingRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('key')) {
      context.handle(
        _keyMeta,
        key.isAcceptableOrUnknown(data['key']!, _keyMeta),
      );
    } else if (isInserting) {
      context.missing(_keyMeta);
    }
    if (data.containsKey('value')) {
      context.handle(
        _valueMeta,
        value.isAcceptableOrUnknown(data['value']!, _valueMeta),
      );
    } else if (isInserting) {
      context.missing(_valueMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {key};
  @override
  SettingRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SettingRow(
      key: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}key'],
      )!,
      value: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}value'],
      )!,
    );
  }

  @override
  $SettingsTable createAlias(String alias) {
    return $SettingsTable(attachedDatabase, alias);
  }
}

class SettingRow extends DataClass implements Insertable<SettingRow> {
  final String key;
  final String value;
  const SettingRow({required this.key, required this.value});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['key'] = Variable<String>(key);
    map['value'] = Variable<String>(value);
    return map;
  }

  SettingsCompanion toCompanion(bool nullToAbsent) {
    return SettingsCompanion(key: Value(key), value: Value(value));
  }

  factory SettingRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SettingRow(
      key: serializer.fromJson<String>(json['key']),
      value: serializer.fromJson<String>(json['value']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'key': serializer.toJson<String>(key),
      'value': serializer.toJson<String>(value),
    };
  }

  SettingRow copyWith({String? key, String? value}) =>
      SettingRow(key: key ?? this.key, value: value ?? this.value);
  SettingRow copyWithCompanion(SettingsCompanion data) {
    return SettingRow(
      key: data.key.present ? data.key.value : this.key,
      value: data.value.present ? data.value.value : this.value,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SettingRow(')
          ..write('key: $key, ')
          ..write('value: $value')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(key, value);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SettingRow &&
          other.key == this.key &&
          other.value == this.value);
}

class SettingsCompanion extends UpdateCompanion<SettingRow> {
  final Value<String> key;
  final Value<String> value;
  final Value<int> rowid;
  const SettingsCompanion({
    this.key = const Value.absent(),
    this.value = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SettingsCompanion.insert({
    required String key,
    required String value,
    this.rowid = const Value.absent(),
  }) : key = Value(key),
       value = Value(value);
  static Insertable<SettingRow> custom({
    Expression<String>? key,
    Expression<String>? value,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (key != null) 'key': key,
      if (value != null) 'value': value,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SettingsCompanion copyWith({
    Value<String>? key,
    Value<String>? value,
    Value<int>? rowid,
  }) {
    return SettingsCompanion(
      key: key ?? this.key,
      value: value ?? this.value,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (key.present) {
      map['key'] = Variable<String>(key.value);
    }
    if (value.present) {
      map['value'] = Variable<String>(value.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SettingsCompanion(')
          ..write('key: $key, ')
          ..write('value: $value, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $QueueItemsTable extends QueueItems
    with TableInfo<$QueueItemsTable, QueueItemRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $QueueItemsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _feedUrlMeta = const VerificationMeta(
    'feedUrl',
  );
  @override
  late final GeneratedColumn<String> feedUrl = GeneratedColumn<String>(
    'feed_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _guidMeta = const VerificationMeta('guid');
  @override
  late final GeneratedColumn<String> guid = GeneratedColumn<String>(
    'guid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _positionMeta = const VerificationMeta(
    'position',
  );
  @override
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _addedAtMeta = const VerificationMeta(
    'addedAt',
  );
  @override
  late final GeneratedColumn<DateTime> addedAt = GeneratedColumn<DateTime>(
    'added_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [feedUrl, guid, position, addedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'queue_items';
  @override
  VerificationContext validateIntegrity(
    Insertable<QueueItemRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('feed_url')) {
      context.handle(
        _feedUrlMeta,
        feedUrl.isAcceptableOrUnknown(data['feed_url']!, _feedUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_feedUrlMeta);
    }
    if (data.containsKey('guid')) {
      context.handle(
        _guidMeta,
        guid.isAcceptableOrUnknown(data['guid']!, _guidMeta),
      );
    } else if (isInserting) {
      context.missing(_guidMeta);
    }
    if (data.containsKey('position')) {
      context.handle(
        _positionMeta,
        position.isAcceptableOrUnknown(data['position']!, _positionMeta),
      );
    } else if (isInserting) {
      context.missing(_positionMeta);
    }
    if (data.containsKey('added_at')) {
      context.handle(
        _addedAtMeta,
        addedAt.isAcceptableOrUnknown(data['added_at']!, _addedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_addedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {feedUrl, guid};
  @override
  QueueItemRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return QueueItemRow(
      feedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_url'],
      )!,
      guid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}guid'],
      )!,
      position: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position'],
      )!,
      addedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}added_at'],
      )!,
    );
  }

  @override
  $QueueItemsTable createAlias(String alias) {
    return $QueueItemsTable(attachedDatabase, alias);
  }
}

class QueueItemRow extends DataClass implements Insertable<QueueItemRow> {
  final String feedUrl;
  final String guid;
  final int position;
  final DateTime addedAt;
  const QueueItemRow({
    required this.feedUrl,
    required this.guid,
    required this.position,
    required this.addedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['feed_url'] = Variable<String>(feedUrl);
    map['guid'] = Variable<String>(guid);
    map['position'] = Variable<int>(position);
    map['added_at'] = Variable<DateTime>(addedAt);
    return map;
  }

  QueueItemsCompanion toCompanion(bool nullToAbsent) {
    return QueueItemsCompanion(
      feedUrl: Value(feedUrl),
      guid: Value(guid),
      position: Value(position),
      addedAt: Value(addedAt),
    );
  }

  factory QueueItemRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return QueueItemRow(
      feedUrl: serializer.fromJson<String>(json['feedUrl']),
      guid: serializer.fromJson<String>(json['guid']),
      position: serializer.fromJson<int>(json['position']),
      addedAt: serializer.fromJson<DateTime>(json['addedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'feedUrl': serializer.toJson<String>(feedUrl),
      'guid': serializer.toJson<String>(guid),
      'position': serializer.toJson<int>(position),
      'addedAt': serializer.toJson<DateTime>(addedAt),
    };
  }

  QueueItemRow copyWith({
    String? feedUrl,
    String? guid,
    int? position,
    DateTime? addedAt,
  }) => QueueItemRow(
    feedUrl: feedUrl ?? this.feedUrl,
    guid: guid ?? this.guid,
    position: position ?? this.position,
    addedAt: addedAt ?? this.addedAt,
  );
  QueueItemRow copyWithCompanion(QueueItemsCompanion data) {
    return QueueItemRow(
      feedUrl: data.feedUrl.present ? data.feedUrl.value : this.feedUrl,
      guid: data.guid.present ? data.guid.value : this.guid,
      position: data.position.present ? data.position.value : this.position,
      addedAt: data.addedAt.present ? data.addedAt.value : this.addedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('QueueItemRow(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('position: $position, ')
          ..write('addedAt: $addedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(feedUrl, guid, position, addedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is QueueItemRow &&
          other.feedUrl == this.feedUrl &&
          other.guid == this.guid &&
          other.position == this.position &&
          other.addedAt == this.addedAt);
}

class QueueItemsCompanion extends UpdateCompanion<QueueItemRow> {
  final Value<String> feedUrl;
  final Value<String> guid;
  final Value<int> position;
  final Value<DateTime> addedAt;
  final Value<int> rowid;
  const QueueItemsCompanion({
    this.feedUrl = const Value.absent(),
    this.guid = const Value.absent(),
    this.position = const Value.absent(),
    this.addedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  QueueItemsCompanion.insert({
    required String feedUrl,
    required String guid,
    required int position,
    required DateTime addedAt,
    this.rowid = const Value.absent(),
  }) : feedUrl = Value(feedUrl),
       guid = Value(guid),
       position = Value(position),
       addedAt = Value(addedAt);
  static Insertable<QueueItemRow> custom({
    Expression<String>? feedUrl,
    Expression<String>? guid,
    Expression<int>? position,
    Expression<DateTime>? addedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (feedUrl != null) 'feed_url': feedUrl,
      if (guid != null) 'guid': guid,
      if (position != null) 'position': position,
      if (addedAt != null) 'added_at': addedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  QueueItemsCompanion copyWith({
    Value<String>? feedUrl,
    Value<String>? guid,
    Value<int>? position,
    Value<DateTime>? addedAt,
    Value<int>? rowid,
  }) {
    return QueueItemsCompanion(
      feedUrl: feedUrl ?? this.feedUrl,
      guid: guid ?? this.guid,
      position: position ?? this.position,
      addedAt: addedAt ?? this.addedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (feedUrl.present) {
      map['feed_url'] = Variable<String>(feedUrl.value);
    }
    if (guid.present) {
      map['guid'] = Variable<String>(guid.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (addedAt.present) {
      map['added_at'] = Variable<DateTime>(addedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('QueueItemsCompanion(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('position: $position, ')
          ..write('addedAt: $addedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $QueueMetaTable extends QueueMeta
    with TableInfo<$QueueMetaTable, QueueMetaRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $QueueMetaTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deviceIdMeta = const VerificationMeta(
    'deviceId',
  );
  @override
  late final GeneratedColumn<String> deviceId = GeneratedColumn<String>(
    'device_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, updatedAt, deviceId];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'queue_meta';
  @override
  VerificationContext validateIntegrity(
    Insertable<QueueMetaRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('device_id')) {
      context.handle(
        _deviceIdMeta,
        deviceId.isAcceptableOrUnknown(data['device_id']!, _deviceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  QueueMetaRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return QueueMetaRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      deviceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_id'],
      )!,
    );
  }

  @override
  $QueueMetaTable createAlias(String alias) {
    return $QueueMetaTable(attachedDatabase, alias);
  }
}

class QueueMetaRow extends DataClass implements Insertable<QueueMetaRow> {
  final int id;
  final DateTime updatedAt;
  final String deviceId;
  const QueueMetaRow({
    required this.id,
    required this.updatedAt,
    required this.deviceId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    map['device_id'] = Variable<String>(deviceId);
    return map;
  }

  QueueMetaCompanion toCompanion(bool nullToAbsent) {
    return QueueMetaCompanion(
      id: Value(id),
      updatedAt: Value(updatedAt),
      deviceId: Value(deviceId),
    );
  }

  factory QueueMetaRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return QueueMetaRow(
      id: serializer.fromJson<int>(json['id']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      deviceId: serializer.fromJson<String>(json['deviceId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'deviceId': serializer.toJson<String>(deviceId),
    };
  }

  QueueMetaRow copyWith({int? id, DateTime? updatedAt, String? deviceId}) =>
      QueueMetaRow(
        id: id ?? this.id,
        updatedAt: updatedAt ?? this.updatedAt,
        deviceId: deviceId ?? this.deviceId,
      );
  QueueMetaRow copyWithCompanion(QueueMetaCompanion data) {
    return QueueMetaRow(
      id: data.id.present ? data.id.value : this.id,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      deviceId: data.deviceId.present ? data.deviceId.value : this.deviceId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('QueueMetaRow(')
          ..write('id: $id, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, updatedAt, deviceId);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is QueueMetaRow &&
          other.id == this.id &&
          other.updatedAt == this.updatedAt &&
          other.deviceId == this.deviceId);
}

class QueueMetaCompanion extends UpdateCompanion<QueueMetaRow> {
  final Value<int> id;
  final Value<DateTime> updatedAt;
  final Value<String> deviceId;
  const QueueMetaCompanion({
    this.id = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.deviceId = const Value.absent(),
  });
  QueueMetaCompanion.insert({
    this.id = const Value.absent(),
    required DateTime updatedAt,
    required String deviceId,
  }) : updatedAt = Value(updatedAt),
       deviceId = Value(deviceId);
  static Insertable<QueueMetaRow> custom({
    Expression<int>? id,
    Expression<DateTime>? updatedAt,
    Expression<String>? deviceId,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (deviceId != null) 'device_id': deviceId,
    });
  }

  QueueMetaCompanion copyWith({
    Value<int>? id,
    Value<DateTime>? updatedAt,
    Value<String>? deviceId,
  }) {
    return QueueMetaCompanion(
      id: id ?? this.id,
      updatedAt: updatedAt ?? this.updatedAt,
      deviceId: deviceId ?? this.deviceId,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (deviceId.present) {
      map['device_id'] = Variable<String>(deviceId.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('QueueMetaCompanion(')
          ..write('id: $id, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId')
          ..write(')'))
        .toString();
  }
}

class $DownloadsTable extends Downloads
    with TableInfo<$DownloadsTable, DownloadRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DownloadsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _feedUrlMeta = const VerificationMeta(
    'feedUrl',
  );
  @override
  late final GeneratedColumn<String> feedUrl = GeneratedColumn<String>(
    'feed_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _guidMeta = const VerificationMeta('guid');
  @override
  late final GeneratedColumn<String> guid = GeneratedColumn<String>(
    'guid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _localPathMeta = const VerificationMeta(
    'localPath',
  );
  @override
  late final GeneratedColumn<String> localPath = GeneratedColumn<String>(
    'local_path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _bytesMeta = const VerificationMeta('bytes');
  @override
  late final GeneratedColumn<int> bytes = GeneratedColumn<int>(
    'bytes',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _totalMeta = const VerificationMeta('total');
  @override
  late final GeneratedColumn<int> total = GeneratedColumn<int>(
    'total',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _stateMeta = const VerificationMeta('state');
  @override
  late final GeneratedColumn<String> state = GeneratedColumn<String>(
    'state',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _errorMeta = const VerificationMeta('error');
  @override
  late final GeneratedColumn<String> error = GeneratedColumn<String>(
    'error',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _completedAtMeta = const VerificationMeta(
    'completedAt',
  );
  @override
  late final GeneratedColumn<DateTime> completedAt = GeneratedColumn<DateTime>(
    'completed_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _autoMeta = const VerificationMeta('auto');
  @override
  late final GeneratedColumn<bool> auto = GeneratedColumn<bool>(
    'auto',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("auto" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  @override
  List<GeneratedColumn> get $columns => [
    feedUrl,
    guid,
    localPath,
    bytes,
    total,
    state,
    error,
    createdAt,
    completedAt,
    auto,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'downloads';
  @override
  VerificationContext validateIntegrity(
    Insertable<DownloadRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('feed_url')) {
      context.handle(
        _feedUrlMeta,
        feedUrl.isAcceptableOrUnknown(data['feed_url']!, _feedUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_feedUrlMeta);
    }
    if (data.containsKey('guid')) {
      context.handle(
        _guidMeta,
        guid.isAcceptableOrUnknown(data['guid']!, _guidMeta),
      );
    } else if (isInserting) {
      context.missing(_guidMeta);
    }
    if (data.containsKey('local_path')) {
      context.handle(
        _localPathMeta,
        localPath.isAcceptableOrUnknown(data['local_path']!, _localPathMeta),
      );
    } else if (isInserting) {
      context.missing(_localPathMeta);
    }
    if (data.containsKey('bytes')) {
      context.handle(
        _bytesMeta,
        bytes.isAcceptableOrUnknown(data['bytes']!, _bytesMeta),
      );
    }
    if (data.containsKey('total')) {
      context.handle(
        _totalMeta,
        total.isAcceptableOrUnknown(data['total']!, _totalMeta),
      );
    }
    if (data.containsKey('state')) {
      context.handle(
        _stateMeta,
        state.isAcceptableOrUnknown(data['state']!, _stateMeta),
      );
    } else if (isInserting) {
      context.missing(_stateMeta);
    }
    if (data.containsKey('error')) {
      context.handle(
        _errorMeta,
        error.isAcceptableOrUnknown(data['error']!, _errorMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('completed_at')) {
      context.handle(
        _completedAtMeta,
        completedAt.isAcceptableOrUnknown(
          data['completed_at']!,
          _completedAtMeta,
        ),
      );
    }
    if (data.containsKey('auto')) {
      context.handle(
        _autoMeta,
        auto.isAcceptableOrUnknown(data['auto']!, _autoMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {feedUrl, guid};
  @override
  DownloadRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DownloadRow(
      feedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_url'],
      )!,
      guid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}guid'],
      )!,
      localPath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}local_path'],
      )!,
      bytes: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}bytes'],
      )!,
      total: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}total'],
      ),
      state: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}state'],
      )!,
      error: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}error'],
      ),
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
      completedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}completed_at'],
      ),
      auto: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}auto'],
      )!,
    );
  }

  @override
  $DownloadsTable createAlias(String alias) {
    return $DownloadsTable(attachedDatabase, alias);
  }
}

class DownloadRow extends DataClass implements Insertable<DownloadRow> {
  final String feedUrl;
  final String guid;

  /// File name (hash of feed URL and GUID plus the extension) inside the
  /// downloads directory. Relative, because the app container path can change
  /// between launches on iOS.
  final String localPath;

  /// Bytes received so far (the file size once downloaded).
  final int bytes;

  /// Expected size in bytes; null while unknown.
  final int? total;

  /// `DownloadStatus.name`.
  final String state;

  /// `DownloadFailure.name` while the state is `failed`.
  final String? error;
  final DateTime createdAt;
  final DateTime? completedAt;

  /// Whether the auto-downloader requested this download (S11, v5). Only
  /// automatic downloads count against the keep limit; manual ones are never
  /// pruned.
  final bool auto;
  const DownloadRow({
    required this.feedUrl,
    required this.guid,
    required this.localPath,
    required this.bytes,
    this.total,
    required this.state,
    this.error,
    required this.createdAt,
    this.completedAt,
    required this.auto,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['feed_url'] = Variable<String>(feedUrl);
    map['guid'] = Variable<String>(guid);
    map['local_path'] = Variable<String>(localPath);
    map['bytes'] = Variable<int>(bytes);
    if (!nullToAbsent || total != null) {
      map['total'] = Variable<int>(total);
    }
    map['state'] = Variable<String>(state);
    if (!nullToAbsent || error != null) {
      map['error'] = Variable<String>(error);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    if (!nullToAbsent || completedAt != null) {
      map['completed_at'] = Variable<DateTime>(completedAt);
    }
    map['auto'] = Variable<bool>(auto);
    return map;
  }

  DownloadsCompanion toCompanion(bool nullToAbsent) {
    return DownloadsCompanion(
      feedUrl: Value(feedUrl),
      guid: Value(guid),
      localPath: Value(localPath),
      bytes: Value(bytes),
      total: total == null && nullToAbsent
          ? const Value.absent()
          : Value(total),
      state: Value(state),
      error: error == null && nullToAbsent
          ? const Value.absent()
          : Value(error),
      createdAt: Value(createdAt),
      completedAt: completedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(completedAt),
      auto: Value(auto),
    );
  }

  factory DownloadRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DownloadRow(
      feedUrl: serializer.fromJson<String>(json['feedUrl']),
      guid: serializer.fromJson<String>(json['guid']),
      localPath: serializer.fromJson<String>(json['localPath']),
      bytes: serializer.fromJson<int>(json['bytes']),
      total: serializer.fromJson<int?>(json['total']),
      state: serializer.fromJson<String>(json['state']),
      error: serializer.fromJson<String?>(json['error']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      completedAt: serializer.fromJson<DateTime?>(json['completedAt']),
      auto: serializer.fromJson<bool>(json['auto']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'feedUrl': serializer.toJson<String>(feedUrl),
      'guid': serializer.toJson<String>(guid),
      'localPath': serializer.toJson<String>(localPath),
      'bytes': serializer.toJson<int>(bytes),
      'total': serializer.toJson<int?>(total),
      'state': serializer.toJson<String>(state),
      'error': serializer.toJson<String?>(error),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'completedAt': serializer.toJson<DateTime?>(completedAt),
      'auto': serializer.toJson<bool>(auto),
    };
  }

  DownloadRow copyWith({
    String? feedUrl,
    String? guid,
    String? localPath,
    int? bytes,
    Value<int?> total = const Value.absent(),
    String? state,
    Value<String?> error = const Value.absent(),
    DateTime? createdAt,
    Value<DateTime?> completedAt = const Value.absent(),
    bool? auto,
  }) => DownloadRow(
    feedUrl: feedUrl ?? this.feedUrl,
    guid: guid ?? this.guid,
    localPath: localPath ?? this.localPath,
    bytes: bytes ?? this.bytes,
    total: total.present ? total.value : this.total,
    state: state ?? this.state,
    error: error.present ? error.value : this.error,
    createdAt: createdAt ?? this.createdAt,
    completedAt: completedAt.present ? completedAt.value : this.completedAt,
    auto: auto ?? this.auto,
  );
  DownloadRow copyWithCompanion(DownloadsCompanion data) {
    return DownloadRow(
      feedUrl: data.feedUrl.present ? data.feedUrl.value : this.feedUrl,
      guid: data.guid.present ? data.guid.value : this.guid,
      localPath: data.localPath.present ? data.localPath.value : this.localPath,
      bytes: data.bytes.present ? data.bytes.value : this.bytes,
      total: data.total.present ? data.total.value : this.total,
      state: data.state.present ? data.state.value : this.state,
      error: data.error.present ? data.error.value : this.error,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      completedAt: data.completedAt.present
          ? data.completedAt.value
          : this.completedAt,
      auto: data.auto.present ? data.auto.value : this.auto,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DownloadRow(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('localPath: $localPath, ')
          ..write('bytes: $bytes, ')
          ..write('total: $total, ')
          ..write('state: $state, ')
          ..write('error: $error, ')
          ..write('createdAt: $createdAt, ')
          ..write('completedAt: $completedAt, ')
          ..write('auto: $auto')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    feedUrl,
    guid,
    localPath,
    bytes,
    total,
    state,
    error,
    createdAt,
    completedAt,
    auto,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DownloadRow &&
          other.feedUrl == this.feedUrl &&
          other.guid == this.guid &&
          other.localPath == this.localPath &&
          other.bytes == this.bytes &&
          other.total == this.total &&
          other.state == this.state &&
          other.error == this.error &&
          other.createdAt == this.createdAt &&
          other.completedAt == this.completedAt &&
          other.auto == this.auto);
}

class DownloadsCompanion extends UpdateCompanion<DownloadRow> {
  final Value<String> feedUrl;
  final Value<String> guid;
  final Value<String> localPath;
  final Value<int> bytes;
  final Value<int?> total;
  final Value<String> state;
  final Value<String?> error;
  final Value<DateTime> createdAt;
  final Value<DateTime?> completedAt;
  final Value<bool> auto;
  final Value<int> rowid;
  const DownloadsCompanion({
    this.feedUrl = const Value.absent(),
    this.guid = const Value.absent(),
    this.localPath = const Value.absent(),
    this.bytes = const Value.absent(),
    this.total = const Value.absent(),
    this.state = const Value.absent(),
    this.error = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.completedAt = const Value.absent(),
    this.auto = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  DownloadsCompanion.insert({
    required String feedUrl,
    required String guid,
    required String localPath,
    this.bytes = const Value.absent(),
    this.total = const Value.absent(),
    required String state,
    this.error = const Value.absent(),
    required DateTime createdAt,
    this.completedAt = const Value.absent(),
    this.auto = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : feedUrl = Value(feedUrl),
       guid = Value(guid),
       localPath = Value(localPath),
       state = Value(state),
       createdAt = Value(createdAt);
  static Insertable<DownloadRow> custom({
    Expression<String>? feedUrl,
    Expression<String>? guid,
    Expression<String>? localPath,
    Expression<int>? bytes,
    Expression<int>? total,
    Expression<String>? state,
    Expression<String>? error,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? completedAt,
    Expression<bool>? auto,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (feedUrl != null) 'feed_url': feedUrl,
      if (guid != null) 'guid': guid,
      if (localPath != null) 'local_path': localPath,
      if (bytes != null) 'bytes': bytes,
      if (total != null) 'total': total,
      if (state != null) 'state': state,
      if (error != null) 'error': error,
      if (createdAt != null) 'created_at': createdAt,
      if (completedAt != null) 'completed_at': completedAt,
      if (auto != null) 'auto': auto,
      if (rowid != null) 'rowid': rowid,
    });
  }

  DownloadsCompanion copyWith({
    Value<String>? feedUrl,
    Value<String>? guid,
    Value<String>? localPath,
    Value<int>? bytes,
    Value<int?>? total,
    Value<String>? state,
    Value<String?>? error,
    Value<DateTime>? createdAt,
    Value<DateTime?>? completedAt,
    Value<bool>? auto,
    Value<int>? rowid,
  }) {
    return DownloadsCompanion(
      feedUrl: feedUrl ?? this.feedUrl,
      guid: guid ?? this.guid,
      localPath: localPath ?? this.localPath,
      bytes: bytes ?? this.bytes,
      total: total ?? this.total,
      state: state ?? this.state,
      error: error ?? this.error,
      createdAt: createdAt ?? this.createdAt,
      completedAt: completedAt ?? this.completedAt,
      auto: auto ?? this.auto,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (feedUrl.present) {
      map['feed_url'] = Variable<String>(feedUrl.value);
    }
    if (guid.present) {
      map['guid'] = Variable<String>(guid.value);
    }
    if (localPath.present) {
      map['local_path'] = Variable<String>(localPath.value);
    }
    if (bytes.present) {
      map['bytes'] = Variable<int>(bytes.value);
    }
    if (total.present) {
      map['total'] = Variable<int>(total.value);
    }
    if (state.present) {
      map['state'] = Variable<String>(state.value);
    }
    if (error.present) {
      map['error'] = Variable<String>(error.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (completedAt.present) {
      map['completed_at'] = Variable<DateTime>(completedAt.value);
    }
    if (auto.present) {
      map['auto'] = Variable<bool>(auto.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DownloadsCompanion(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('localPath: $localPath, ')
          ..write('bytes: $bytes, ')
          ..write('total: $total, ')
          ..write('state: $state, ')
          ..write('error: $error, ')
          ..write('createdAt: $createdAt, ')
          ..write('completedAt: $completedAt, ')
          ..write('auto: $auto, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $PodcastDownloadSettingsTable extends PodcastDownloadSettings
    with TableInfo<$PodcastDownloadSettingsTable, PodcastDownloadSettingsRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PodcastDownloadSettingsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _feedUrlMeta = const VerificationMeta(
    'feedUrl',
  );
  @override
  late final GeneratedColumn<String> feedUrl = GeneratedColumn<String>(
    'feed_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _autoDownloadMeta = const VerificationMeta(
    'autoDownload',
  );
  @override
  late final GeneratedColumn<bool> autoDownload = GeneratedColumn<bool>(
    'auto_download',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("auto_download" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _keepLimitMeta = const VerificationMeta(
    'keepLimit',
  );
  @override
  late final GeneratedColumn<int> keepLimit = GeneratedColumn<int>(
    'keep_limit',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(3),
  );
  static const VerificationMeta _enabledAtMeta = const VerificationMeta(
    'enabledAt',
  );
  @override
  late final GeneratedColumn<DateTime> enabledAt = GeneratedColumn<DateTime>(
    'enabled_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _generationMeta = const VerificationMeta(
    'generation',
  );
  @override
  late final GeneratedColumn<int> generation = GeneratedColumn<int>(
    'generation',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  @override
  List<GeneratedColumn> get $columns => [
    feedUrl,
    autoDownload,
    keepLimit,
    enabledAt,
    generation,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'podcast_download_settings';
  @override
  VerificationContext validateIntegrity(
    Insertable<PodcastDownloadSettingsRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('feed_url')) {
      context.handle(
        _feedUrlMeta,
        feedUrl.isAcceptableOrUnknown(data['feed_url']!, _feedUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_feedUrlMeta);
    }
    if (data.containsKey('auto_download')) {
      context.handle(
        _autoDownloadMeta,
        autoDownload.isAcceptableOrUnknown(
          data['auto_download']!,
          _autoDownloadMeta,
        ),
      );
    }
    if (data.containsKey('keep_limit')) {
      context.handle(
        _keepLimitMeta,
        keepLimit.isAcceptableOrUnknown(data['keep_limit']!, _keepLimitMeta),
      );
    }
    if (data.containsKey('enabled_at')) {
      context.handle(
        _enabledAtMeta,
        enabledAt.isAcceptableOrUnknown(data['enabled_at']!, _enabledAtMeta),
      );
    }
    if (data.containsKey('generation')) {
      context.handle(
        _generationMeta,
        generation.isAcceptableOrUnknown(data['generation']!, _generationMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {feedUrl};
  @override
  PodcastDownloadSettingsRow map(
    Map<String, dynamic> data, {
    String? tablePrefix,
  }) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PodcastDownloadSettingsRow(
      feedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_url'],
      )!,
      autoDownload: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}auto_download'],
      )!,
      keepLimit: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}keep_limit'],
      )!,
      enabledAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}enabled_at'],
      ),
      generation: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}generation'],
      )!,
    );
  }

  @override
  $PodcastDownloadSettingsTable createAlias(String alias) {
    return $PodcastDownloadSettingsTable(attachedDatabase, alias);
  }
}

class PodcastDownloadSettingsRow extends DataClass
    implements Insertable<PodcastDownloadSettingsRow> {
  final String feedUrl;
  final bool autoDownload;
  final int keepLimit;

  /// When auto-download was last turned on: only episodes first seen at or
  /// after it are candidates ("nothing retroactive"). Null until first on.
  final DateTime? enabledAt;

  /// Incremented every time auto-download is turned on or off, so a pass that
  /// started under one setting cannot act under another.
  final int generation;
  const PodcastDownloadSettingsRow({
    required this.feedUrl,
    required this.autoDownload,
    required this.keepLimit,
    this.enabledAt,
    required this.generation,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['feed_url'] = Variable<String>(feedUrl);
    map['auto_download'] = Variable<bool>(autoDownload);
    map['keep_limit'] = Variable<int>(keepLimit);
    if (!nullToAbsent || enabledAt != null) {
      map['enabled_at'] = Variable<DateTime>(enabledAt);
    }
    map['generation'] = Variable<int>(generation);
    return map;
  }

  PodcastDownloadSettingsCompanion toCompanion(bool nullToAbsent) {
    return PodcastDownloadSettingsCompanion(
      feedUrl: Value(feedUrl),
      autoDownload: Value(autoDownload),
      keepLimit: Value(keepLimit),
      enabledAt: enabledAt == null && nullToAbsent
          ? const Value.absent()
          : Value(enabledAt),
      generation: Value(generation),
    );
  }

  factory PodcastDownloadSettingsRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PodcastDownloadSettingsRow(
      feedUrl: serializer.fromJson<String>(json['feedUrl']),
      autoDownload: serializer.fromJson<bool>(json['autoDownload']),
      keepLimit: serializer.fromJson<int>(json['keepLimit']),
      enabledAt: serializer.fromJson<DateTime?>(json['enabledAt']),
      generation: serializer.fromJson<int>(json['generation']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'feedUrl': serializer.toJson<String>(feedUrl),
      'autoDownload': serializer.toJson<bool>(autoDownload),
      'keepLimit': serializer.toJson<int>(keepLimit),
      'enabledAt': serializer.toJson<DateTime?>(enabledAt),
      'generation': serializer.toJson<int>(generation),
    };
  }

  PodcastDownloadSettingsRow copyWith({
    String? feedUrl,
    bool? autoDownload,
    int? keepLimit,
    Value<DateTime?> enabledAt = const Value.absent(),
    int? generation,
  }) => PodcastDownloadSettingsRow(
    feedUrl: feedUrl ?? this.feedUrl,
    autoDownload: autoDownload ?? this.autoDownload,
    keepLimit: keepLimit ?? this.keepLimit,
    enabledAt: enabledAt.present ? enabledAt.value : this.enabledAt,
    generation: generation ?? this.generation,
  );
  PodcastDownloadSettingsRow copyWithCompanion(
    PodcastDownloadSettingsCompanion data,
  ) {
    return PodcastDownloadSettingsRow(
      feedUrl: data.feedUrl.present ? data.feedUrl.value : this.feedUrl,
      autoDownload: data.autoDownload.present
          ? data.autoDownload.value
          : this.autoDownload,
      keepLimit: data.keepLimit.present ? data.keepLimit.value : this.keepLimit,
      enabledAt: data.enabledAt.present ? data.enabledAt.value : this.enabledAt,
      generation: data.generation.present
          ? data.generation.value
          : this.generation,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PodcastDownloadSettingsRow(')
          ..write('feedUrl: $feedUrl, ')
          ..write('autoDownload: $autoDownload, ')
          ..write('keepLimit: $keepLimit, ')
          ..write('enabledAt: $enabledAt, ')
          ..write('generation: $generation')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(feedUrl, autoDownload, keepLimit, enabledAt, generation);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PodcastDownloadSettingsRow &&
          other.feedUrl == this.feedUrl &&
          other.autoDownload == this.autoDownload &&
          other.keepLimit == this.keepLimit &&
          other.enabledAt == this.enabledAt &&
          other.generation == this.generation);
}

class PodcastDownloadSettingsCompanion
    extends UpdateCompanion<PodcastDownloadSettingsRow> {
  final Value<String> feedUrl;
  final Value<bool> autoDownload;
  final Value<int> keepLimit;
  final Value<DateTime?> enabledAt;
  final Value<int> generation;
  final Value<int> rowid;
  const PodcastDownloadSettingsCompanion({
    this.feedUrl = const Value.absent(),
    this.autoDownload = const Value.absent(),
    this.keepLimit = const Value.absent(),
    this.enabledAt = const Value.absent(),
    this.generation = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PodcastDownloadSettingsCompanion.insert({
    required String feedUrl,
    this.autoDownload = const Value.absent(),
    this.keepLimit = const Value.absent(),
    this.enabledAt = const Value.absent(),
    this.generation = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : feedUrl = Value(feedUrl);
  static Insertable<PodcastDownloadSettingsRow> custom({
    Expression<String>? feedUrl,
    Expression<bool>? autoDownload,
    Expression<int>? keepLimit,
    Expression<DateTime>? enabledAt,
    Expression<int>? generation,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (feedUrl != null) 'feed_url': feedUrl,
      if (autoDownload != null) 'auto_download': autoDownload,
      if (keepLimit != null) 'keep_limit': keepLimit,
      if (enabledAt != null) 'enabled_at': enabledAt,
      if (generation != null) 'generation': generation,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PodcastDownloadSettingsCompanion copyWith({
    Value<String>? feedUrl,
    Value<bool>? autoDownload,
    Value<int>? keepLimit,
    Value<DateTime?>? enabledAt,
    Value<int>? generation,
    Value<int>? rowid,
  }) {
    return PodcastDownloadSettingsCompanion(
      feedUrl: feedUrl ?? this.feedUrl,
      autoDownload: autoDownload ?? this.autoDownload,
      keepLimit: keepLimit ?? this.keepLimit,
      enabledAt: enabledAt ?? this.enabledAt,
      generation: generation ?? this.generation,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (feedUrl.present) {
      map['feed_url'] = Variable<String>(feedUrl.value);
    }
    if (autoDownload.present) {
      map['auto_download'] = Variable<bool>(autoDownload.value);
    }
    if (keepLimit.present) {
      map['keep_limit'] = Variable<int>(keepLimit.value);
    }
    if (enabledAt.present) {
      map['enabled_at'] = Variable<DateTime>(enabledAt.value);
    }
    if (generation.present) {
      map['generation'] = Variable<int>(generation.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PodcastDownloadSettingsCompanion(')
          ..write('feedUrl: $feedUrl, ')
          ..write('autoDownload: $autoDownload, ')
          ..write('keepLimit: $keepLimit, ')
          ..write('enabledAt: $enabledAt, ')
          ..write('generation: $generation, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AutoDownloadDecisionsTable extends AutoDownloadDecisions
    with TableInfo<$AutoDownloadDecisionsTable, AutoDownloadDecisionRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AutoDownloadDecisionsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _feedUrlMeta = const VerificationMeta(
    'feedUrl',
  );
  @override
  late final GeneratedColumn<String> feedUrl = GeneratedColumn<String>(
    'feed_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _guidMeta = const VerificationMeta('guid');
  @override
  late final GeneratedColumn<String> guid = GeneratedColumn<String>(
    'guid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _decidedAtMeta = const VerificationMeta(
    'decidedAt',
  );
  @override
  late final GeneratedColumn<DateTime> decidedAt = GeneratedColumn<DateTime>(
    'decided_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [feedUrl, guid, decidedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'auto_download_decisions';
  @override
  VerificationContext validateIntegrity(
    Insertable<AutoDownloadDecisionRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('feed_url')) {
      context.handle(
        _feedUrlMeta,
        feedUrl.isAcceptableOrUnknown(data['feed_url']!, _feedUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_feedUrlMeta);
    }
    if (data.containsKey('guid')) {
      context.handle(
        _guidMeta,
        guid.isAcceptableOrUnknown(data['guid']!, _guidMeta),
      );
    } else if (isInserting) {
      context.missing(_guidMeta);
    }
    if (data.containsKey('decided_at')) {
      context.handle(
        _decidedAtMeta,
        decidedAt.isAcceptableOrUnknown(data['decided_at']!, _decidedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_decidedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {feedUrl, guid};
  @override
  AutoDownloadDecisionRow map(
    Map<String, dynamic> data, {
    String? tablePrefix,
  }) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AutoDownloadDecisionRow(
      feedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_url'],
      )!,
      guid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}guid'],
      )!,
      decidedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}decided_at'],
      )!,
    );
  }

  @override
  $AutoDownloadDecisionsTable createAlias(String alias) {
    return $AutoDownloadDecisionsTable(attachedDatabase, alias);
  }
}

class AutoDownloadDecisionRow extends DataClass
    implements Insertable<AutoDownloadDecisionRow> {
  final String feedUrl;
  final String guid;
  final DateTime decidedAt;
  const AutoDownloadDecisionRow({
    required this.feedUrl,
    required this.guid,
    required this.decidedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['feed_url'] = Variable<String>(feedUrl);
    map['guid'] = Variable<String>(guid);
    map['decided_at'] = Variable<DateTime>(decidedAt);
    return map;
  }

  AutoDownloadDecisionsCompanion toCompanion(bool nullToAbsent) {
    return AutoDownloadDecisionsCompanion(
      feedUrl: Value(feedUrl),
      guid: Value(guid),
      decidedAt: Value(decidedAt),
    );
  }

  factory AutoDownloadDecisionRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AutoDownloadDecisionRow(
      feedUrl: serializer.fromJson<String>(json['feedUrl']),
      guid: serializer.fromJson<String>(json['guid']),
      decidedAt: serializer.fromJson<DateTime>(json['decidedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'feedUrl': serializer.toJson<String>(feedUrl),
      'guid': serializer.toJson<String>(guid),
      'decidedAt': serializer.toJson<DateTime>(decidedAt),
    };
  }

  AutoDownloadDecisionRow copyWith({
    String? feedUrl,
    String? guid,
    DateTime? decidedAt,
  }) => AutoDownloadDecisionRow(
    feedUrl: feedUrl ?? this.feedUrl,
    guid: guid ?? this.guid,
    decidedAt: decidedAt ?? this.decidedAt,
  );
  AutoDownloadDecisionRow copyWithCompanion(
    AutoDownloadDecisionsCompanion data,
  ) {
    return AutoDownloadDecisionRow(
      feedUrl: data.feedUrl.present ? data.feedUrl.value : this.feedUrl,
      guid: data.guid.present ? data.guid.value : this.guid,
      decidedAt: data.decidedAt.present ? data.decidedAt.value : this.decidedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AutoDownloadDecisionRow(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('decidedAt: $decidedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(feedUrl, guid, decidedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AutoDownloadDecisionRow &&
          other.feedUrl == this.feedUrl &&
          other.guid == this.guid &&
          other.decidedAt == this.decidedAt);
}

class AutoDownloadDecisionsCompanion
    extends UpdateCompanion<AutoDownloadDecisionRow> {
  final Value<String> feedUrl;
  final Value<String> guid;
  final Value<DateTime> decidedAt;
  final Value<int> rowid;
  const AutoDownloadDecisionsCompanion({
    this.feedUrl = const Value.absent(),
    this.guid = const Value.absent(),
    this.decidedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AutoDownloadDecisionsCompanion.insert({
    required String feedUrl,
    required String guid,
    required DateTime decidedAt,
    this.rowid = const Value.absent(),
  }) : feedUrl = Value(feedUrl),
       guid = Value(guid),
       decidedAt = Value(decidedAt);
  static Insertable<AutoDownloadDecisionRow> custom({
    Expression<String>? feedUrl,
    Expression<String>? guid,
    Expression<DateTime>? decidedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (feedUrl != null) 'feed_url': feedUrl,
      if (guid != null) 'guid': guid,
      if (decidedAt != null) 'decided_at': decidedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AutoDownloadDecisionsCompanion copyWith({
    Value<String>? feedUrl,
    Value<String>? guid,
    Value<DateTime>? decidedAt,
    Value<int>? rowid,
  }) {
    return AutoDownloadDecisionsCompanion(
      feedUrl: feedUrl ?? this.feedUrl,
      guid: guid ?? this.guid,
      decidedAt: decidedAt ?? this.decidedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (feedUrl.present) {
      map['feed_url'] = Variable<String>(feedUrl.value);
    }
    if (guid.present) {
      map['guid'] = Variable<String>(guid.value);
    }
    if (decidedAt.present) {
      map['decided_at'] = Variable<DateTime>(decidedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AutoDownloadDecisionsCompanion(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('decidedAt: $decidedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SyncOutboxTable extends SyncOutbox
    with TableInfo<$SyncOutboxTable, SyncOutboxRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SyncOutboxTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  @override
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
    'kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _itemKeyMeta = const VerificationMeta(
    'itemKey',
  );
  @override
  late final GeneratedColumn<String> itemKey = GeneratedColumn<String>(
    'item_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _enqueuedAtMeta = const VerificationMeta(
    'enqueuedAt',
  );
  @override
  late final GeneratedColumn<int> enqueuedAt = GeneratedColumn<int>(
    'enqueued_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [kind, itemKey, enqueuedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'sync_outbox';
  @override
  VerificationContext validateIntegrity(
    Insertable<SyncOutboxRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('kind')) {
      context.handle(
        _kindMeta,
        kind.isAcceptableOrUnknown(data['kind']!, _kindMeta),
      );
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('item_key')) {
      context.handle(
        _itemKeyMeta,
        itemKey.isAcceptableOrUnknown(data['item_key']!, _itemKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_itemKeyMeta);
    }
    if (data.containsKey('enqueued_at')) {
      context.handle(
        _enqueuedAtMeta,
        enqueuedAt.isAcceptableOrUnknown(data['enqueued_at']!, _enqueuedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_enqueuedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {kind, itemKey};
  @override
  SyncOutboxRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SyncOutboxRow(
      kind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}kind'],
      )!,
      itemKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}item_key'],
      )!,
      enqueuedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}enqueued_at'],
      )!,
    );
  }

  @override
  $SyncOutboxTable createAlias(String alias) {
    return $SyncOutboxTable(attachedDatabase, alias);
  }
}

class SyncOutboxRow extends DataClass implements Insertable<SyncOutboxRow> {
  final String kind;
  final String itemKey;
  final int enqueuedAt;
  const SyncOutboxRow({
    required this.kind,
    required this.itemKey,
    required this.enqueuedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['kind'] = Variable<String>(kind);
    map['item_key'] = Variable<String>(itemKey);
    map['enqueued_at'] = Variable<int>(enqueuedAt);
    return map;
  }

  SyncOutboxCompanion toCompanion(bool nullToAbsent) {
    return SyncOutboxCompanion(
      kind: Value(kind),
      itemKey: Value(itemKey),
      enqueuedAt: Value(enqueuedAt),
    );
  }

  factory SyncOutboxRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SyncOutboxRow(
      kind: serializer.fromJson<String>(json['kind']),
      itemKey: serializer.fromJson<String>(json['itemKey']),
      enqueuedAt: serializer.fromJson<int>(json['enqueuedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'kind': serializer.toJson<String>(kind),
      'itemKey': serializer.toJson<String>(itemKey),
      'enqueuedAt': serializer.toJson<int>(enqueuedAt),
    };
  }

  SyncOutboxRow copyWith({String? kind, String? itemKey, int? enqueuedAt}) =>
      SyncOutboxRow(
        kind: kind ?? this.kind,
        itemKey: itemKey ?? this.itemKey,
        enqueuedAt: enqueuedAt ?? this.enqueuedAt,
      );
  SyncOutboxRow copyWithCompanion(SyncOutboxCompanion data) {
    return SyncOutboxRow(
      kind: data.kind.present ? data.kind.value : this.kind,
      itemKey: data.itemKey.present ? data.itemKey.value : this.itemKey,
      enqueuedAt: data.enqueuedAt.present
          ? data.enqueuedAt.value
          : this.enqueuedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SyncOutboxRow(')
          ..write('kind: $kind, ')
          ..write('itemKey: $itemKey, ')
          ..write('enqueuedAt: $enqueuedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(kind, itemKey, enqueuedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SyncOutboxRow &&
          other.kind == this.kind &&
          other.itemKey == this.itemKey &&
          other.enqueuedAt == this.enqueuedAt);
}

class SyncOutboxCompanion extends UpdateCompanion<SyncOutboxRow> {
  final Value<String> kind;
  final Value<String> itemKey;
  final Value<int> enqueuedAt;
  final Value<int> rowid;
  const SyncOutboxCompanion({
    this.kind = const Value.absent(),
    this.itemKey = const Value.absent(),
    this.enqueuedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SyncOutboxCompanion.insert({
    required String kind,
    required String itemKey,
    required int enqueuedAt,
    this.rowid = const Value.absent(),
  }) : kind = Value(kind),
       itemKey = Value(itemKey),
       enqueuedAt = Value(enqueuedAt);
  static Insertable<SyncOutboxRow> custom({
    Expression<String>? kind,
    Expression<String>? itemKey,
    Expression<int>? enqueuedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (kind != null) 'kind': kind,
      if (itemKey != null) 'item_key': itemKey,
      if (enqueuedAt != null) 'enqueued_at': enqueuedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SyncOutboxCompanion copyWith({
    Value<String>? kind,
    Value<String>? itemKey,
    Value<int>? enqueuedAt,
    Value<int>? rowid,
  }) {
    return SyncOutboxCompanion(
      kind: kind ?? this.kind,
      itemKey: itemKey ?? this.itemKey,
      enqueuedAt: enqueuedAt ?? this.enqueuedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (itemKey.present) {
      map['item_key'] = Variable<String>(itemKey.value);
    }
    if (enqueuedAt.present) {
      map['enqueued_at'] = Variable<int>(enqueuedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SyncOutboxCompanion(')
          ..write('kind: $kind, ')
          ..write('itemKey: $itemKey, ')
          ..write('enqueuedAt: $enqueuedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SettingStampsTable extends SettingStamps
    with TableInfo<$SettingStampsTable, SettingStampRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SettingStampsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _keyMeta = const VerificationMeta('key');
  @override
  late final GeneratedColumn<String> key = GeneratedColumn<String>(
    'key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deviceIdMeta = const VerificationMeta(
    'deviceId',
  );
  @override
  late final GeneratedColumn<String> deviceId = GeneratedColumn<String>(
    'device_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [key, updatedAt, deviceId];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'setting_stamps';
  @override
  VerificationContext validateIntegrity(
    Insertable<SettingStampRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('key')) {
      context.handle(
        _keyMeta,
        key.isAcceptableOrUnknown(data['key']!, _keyMeta),
      );
    } else if (isInserting) {
      context.missing(_keyMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('device_id')) {
      context.handle(
        _deviceIdMeta,
        deviceId.isAcceptableOrUnknown(data['device_id']!, _deviceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {key};
  @override
  SettingStampRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SettingStampRow(
      key: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}key'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      deviceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_id'],
      )!,
    );
  }

  @override
  $SettingStampsTable createAlias(String alias) {
    return $SettingStampsTable(attachedDatabase, alias);
  }
}

class SettingStampRow extends DataClass implements Insertable<SettingStampRow> {
  final String key;
  final DateTime updatedAt;
  final String deviceId;
  const SettingStampRow({
    required this.key,
    required this.updatedAt,
    required this.deviceId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['key'] = Variable<String>(key);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    map['device_id'] = Variable<String>(deviceId);
    return map;
  }

  SettingStampsCompanion toCompanion(bool nullToAbsent) {
    return SettingStampsCompanion(
      key: Value(key),
      updatedAt: Value(updatedAt),
      deviceId: Value(deviceId),
    );
  }

  factory SettingStampRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SettingStampRow(
      key: serializer.fromJson<String>(json['key']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      deviceId: serializer.fromJson<String>(json['deviceId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'key': serializer.toJson<String>(key),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'deviceId': serializer.toJson<String>(deviceId),
    };
  }

  SettingStampRow copyWith({
    String? key,
    DateTime? updatedAt,
    String? deviceId,
  }) => SettingStampRow(
    key: key ?? this.key,
    updatedAt: updatedAt ?? this.updatedAt,
    deviceId: deviceId ?? this.deviceId,
  );
  SettingStampRow copyWithCompanion(SettingStampsCompanion data) {
    return SettingStampRow(
      key: data.key.present ? data.key.value : this.key,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      deviceId: data.deviceId.present ? data.deviceId.value : this.deviceId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SettingStampRow(')
          ..write('key: $key, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(key, updatedAt, deviceId);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SettingStampRow &&
          other.key == this.key &&
          other.updatedAt == this.updatedAt &&
          other.deviceId == this.deviceId);
}

class SettingStampsCompanion extends UpdateCompanion<SettingStampRow> {
  final Value<String> key;
  final Value<DateTime> updatedAt;
  final Value<String> deviceId;
  final Value<int> rowid;
  const SettingStampsCompanion({
    this.key = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.deviceId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SettingStampsCompanion.insert({
    required String key,
    required DateTime updatedAt,
    required String deviceId,
    this.rowid = const Value.absent(),
  }) : key = Value(key),
       updatedAt = Value(updatedAt),
       deviceId = Value(deviceId);
  static Insertable<SettingStampRow> custom({
    Expression<String>? key,
    Expression<DateTime>? updatedAt,
    Expression<String>? deviceId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (key != null) 'key': key,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (deviceId != null) 'device_id': deviceId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SettingStampsCompanion copyWith({
    Value<String>? key,
    Value<DateTime>? updatedAt,
    Value<String>? deviceId,
    Value<int>? rowid,
  }) {
    return SettingStampsCompanion(
      key: key ?? this.key,
      updatedAt: updatedAt ?? this.updatedAt,
      deviceId: deviceId ?? this.deviceId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (key.present) {
      map['key'] = Variable<String>(key.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (deviceId.present) {
      map['device_id'] = Variable<String>(deviceId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SettingStampsCompanion(')
          ..write('key: $key, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SyncQueueRetainedTable extends SyncQueueRetained
    with TableInfo<$SyncQueueRetainedTable, SyncQueueRetainedRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SyncQueueRetainedTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _feedUrlMeta = const VerificationMeta(
    'feedUrl',
  );
  @override
  late final GeneratedColumn<String> feedUrl = GeneratedColumn<String>(
    'feed_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _guidMeta = const VerificationMeta('guid');
  @override
  late final GeneratedColumn<String> guid = GeneratedColumn<String>(
    'guid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [feedUrl, guid];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'sync_queue_retained';
  @override
  VerificationContext validateIntegrity(
    Insertable<SyncQueueRetainedRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('feed_url')) {
      context.handle(
        _feedUrlMeta,
        feedUrl.isAcceptableOrUnknown(data['feed_url']!, _feedUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_feedUrlMeta);
    }
    if (data.containsKey('guid')) {
      context.handle(
        _guidMeta,
        guid.isAcceptableOrUnknown(data['guid']!, _guidMeta),
      );
    } else if (isInserting) {
      context.missing(_guidMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {feedUrl, guid};
  @override
  SyncQueueRetainedRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SyncQueueRetainedRow(
      feedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_url'],
      )!,
      guid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}guid'],
      )!,
    );
  }

  @override
  $SyncQueueRetainedTable createAlias(String alias) {
    return $SyncQueueRetainedTable(attachedDatabase, alias);
  }
}

class SyncQueueRetainedRow extends DataClass
    implements Insertable<SyncQueueRetainedRow> {
  final String feedUrl;
  final String guid;
  const SyncQueueRetainedRow({required this.feedUrl, required this.guid});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['feed_url'] = Variable<String>(feedUrl);
    map['guid'] = Variable<String>(guid);
    return map;
  }

  SyncQueueRetainedCompanion toCompanion(bool nullToAbsent) {
    return SyncQueueRetainedCompanion(
      feedUrl: Value(feedUrl),
      guid: Value(guid),
    );
  }

  factory SyncQueueRetainedRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SyncQueueRetainedRow(
      feedUrl: serializer.fromJson<String>(json['feedUrl']),
      guid: serializer.fromJson<String>(json['guid']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'feedUrl': serializer.toJson<String>(feedUrl),
      'guid': serializer.toJson<String>(guid),
    };
  }

  SyncQueueRetainedRow copyWith({String? feedUrl, String? guid}) =>
      SyncQueueRetainedRow(
        feedUrl: feedUrl ?? this.feedUrl,
        guid: guid ?? this.guid,
      );
  SyncQueueRetainedRow copyWithCompanion(SyncQueueRetainedCompanion data) {
    return SyncQueueRetainedRow(
      feedUrl: data.feedUrl.present ? data.feedUrl.value : this.feedUrl,
      guid: data.guid.present ? data.guid.value : this.guid,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SyncQueueRetainedRow(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(feedUrl, guid);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SyncQueueRetainedRow &&
          other.feedUrl == this.feedUrl &&
          other.guid == this.guid);
}

class SyncQueueRetainedCompanion extends UpdateCompanion<SyncQueueRetainedRow> {
  final Value<String> feedUrl;
  final Value<String> guid;
  final Value<int> rowid;
  const SyncQueueRetainedCompanion({
    this.feedUrl = const Value.absent(),
    this.guid = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SyncQueueRetainedCompanion.insert({
    required String feedUrl,
    required String guid,
    this.rowid = const Value.absent(),
  }) : feedUrl = Value(feedUrl),
       guid = Value(guid);
  static Insertable<SyncQueueRetainedRow> custom({
    Expression<String>? feedUrl,
    Expression<String>? guid,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (feedUrl != null) 'feed_url': feedUrl,
      if (guid != null) 'guid': guid,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SyncQueueRetainedCompanion copyWith({
    Value<String>? feedUrl,
    Value<String>? guid,
    Value<int>? rowid,
  }) {
    return SyncQueueRetainedCompanion(
      feedUrl: feedUrl ?? this.feedUrl,
      guid: guid ?? this.guid,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (feedUrl.present) {
      map['feed_url'] = Variable<String>(feedUrl.value);
    }
    if (guid.present) {
      map['guid'] = Variable<String>(guid.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SyncQueueRetainedCompanion(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $PodcastPlaybackSettingsTable extends PodcastPlaybackSettings
    with TableInfo<$PodcastPlaybackSettingsTable, PodcastPlaybackSettingsRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PodcastPlaybackSettingsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _feedUrlMeta = const VerificationMeta(
    'feedUrl',
  );
  @override
  late final GeneratedColumn<String> feedUrl = GeneratedColumn<String>(
    'feed_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _speedMeta = const VerificationMeta('speed');
  @override
  late final GeneratedColumn<double> speed = GeneratedColumn<double>(
    'speed',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _skipIntroSecondsMeta = const VerificationMeta(
    'skipIntroSeconds',
  );
  @override
  late final GeneratedColumn<int> skipIntroSeconds = GeneratedColumn<int>(
    'skip_intro_seconds',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _skipOutroSecondsMeta = const VerificationMeta(
    'skipOutroSeconds',
  );
  @override
  late final GeneratedColumn<int> skipOutroSeconds = GeneratedColumn<int>(
    'skip_outro_seconds',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _trimLevelMeta = const VerificationMeta(
    'trimLevel',
  );
  @override
  late final GeneratedColumn<String> trimLevel = GeneratedColumn<String>(
    'trim_level',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _voiceBoostMeta = const VerificationMeta(
    'voiceBoost',
  );
  @override
  late final GeneratedColumn<bool> voiceBoost = GeneratedColumn<bool>(
    'voice_boost',
    aliasedName,
    true,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("voice_boost" IN (0, 1))',
    ),
  );
  static const VerificationMeta _skipSponsorChaptersMeta =
      const VerificationMeta('skipSponsorChapters');
  @override
  late final GeneratedColumn<bool> skipSponsorChapters = GeneratedColumn<bool>(
    'skip_sponsor_chapters',
    aliasedName,
    true,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("skip_sponsor_chapters" IN (0, 1))',
    ),
  );
  static const VerificationMeta _autoTranscribeMeta = const VerificationMeta(
    'autoTranscribe',
  );
  @override
  late final GeneratedColumn<String> autoTranscribe = GeneratedColumn<String>(
    'auto_transcribe',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deviceIdMeta = const VerificationMeta(
    'deviceId',
  );
  @override
  late final GeneratedColumn<String> deviceId = GeneratedColumn<String>(
    'device_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    feedUrl,
    speed,
    skipIntroSeconds,
    skipOutroSeconds,
    trimLevel,
    voiceBoost,
    skipSponsorChapters,
    autoTranscribe,
    updatedAt,
    deviceId,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'podcast_playback_settings';
  @override
  VerificationContext validateIntegrity(
    Insertable<PodcastPlaybackSettingsRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('feed_url')) {
      context.handle(
        _feedUrlMeta,
        feedUrl.isAcceptableOrUnknown(data['feed_url']!, _feedUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_feedUrlMeta);
    }
    if (data.containsKey('speed')) {
      context.handle(
        _speedMeta,
        speed.isAcceptableOrUnknown(data['speed']!, _speedMeta),
      );
    }
    if (data.containsKey('skip_intro_seconds')) {
      context.handle(
        _skipIntroSecondsMeta,
        skipIntroSeconds.isAcceptableOrUnknown(
          data['skip_intro_seconds']!,
          _skipIntroSecondsMeta,
        ),
      );
    }
    if (data.containsKey('skip_outro_seconds')) {
      context.handle(
        _skipOutroSecondsMeta,
        skipOutroSeconds.isAcceptableOrUnknown(
          data['skip_outro_seconds']!,
          _skipOutroSecondsMeta,
        ),
      );
    }
    if (data.containsKey('trim_level')) {
      context.handle(
        _trimLevelMeta,
        trimLevel.isAcceptableOrUnknown(data['trim_level']!, _trimLevelMeta),
      );
    }
    if (data.containsKey('voice_boost')) {
      context.handle(
        _voiceBoostMeta,
        voiceBoost.isAcceptableOrUnknown(data['voice_boost']!, _voiceBoostMeta),
      );
    }
    if (data.containsKey('skip_sponsor_chapters')) {
      context.handle(
        _skipSponsorChaptersMeta,
        skipSponsorChapters.isAcceptableOrUnknown(
          data['skip_sponsor_chapters']!,
          _skipSponsorChaptersMeta,
        ),
      );
    }
    if (data.containsKey('auto_transcribe')) {
      context.handle(
        _autoTranscribeMeta,
        autoTranscribe.isAcceptableOrUnknown(
          data['auto_transcribe']!,
          _autoTranscribeMeta,
        ),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('device_id')) {
      context.handle(
        _deviceIdMeta,
        deviceId.isAcceptableOrUnknown(data['device_id']!, _deviceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {feedUrl};
  @override
  PodcastPlaybackSettingsRow map(
    Map<String, dynamic> data, {
    String? tablePrefix,
  }) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PodcastPlaybackSettingsRow(
      feedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_url'],
      )!,
      speed: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}speed'],
      ),
      skipIntroSeconds: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}skip_intro_seconds'],
      )!,
      skipOutroSeconds: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}skip_outro_seconds'],
      )!,
      trimLevel: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}trim_level'],
      ),
      voiceBoost: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}voice_boost'],
      ),
      skipSponsorChapters: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}skip_sponsor_chapters'],
      ),
      autoTranscribe: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}auto_transcribe'],
      ),
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      deviceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_id'],
      )!,
    );
  }

  @override
  $PodcastPlaybackSettingsTable createAlias(String alias) {
    return $PodcastPlaybackSettingsTable(attachedDatabase, alias);
  }
}

class PodcastPlaybackSettingsRow extends DataClass
    implements Insertable<PodcastPlaybackSettingsRow> {
  final String feedUrl;
  final double? speed;
  final int skipIntroSeconds;
  final int skipOutroSeconds;
  final String? trimLevel;
  final bool? voiceBoost;

  /// Skip sponsor chapters (D23, v15): null is off.
  final bool? skipSponsorChapters;

  /// Automatic transcription of new episodes (D35, v18): `always` or `never`;
  /// null follows the general setting.
  final String? autoTranscribe;
  final DateTime updatedAt;
  final String deviceId;
  const PodcastPlaybackSettingsRow({
    required this.feedUrl,
    this.speed,
    required this.skipIntroSeconds,
    required this.skipOutroSeconds,
    this.trimLevel,
    this.voiceBoost,
    this.skipSponsorChapters,
    this.autoTranscribe,
    required this.updatedAt,
    required this.deviceId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['feed_url'] = Variable<String>(feedUrl);
    if (!nullToAbsent || speed != null) {
      map['speed'] = Variable<double>(speed);
    }
    map['skip_intro_seconds'] = Variable<int>(skipIntroSeconds);
    map['skip_outro_seconds'] = Variable<int>(skipOutroSeconds);
    if (!nullToAbsent || trimLevel != null) {
      map['trim_level'] = Variable<String>(trimLevel);
    }
    if (!nullToAbsent || voiceBoost != null) {
      map['voice_boost'] = Variable<bool>(voiceBoost);
    }
    if (!nullToAbsent || skipSponsorChapters != null) {
      map['skip_sponsor_chapters'] = Variable<bool>(skipSponsorChapters);
    }
    if (!nullToAbsent || autoTranscribe != null) {
      map['auto_transcribe'] = Variable<String>(autoTranscribe);
    }
    map['updated_at'] = Variable<DateTime>(updatedAt);
    map['device_id'] = Variable<String>(deviceId);
    return map;
  }

  PodcastPlaybackSettingsCompanion toCompanion(bool nullToAbsent) {
    return PodcastPlaybackSettingsCompanion(
      feedUrl: Value(feedUrl),
      speed: speed == null && nullToAbsent
          ? const Value.absent()
          : Value(speed),
      skipIntroSeconds: Value(skipIntroSeconds),
      skipOutroSeconds: Value(skipOutroSeconds),
      trimLevel: trimLevel == null && nullToAbsent
          ? const Value.absent()
          : Value(trimLevel),
      voiceBoost: voiceBoost == null && nullToAbsent
          ? const Value.absent()
          : Value(voiceBoost),
      skipSponsorChapters: skipSponsorChapters == null && nullToAbsent
          ? const Value.absent()
          : Value(skipSponsorChapters),
      autoTranscribe: autoTranscribe == null && nullToAbsent
          ? const Value.absent()
          : Value(autoTranscribe),
      updatedAt: Value(updatedAt),
      deviceId: Value(deviceId),
    );
  }

  factory PodcastPlaybackSettingsRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PodcastPlaybackSettingsRow(
      feedUrl: serializer.fromJson<String>(json['feedUrl']),
      speed: serializer.fromJson<double?>(json['speed']),
      skipIntroSeconds: serializer.fromJson<int>(json['skipIntroSeconds']),
      skipOutroSeconds: serializer.fromJson<int>(json['skipOutroSeconds']),
      trimLevel: serializer.fromJson<String?>(json['trimLevel']),
      voiceBoost: serializer.fromJson<bool?>(json['voiceBoost']),
      skipSponsorChapters: serializer.fromJson<bool?>(
        json['skipSponsorChapters'],
      ),
      autoTranscribe: serializer.fromJson<String?>(json['autoTranscribe']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      deviceId: serializer.fromJson<String>(json['deviceId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'feedUrl': serializer.toJson<String>(feedUrl),
      'speed': serializer.toJson<double?>(speed),
      'skipIntroSeconds': serializer.toJson<int>(skipIntroSeconds),
      'skipOutroSeconds': serializer.toJson<int>(skipOutroSeconds),
      'trimLevel': serializer.toJson<String?>(trimLevel),
      'voiceBoost': serializer.toJson<bool?>(voiceBoost),
      'skipSponsorChapters': serializer.toJson<bool?>(skipSponsorChapters),
      'autoTranscribe': serializer.toJson<String?>(autoTranscribe),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'deviceId': serializer.toJson<String>(deviceId),
    };
  }

  PodcastPlaybackSettingsRow copyWith({
    String? feedUrl,
    Value<double?> speed = const Value.absent(),
    int? skipIntroSeconds,
    int? skipOutroSeconds,
    Value<String?> trimLevel = const Value.absent(),
    Value<bool?> voiceBoost = const Value.absent(),
    Value<bool?> skipSponsorChapters = const Value.absent(),
    Value<String?> autoTranscribe = const Value.absent(),
    DateTime? updatedAt,
    String? deviceId,
  }) => PodcastPlaybackSettingsRow(
    feedUrl: feedUrl ?? this.feedUrl,
    speed: speed.present ? speed.value : this.speed,
    skipIntroSeconds: skipIntroSeconds ?? this.skipIntroSeconds,
    skipOutroSeconds: skipOutroSeconds ?? this.skipOutroSeconds,
    trimLevel: trimLevel.present ? trimLevel.value : this.trimLevel,
    voiceBoost: voiceBoost.present ? voiceBoost.value : this.voiceBoost,
    skipSponsorChapters: skipSponsorChapters.present
        ? skipSponsorChapters.value
        : this.skipSponsorChapters,
    autoTranscribe: autoTranscribe.present
        ? autoTranscribe.value
        : this.autoTranscribe,
    updatedAt: updatedAt ?? this.updatedAt,
    deviceId: deviceId ?? this.deviceId,
  );
  PodcastPlaybackSettingsRow copyWithCompanion(
    PodcastPlaybackSettingsCompanion data,
  ) {
    return PodcastPlaybackSettingsRow(
      feedUrl: data.feedUrl.present ? data.feedUrl.value : this.feedUrl,
      speed: data.speed.present ? data.speed.value : this.speed,
      skipIntroSeconds: data.skipIntroSeconds.present
          ? data.skipIntroSeconds.value
          : this.skipIntroSeconds,
      skipOutroSeconds: data.skipOutroSeconds.present
          ? data.skipOutroSeconds.value
          : this.skipOutroSeconds,
      trimLevel: data.trimLevel.present ? data.trimLevel.value : this.trimLevel,
      voiceBoost: data.voiceBoost.present
          ? data.voiceBoost.value
          : this.voiceBoost,
      skipSponsorChapters: data.skipSponsorChapters.present
          ? data.skipSponsorChapters.value
          : this.skipSponsorChapters,
      autoTranscribe: data.autoTranscribe.present
          ? data.autoTranscribe.value
          : this.autoTranscribe,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      deviceId: data.deviceId.present ? data.deviceId.value : this.deviceId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PodcastPlaybackSettingsRow(')
          ..write('feedUrl: $feedUrl, ')
          ..write('speed: $speed, ')
          ..write('skipIntroSeconds: $skipIntroSeconds, ')
          ..write('skipOutroSeconds: $skipOutroSeconds, ')
          ..write('trimLevel: $trimLevel, ')
          ..write('voiceBoost: $voiceBoost, ')
          ..write('skipSponsorChapters: $skipSponsorChapters, ')
          ..write('autoTranscribe: $autoTranscribe, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    feedUrl,
    speed,
    skipIntroSeconds,
    skipOutroSeconds,
    trimLevel,
    voiceBoost,
    skipSponsorChapters,
    autoTranscribe,
    updatedAt,
    deviceId,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PodcastPlaybackSettingsRow &&
          other.feedUrl == this.feedUrl &&
          other.speed == this.speed &&
          other.skipIntroSeconds == this.skipIntroSeconds &&
          other.skipOutroSeconds == this.skipOutroSeconds &&
          other.trimLevel == this.trimLevel &&
          other.voiceBoost == this.voiceBoost &&
          other.skipSponsorChapters == this.skipSponsorChapters &&
          other.autoTranscribe == this.autoTranscribe &&
          other.updatedAt == this.updatedAt &&
          other.deviceId == this.deviceId);
}

class PodcastPlaybackSettingsCompanion
    extends UpdateCompanion<PodcastPlaybackSettingsRow> {
  final Value<String> feedUrl;
  final Value<double?> speed;
  final Value<int> skipIntroSeconds;
  final Value<int> skipOutroSeconds;
  final Value<String?> trimLevel;
  final Value<bool?> voiceBoost;
  final Value<bool?> skipSponsorChapters;
  final Value<String?> autoTranscribe;
  final Value<DateTime> updatedAt;
  final Value<String> deviceId;
  final Value<int> rowid;
  const PodcastPlaybackSettingsCompanion({
    this.feedUrl = const Value.absent(),
    this.speed = const Value.absent(),
    this.skipIntroSeconds = const Value.absent(),
    this.skipOutroSeconds = const Value.absent(),
    this.trimLevel = const Value.absent(),
    this.voiceBoost = const Value.absent(),
    this.skipSponsorChapters = const Value.absent(),
    this.autoTranscribe = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.deviceId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PodcastPlaybackSettingsCompanion.insert({
    required String feedUrl,
    this.speed = const Value.absent(),
    this.skipIntroSeconds = const Value.absent(),
    this.skipOutroSeconds = const Value.absent(),
    this.trimLevel = const Value.absent(),
    this.voiceBoost = const Value.absent(),
    this.skipSponsorChapters = const Value.absent(),
    this.autoTranscribe = const Value.absent(),
    required DateTime updatedAt,
    required String deviceId,
    this.rowid = const Value.absent(),
  }) : feedUrl = Value(feedUrl),
       updatedAt = Value(updatedAt),
       deviceId = Value(deviceId);
  static Insertable<PodcastPlaybackSettingsRow> custom({
    Expression<String>? feedUrl,
    Expression<double>? speed,
    Expression<int>? skipIntroSeconds,
    Expression<int>? skipOutroSeconds,
    Expression<String>? trimLevel,
    Expression<bool>? voiceBoost,
    Expression<bool>? skipSponsorChapters,
    Expression<String>? autoTranscribe,
    Expression<DateTime>? updatedAt,
    Expression<String>? deviceId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (feedUrl != null) 'feed_url': feedUrl,
      if (speed != null) 'speed': speed,
      if (skipIntroSeconds != null) 'skip_intro_seconds': skipIntroSeconds,
      if (skipOutroSeconds != null) 'skip_outro_seconds': skipOutroSeconds,
      if (trimLevel != null) 'trim_level': trimLevel,
      if (voiceBoost != null) 'voice_boost': voiceBoost,
      if (skipSponsorChapters != null)
        'skip_sponsor_chapters': skipSponsorChapters,
      if (autoTranscribe != null) 'auto_transcribe': autoTranscribe,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (deviceId != null) 'device_id': deviceId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PodcastPlaybackSettingsCompanion copyWith({
    Value<String>? feedUrl,
    Value<double?>? speed,
    Value<int>? skipIntroSeconds,
    Value<int>? skipOutroSeconds,
    Value<String?>? trimLevel,
    Value<bool?>? voiceBoost,
    Value<bool?>? skipSponsorChapters,
    Value<String?>? autoTranscribe,
    Value<DateTime>? updatedAt,
    Value<String>? deviceId,
    Value<int>? rowid,
  }) {
    return PodcastPlaybackSettingsCompanion(
      feedUrl: feedUrl ?? this.feedUrl,
      speed: speed ?? this.speed,
      skipIntroSeconds: skipIntroSeconds ?? this.skipIntroSeconds,
      skipOutroSeconds: skipOutroSeconds ?? this.skipOutroSeconds,
      trimLevel: trimLevel ?? this.trimLevel,
      voiceBoost: voiceBoost ?? this.voiceBoost,
      skipSponsorChapters: skipSponsorChapters ?? this.skipSponsorChapters,
      autoTranscribe: autoTranscribe ?? this.autoTranscribe,
      updatedAt: updatedAt ?? this.updatedAt,
      deviceId: deviceId ?? this.deviceId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (feedUrl.present) {
      map['feed_url'] = Variable<String>(feedUrl.value);
    }
    if (speed.present) {
      map['speed'] = Variable<double>(speed.value);
    }
    if (skipIntroSeconds.present) {
      map['skip_intro_seconds'] = Variable<int>(skipIntroSeconds.value);
    }
    if (skipOutroSeconds.present) {
      map['skip_outro_seconds'] = Variable<int>(skipOutroSeconds.value);
    }
    if (trimLevel.present) {
      map['trim_level'] = Variable<String>(trimLevel.value);
    }
    if (voiceBoost.present) {
      map['voice_boost'] = Variable<bool>(voiceBoost.value);
    }
    if (skipSponsorChapters.present) {
      map['skip_sponsor_chapters'] = Variable<bool>(skipSponsorChapters.value);
    }
    if (autoTranscribe.present) {
      map['auto_transcribe'] = Variable<String>(autoTranscribe.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (deviceId.present) {
      map['device_id'] = Variable<String>(deviceId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PodcastPlaybackSettingsCompanion(')
          ..write('feedUrl: $feedUrl, ')
          ..write('speed: $speed, ')
          ..write('skipIntroSeconds: $skipIntroSeconds, ')
          ..write('skipOutroSeconds: $skipOutroSeconds, ')
          ..write('trimLevel: $trimLevel, ')
          ..write('voiceBoost: $voiceBoost, ')
          ..write('skipSponsorChapters: $skipSponsorChapters, ')
          ..write('autoTranscribe: $autoTranscribe, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ListeningHistoryTable extends ListeningHistory
    with TableInfo<$ListeningHistoryTable, ListeningHistoryRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ListeningHistoryTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _feedUrlMeta = const VerificationMeta(
    'feedUrl',
  );
  @override
  late final GeneratedColumn<String> feedUrl = GeneratedColumn<String>(
    'feed_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _guidMeta = const VerificationMeta('guid');
  @override
  late final GeneratedColumn<String> guid = GeneratedColumn<String>(
    'guid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _listenedAtMeta = const VerificationMeta(
    'listenedAt',
  );
  @override
  late final GeneratedColumn<DateTime> listenedAt = GeneratedColumn<DateTime>(
    'listened_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _episodeTitleMeta = const VerificationMeta(
    'episodeTitle',
  );
  @override
  late final GeneratedColumn<String> episodeTitle = GeneratedColumn<String>(
    'episode_title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _podcastTitleMeta = const VerificationMeta(
    'podcastTitle',
  );
  @override
  late final GeneratedColumn<String> podcastTitle = GeneratedColumn<String>(
    'podcast_title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _imageUrlMeta = const VerificationMeta(
    'imageUrl',
  );
  @override
  late final GeneratedColumn<String> imageUrl = GeneratedColumn<String>(
    'image_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _enclosureUrlMeta = const VerificationMeta(
    'enclosureUrl',
  );
  @override
  late final GeneratedColumn<String> enclosureUrl = GeneratedColumn<String>(
    'enclosure_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _durationMsMeta = const VerificationMeta(
    'durationMs',
  );
  @override
  late final GeneratedColumn<int> durationMs = GeneratedColumn<int>(
    'duration_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _publishedAtMeta = const VerificationMeta(
    'publishedAt',
  );
  @override
  late final GeneratedColumn<DateTime> publishedAt = GeneratedColumn<DateTime>(
    'published_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _removedMeta = const VerificationMeta(
    'removed',
  );
  @override
  late final GeneratedColumn<bool> removed = GeneratedColumn<bool>(
    'removed',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("removed" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deviceIdMeta = const VerificationMeta(
    'deviceId',
  );
  @override
  late final GeneratedColumn<String> deviceId = GeneratedColumn<String>(
    'device_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    feedUrl,
    guid,
    listenedAt,
    episodeTitle,
    podcastTitle,
    imageUrl,
    enclosureUrl,
    durationMs,
    publishedAt,
    removed,
    updatedAt,
    deviceId,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'listening_history';
  @override
  VerificationContext validateIntegrity(
    Insertable<ListeningHistoryRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('feed_url')) {
      context.handle(
        _feedUrlMeta,
        feedUrl.isAcceptableOrUnknown(data['feed_url']!, _feedUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_feedUrlMeta);
    }
    if (data.containsKey('guid')) {
      context.handle(
        _guidMeta,
        guid.isAcceptableOrUnknown(data['guid']!, _guidMeta),
      );
    } else if (isInserting) {
      context.missing(_guidMeta);
    }
    if (data.containsKey('listened_at')) {
      context.handle(
        _listenedAtMeta,
        listenedAt.isAcceptableOrUnknown(data['listened_at']!, _listenedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_listenedAtMeta);
    }
    if (data.containsKey('episode_title')) {
      context.handle(
        _episodeTitleMeta,
        episodeTitle.isAcceptableOrUnknown(
          data['episode_title']!,
          _episodeTitleMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_episodeTitleMeta);
    }
    if (data.containsKey('podcast_title')) {
      context.handle(
        _podcastTitleMeta,
        podcastTitle.isAcceptableOrUnknown(
          data['podcast_title']!,
          _podcastTitleMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_podcastTitleMeta);
    }
    if (data.containsKey('image_url')) {
      context.handle(
        _imageUrlMeta,
        imageUrl.isAcceptableOrUnknown(data['image_url']!, _imageUrlMeta),
      );
    }
    if (data.containsKey('enclosure_url')) {
      context.handle(
        _enclosureUrlMeta,
        enclosureUrl.isAcceptableOrUnknown(
          data['enclosure_url']!,
          _enclosureUrlMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_enclosureUrlMeta);
    }
    if (data.containsKey('duration_ms')) {
      context.handle(
        _durationMsMeta,
        durationMs.isAcceptableOrUnknown(data['duration_ms']!, _durationMsMeta),
      );
    }
    if (data.containsKey('published_at')) {
      context.handle(
        _publishedAtMeta,
        publishedAt.isAcceptableOrUnknown(
          data['published_at']!,
          _publishedAtMeta,
        ),
      );
    }
    if (data.containsKey('removed')) {
      context.handle(
        _removedMeta,
        removed.isAcceptableOrUnknown(data['removed']!, _removedMeta),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('device_id')) {
      context.handle(
        _deviceIdMeta,
        deviceId.isAcceptableOrUnknown(data['device_id']!, _deviceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {feedUrl, guid};
  @override
  ListeningHistoryRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ListeningHistoryRow(
      feedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_url'],
      )!,
      guid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}guid'],
      )!,
      listenedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}listened_at'],
      )!,
      episodeTitle: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}episode_title'],
      )!,
      podcastTitle: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}podcast_title'],
      )!,
      imageUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}image_url'],
      )!,
      enclosureUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}enclosure_url'],
      )!,
      durationMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}duration_ms'],
      )!,
      publishedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}published_at'],
      ),
      removed: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}removed'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      deviceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_id'],
      )!,
    );
  }

  @override
  $ListeningHistoryTable createAlias(String alias) {
    return $ListeningHistoryTable(attachedDatabase, alias);
  }
}

class ListeningHistoryRow extends DataClass
    implements Insertable<ListeningHistoryRow> {
  final String feedUrl;
  final String guid;
  final DateTime listenedAt;
  final String episodeTitle;
  final String podcastTitle;

  /// The episode image, else the podcast cover; empty when there is none.
  final String imageUrl;
  final String enclosureUrl;

  /// Episode length in milliseconds; 0 when unknown.
  final int durationMs;
  final DateTime? publishedAt;
  final bool removed;
  final DateTime updatedAt;
  final String deviceId;
  const ListeningHistoryRow({
    required this.feedUrl,
    required this.guid,
    required this.listenedAt,
    required this.episodeTitle,
    required this.podcastTitle,
    required this.imageUrl,
    required this.enclosureUrl,
    required this.durationMs,
    this.publishedAt,
    required this.removed,
    required this.updatedAt,
    required this.deviceId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['feed_url'] = Variable<String>(feedUrl);
    map['guid'] = Variable<String>(guid);
    map['listened_at'] = Variable<DateTime>(listenedAt);
    map['episode_title'] = Variable<String>(episodeTitle);
    map['podcast_title'] = Variable<String>(podcastTitle);
    map['image_url'] = Variable<String>(imageUrl);
    map['enclosure_url'] = Variable<String>(enclosureUrl);
    map['duration_ms'] = Variable<int>(durationMs);
    if (!nullToAbsent || publishedAt != null) {
      map['published_at'] = Variable<DateTime>(publishedAt);
    }
    map['removed'] = Variable<bool>(removed);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    map['device_id'] = Variable<String>(deviceId);
    return map;
  }

  ListeningHistoryCompanion toCompanion(bool nullToAbsent) {
    return ListeningHistoryCompanion(
      feedUrl: Value(feedUrl),
      guid: Value(guid),
      listenedAt: Value(listenedAt),
      episodeTitle: Value(episodeTitle),
      podcastTitle: Value(podcastTitle),
      imageUrl: Value(imageUrl),
      enclosureUrl: Value(enclosureUrl),
      durationMs: Value(durationMs),
      publishedAt: publishedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(publishedAt),
      removed: Value(removed),
      updatedAt: Value(updatedAt),
      deviceId: Value(deviceId),
    );
  }

  factory ListeningHistoryRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ListeningHistoryRow(
      feedUrl: serializer.fromJson<String>(json['feedUrl']),
      guid: serializer.fromJson<String>(json['guid']),
      listenedAt: serializer.fromJson<DateTime>(json['listenedAt']),
      episodeTitle: serializer.fromJson<String>(json['episodeTitle']),
      podcastTitle: serializer.fromJson<String>(json['podcastTitle']),
      imageUrl: serializer.fromJson<String>(json['imageUrl']),
      enclosureUrl: serializer.fromJson<String>(json['enclosureUrl']),
      durationMs: serializer.fromJson<int>(json['durationMs']),
      publishedAt: serializer.fromJson<DateTime?>(json['publishedAt']),
      removed: serializer.fromJson<bool>(json['removed']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      deviceId: serializer.fromJson<String>(json['deviceId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'feedUrl': serializer.toJson<String>(feedUrl),
      'guid': serializer.toJson<String>(guid),
      'listenedAt': serializer.toJson<DateTime>(listenedAt),
      'episodeTitle': serializer.toJson<String>(episodeTitle),
      'podcastTitle': serializer.toJson<String>(podcastTitle),
      'imageUrl': serializer.toJson<String>(imageUrl),
      'enclosureUrl': serializer.toJson<String>(enclosureUrl),
      'durationMs': serializer.toJson<int>(durationMs),
      'publishedAt': serializer.toJson<DateTime?>(publishedAt),
      'removed': serializer.toJson<bool>(removed),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'deviceId': serializer.toJson<String>(deviceId),
    };
  }

  ListeningHistoryRow copyWith({
    String? feedUrl,
    String? guid,
    DateTime? listenedAt,
    String? episodeTitle,
    String? podcastTitle,
    String? imageUrl,
    String? enclosureUrl,
    int? durationMs,
    Value<DateTime?> publishedAt = const Value.absent(),
    bool? removed,
    DateTime? updatedAt,
    String? deviceId,
  }) => ListeningHistoryRow(
    feedUrl: feedUrl ?? this.feedUrl,
    guid: guid ?? this.guid,
    listenedAt: listenedAt ?? this.listenedAt,
    episodeTitle: episodeTitle ?? this.episodeTitle,
    podcastTitle: podcastTitle ?? this.podcastTitle,
    imageUrl: imageUrl ?? this.imageUrl,
    enclosureUrl: enclosureUrl ?? this.enclosureUrl,
    durationMs: durationMs ?? this.durationMs,
    publishedAt: publishedAt.present ? publishedAt.value : this.publishedAt,
    removed: removed ?? this.removed,
    updatedAt: updatedAt ?? this.updatedAt,
    deviceId: deviceId ?? this.deviceId,
  );
  ListeningHistoryRow copyWithCompanion(ListeningHistoryCompanion data) {
    return ListeningHistoryRow(
      feedUrl: data.feedUrl.present ? data.feedUrl.value : this.feedUrl,
      guid: data.guid.present ? data.guid.value : this.guid,
      listenedAt: data.listenedAt.present
          ? data.listenedAt.value
          : this.listenedAt,
      episodeTitle: data.episodeTitle.present
          ? data.episodeTitle.value
          : this.episodeTitle,
      podcastTitle: data.podcastTitle.present
          ? data.podcastTitle.value
          : this.podcastTitle,
      imageUrl: data.imageUrl.present ? data.imageUrl.value : this.imageUrl,
      enclosureUrl: data.enclosureUrl.present
          ? data.enclosureUrl.value
          : this.enclosureUrl,
      durationMs: data.durationMs.present
          ? data.durationMs.value
          : this.durationMs,
      publishedAt: data.publishedAt.present
          ? data.publishedAt.value
          : this.publishedAt,
      removed: data.removed.present ? data.removed.value : this.removed,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      deviceId: data.deviceId.present ? data.deviceId.value : this.deviceId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ListeningHistoryRow(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('listenedAt: $listenedAt, ')
          ..write('episodeTitle: $episodeTitle, ')
          ..write('podcastTitle: $podcastTitle, ')
          ..write('imageUrl: $imageUrl, ')
          ..write('enclosureUrl: $enclosureUrl, ')
          ..write('durationMs: $durationMs, ')
          ..write('publishedAt: $publishedAt, ')
          ..write('removed: $removed, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    feedUrl,
    guid,
    listenedAt,
    episodeTitle,
    podcastTitle,
    imageUrl,
    enclosureUrl,
    durationMs,
    publishedAt,
    removed,
    updatedAt,
    deviceId,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ListeningHistoryRow &&
          other.feedUrl == this.feedUrl &&
          other.guid == this.guid &&
          other.listenedAt == this.listenedAt &&
          other.episodeTitle == this.episodeTitle &&
          other.podcastTitle == this.podcastTitle &&
          other.imageUrl == this.imageUrl &&
          other.enclosureUrl == this.enclosureUrl &&
          other.durationMs == this.durationMs &&
          other.publishedAt == this.publishedAt &&
          other.removed == this.removed &&
          other.updatedAt == this.updatedAt &&
          other.deviceId == this.deviceId);
}

class ListeningHistoryCompanion extends UpdateCompanion<ListeningHistoryRow> {
  final Value<String> feedUrl;
  final Value<String> guid;
  final Value<DateTime> listenedAt;
  final Value<String> episodeTitle;
  final Value<String> podcastTitle;
  final Value<String> imageUrl;
  final Value<String> enclosureUrl;
  final Value<int> durationMs;
  final Value<DateTime?> publishedAt;
  final Value<bool> removed;
  final Value<DateTime> updatedAt;
  final Value<String> deviceId;
  final Value<int> rowid;
  const ListeningHistoryCompanion({
    this.feedUrl = const Value.absent(),
    this.guid = const Value.absent(),
    this.listenedAt = const Value.absent(),
    this.episodeTitle = const Value.absent(),
    this.podcastTitle = const Value.absent(),
    this.imageUrl = const Value.absent(),
    this.enclosureUrl = const Value.absent(),
    this.durationMs = const Value.absent(),
    this.publishedAt = const Value.absent(),
    this.removed = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.deviceId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ListeningHistoryCompanion.insert({
    required String feedUrl,
    required String guid,
    required DateTime listenedAt,
    required String episodeTitle,
    required String podcastTitle,
    this.imageUrl = const Value.absent(),
    required String enclosureUrl,
    this.durationMs = const Value.absent(),
    this.publishedAt = const Value.absent(),
    this.removed = const Value.absent(),
    required DateTime updatedAt,
    required String deviceId,
    this.rowid = const Value.absent(),
  }) : feedUrl = Value(feedUrl),
       guid = Value(guid),
       listenedAt = Value(listenedAt),
       episodeTitle = Value(episodeTitle),
       podcastTitle = Value(podcastTitle),
       enclosureUrl = Value(enclosureUrl),
       updatedAt = Value(updatedAt),
       deviceId = Value(deviceId);
  static Insertable<ListeningHistoryRow> custom({
    Expression<String>? feedUrl,
    Expression<String>? guid,
    Expression<DateTime>? listenedAt,
    Expression<String>? episodeTitle,
    Expression<String>? podcastTitle,
    Expression<String>? imageUrl,
    Expression<String>? enclosureUrl,
    Expression<int>? durationMs,
    Expression<DateTime>? publishedAt,
    Expression<bool>? removed,
    Expression<DateTime>? updatedAt,
    Expression<String>? deviceId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (feedUrl != null) 'feed_url': feedUrl,
      if (guid != null) 'guid': guid,
      if (listenedAt != null) 'listened_at': listenedAt,
      if (episodeTitle != null) 'episode_title': episodeTitle,
      if (podcastTitle != null) 'podcast_title': podcastTitle,
      if (imageUrl != null) 'image_url': imageUrl,
      if (enclosureUrl != null) 'enclosure_url': enclosureUrl,
      if (durationMs != null) 'duration_ms': durationMs,
      if (publishedAt != null) 'published_at': publishedAt,
      if (removed != null) 'removed': removed,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (deviceId != null) 'device_id': deviceId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ListeningHistoryCompanion copyWith({
    Value<String>? feedUrl,
    Value<String>? guid,
    Value<DateTime>? listenedAt,
    Value<String>? episodeTitle,
    Value<String>? podcastTitle,
    Value<String>? imageUrl,
    Value<String>? enclosureUrl,
    Value<int>? durationMs,
    Value<DateTime?>? publishedAt,
    Value<bool>? removed,
    Value<DateTime>? updatedAt,
    Value<String>? deviceId,
    Value<int>? rowid,
  }) {
    return ListeningHistoryCompanion(
      feedUrl: feedUrl ?? this.feedUrl,
      guid: guid ?? this.guid,
      listenedAt: listenedAt ?? this.listenedAt,
      episodeTitle: episodeTitle ?? this.episodeTitle,
      podcastTitle: podcastTitle ?? this.podcastTitle,
      imageUrl: imageUrl ?? this.imageUrl,
      enclosureUrl: enclosureUrl ?? this.enclosureUrl,
      durationMs: durationMs ?? this.durationMs,
      publishedAt: publishedAt ?? this.publishedAt,
      removed: removed ?? this.removed,
      updatedAt: updatedAt ?? this.updatedAt,
      deviceId: deviceId ?? this.deviceId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (feedUrl.present) {
      map['feed_url'] = Variable<String>(feedUrl.value);
    }
    if (guid.present) {
      map['guid'] = Variable<String>(guid.value);
    }
    if (listenedAt.present) {
      map['listened_at'] = Variable<DateTime>(listenedAt.value);
    }
    if (episodeTitle.present) {
      map['episode_title'] = Variable<String>(episodeTitle.value);
    }
    if (podcastTitle.present) {
      map['podcast_title'] = Variable<String>(podcastTitle.value);
    }
    if (imageUrl.present) {
      map['image_url'] = Variable<String>(imageUrl.value);
    }
    if (enclosureUrl.present) {
      map['enclosure_url'] = Variable<String>(enclosureUrl.value);
    }
    if (durationMs.present) {
      map['duration_ms'] = Variable<int>(durationMs.value);
    }
    if (publishedAt.present) {
      map['published_at'] = Variable<DateTime>(publishedAt.value);
    }
    if (removed.present) {
      map['removed'] = Variable<bool>(removed.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (deviceId.present) {
      map['device_id'] = Variable<String>(deviceId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ListeningHistoryCompanion(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('listenedAt: $listenedAt, ')
          ..write('episodeTitle: $episodeTitle, ')
          ..write('podcastTitle: $podcastTitle, ')
          ..write('imageUrl: $imageUrl, ')
          ..write('enclosureUrl: $enclosureUrl, ')
          ..write('durationMs: $durationMs, ')
          ..write('publishedAt: $publishedAt, ')
          ..write('removed: $removed, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ListeningStatsTable extends ListeningStats
    with TableInfo<$ListeningStatsTable, ListeningStatRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ListeningStatsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _dayMeta = const VerificationMeta('day');
  @override
  late final GeneratedColumn<String> day = GeneratedColumn<String>(
    'day',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _feedUrlMeta = const VerificationMeta(
    'feedUrl',
  );
  @override
  late final GeneratedColumn<String> feedUrl = GeneratedColumn<String>(
    'feed_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deviceIdMeta = const VerificationMeta(
    'deviceId',
  );
  @override
  late final GeneratedColumn<String> deviceId = GeneratedColumn<String>(
    'device_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _listenedMsMeta = const VerificationMeta(
    'listenedMs',
  );
  @override
  late final GeneratedColumn<int> listenedMs = GeneratedColumn<int>(
    'listened_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _speedSavedMsMeta = const VerificationMeta(
    'speedSavedMs',
  );
  @override
  late final GeneratedColumn<int> speedSavedMs = GeneratedColumn<int>(
    'speed_saved_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _skipSavedMsMeta = const VerificationMeta(
    'skipSavedMs',
  );
  @override
  late final GeneratedColumn<int> skipSavedMs = GeneratedColumn<int>(
    'skip_saved_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _trimSavedMsMeta = const VerificationMeta(
    'trimSavedMs',
  );
  @override
  late final GeneratedColumn<int> trimSavedMs = GeneratedColumn<int>(
    'trim_saved_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    day,
    feedUrl,
    deviceId,
    listenedMs,
    speedSavedMs,
    skipSavedMs,
    trimSavedMs,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'listening_stats';
  @override
  VerificationContext validateIntegrity(
    Insertable<ListeningStatRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('day')) {
      context.handle(
        _dayMeta,
        day.isAcceptableOrUnknown(data['day']!, _dayMeta),
      );
    } else if (isInserting) {
      context.missing(_dayMeta);
    }
    if (data.containsKey('feed_url')) {
      context.handle(
        _feedUrlMeta,
        feedUrl.isAcceptableOrUnknown(data['feed_url']!, _feedUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_feedUrlMeta);
    }
    if (data.containsKey('device_id')) {
      context.handle(
        _deviceIdMeta,
        deviceId.isAcceptableOrUnknown(data['device_id']!, _deviceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceIdMeta);
    }
    if (data.containsKey('listened_ms')) {
      context.handle(
        _listenedMsMeta,
        listenedMs.isAcceptableOrUnknown(data['listened_ms']!, _listenedMsMeta),
      );
    }
    if (data.containsKey('speed_saved_ms')) {
      context.handle(
        _speedSavedMsMeta,
        speedSavedMs.isAcceptableOrUnknown(
          data['speed_saved_ms']!,
          _speedSavedMsMeta,
        ),
      );
    }
    if (data.containsKey('skip_saved_ms')) {
      context.handle(
        _skipSavedMsMeta,
        skipSavedMs.isAcceptableOrUnknown(
          data['skip_saved_ms']!,
          _skipSavedMsMeta,
        ),
      );
    }
    if (data.containsKey('trim_saved_ms')) {
      context.handle(
        _trimSavedMsMeta,
        trimSavedMs.isAcceptableOrUnknown(
          data['trim_saved_ms']!,
          _trimSavedMsMeta,
        ),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {day, feedUrl, deviceId};
  @override
  ListeningStatRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ListeningStatRow(
      day: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}day'],
      )!,
      feedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_url'],
      )!,
      deviceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_id'],
      )!,
      listenedMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}listened_ms'],
      )!,
      speedSavedMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}speed_saved_ms'],
      )!,
      skipSavedMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}skip_saved_ms'],
      )!,
      trimSavedMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}trim_saved_ms'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $ListeningStatsTable createAlias(String alias) {
    return $ListeningStatsTable(attachedDatabase, alias);
  }
}

class ListeningStatRow extends DataClass
    implements Insertable<ListeningStatRow> {
  final String day;
  final String feedUrl;
  final String deviceId;
  final int listenedMs;
  final int speedSavedMs;
  final int skipSavedMs;

  /// The time silence trimming saved (v13), counted like [skipSavedMs].
  final int trimSavedMs;
  final DateTime updatedAt;
  const ListeningStatRow({
    required this.day,
    required this.feedUrl,
    required this.deviceId,
    required this.listenedMs,
    required this.speedSavedMs,
    required this.skipSavedMs,
    required this.trimSavedMs,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['day'] = Variable<String>(day);
    map['feed_url'] = Variable<String>(feedUrl);
    map['device_id'] = Variable<String>(deviceId);
    map['listened_ms'] = Variable<int>(listenedMs);
    map['speed_saved_ms'] = Variable<int>(speedSavedMs);
    map['skip_saved_ms'] = Variable<int>(skipSavedMs);
    map['trim_saved_ms'] = Variable<int>(trimSavedMs);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  ListeningStatsCompanion toCompanion(bool nullToAbsent) {
    return ListeningStatsCompanion(
      day: Value(day),
      feedUrl: Value(feedUrl),
      deviceId: Value(deviceId),
      listenedMs: Value(listenedMs),
      speedSavedMs: Value(speedSavedMs),
      skipSavedMs: Value(skipSavedMs),
      trimSavedMs: Value(trimSavedMs),
      updatedAt: Value(updatedAt),
    );
  }

  factory ListeningStatRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ListeningStatRow(
      day: serializer.fromJson<String>(json['day']),
      feedUrl: serializer.fromJson<String>(json['feedUrl']),
      deviceId: serializer.fromJson<String>(json['deviceId']),
      listenedMs: serializer.fromJson<int>(json['listenedMs']),
      speedSavedMs: serializer.fromJson<int>(json['speedSavedMs']),
      skipSavedMs: serializer.fromJson<int>(json['skipSavedMs']),
      trimSavedMs: serializer.fromJson<int>(json['trimSavedMs']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'day': serializer.toJson<String>(day),
      'feedUrl': serializer.toJson<String>(feedUrl),
      'deviceId': serializer.toJson<String>(deviceId),
      'listenedMs': serializer.toJson<int>(listenedMs),
      'speedSavedMs': serializer.toJson<int>(speedSavedMs),
      'skipSavedMs': serializer.toJson<int>(skipSavedMs),
      'trimSavedMs': serializer.toJson<int>(trimSavedMs),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  ListeningStatRow copyWith({
    String? day,
    String? feedUrl,
    String? deviceId,
    int? listenedMs,
    int? speedSavedMs,
    int? skipSavedMs,
    int? trimSavedMs,
    DateTime? updatedAt,
  }) => ListeningStatRow(
    day: day ?? this.day,
    feedUrl: feedUrl ?? this.feedUrl,
    deviceId: deviceId ?? this.deviceId,
    listenedMs: listenedMs ?? this.listenedMs,
    speedSavedMs: speedSavedMs ?? this.speedSavedMs,
    skipSavedMs: skipSavedMs ?? this.skipSavedMs,
    trimSavedMs: trimSavedMs ?? this.trimSavedMs,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  ListeningStatRow copyWithCompanion(ListeningStatsCompanion data) {
    return ListeningStatRow(
      day: data.day.present ? data.day.value : this.day,
      feedUrl: data.feedUrl.present ? data.feedUrl.value : this.feedUrl,
      deviceId: data.deviceId.present ? data.deviceId.value : this.deviceId,
      listenedMs: data.listenedMs.present
          ? data.listenedMs.value
          : this.listenedMs,
      speedSavedMs: data.speedSavedMs.present
          ? data.speedSavedMs.value
          : this.speedSavedMs,
      skipSavedMs: data.skipSavedMs.present
          ? data.skipSavedMs.value
          : this.skipSavedMs,
      trimSavedMs: data.trimSavedMs.present
          ? data.trimSavedMs.value
          : this.trimSavedMs,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ListeningStatRow(')
          ..write('day: $day, ')
          ..write('feedUrl: $feedUrl, ')
          ..write('deviceId: $deviceId, ')
          ..write('listenedMs: $listenedMs, ')
          ..write('speedSavedMs: $speedSavedMs, ')
          ..write('skipSavedMs: $skipSavedMs, ')
          ..write('trimSavedMs: $trimSavedMs, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    day,
    feedUrl,
    deviceId,
    listenedMs,
    speedSavedMs,
    skipSavedMs,
    trimSavedMs,
    updatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ListeningStatRow &&
          other.day == this.day &&
          other.feedUrl == this.feedUrl &&
          other.deviceId == this.deviceId &&
          other.listenedMs == this.listenedMs &&
          other.speedSavedMs == this.speedSavedMs &&
          other.skipSavedMs == this.skipSavedMs &&
          other.trimSavedMs == this.trimSavedMs &&
          other.updatedAt == this.updatedAt);
}

class ListeningStatsCompanion extends UpdateCompanion<ListeningStatRow> {
  final Value<String> day;
  final Value<String> feedUrl;
  final Value<String> deviceId;
  final Value<int> listenedMs;
  final Value<int> speedSavedMs;
  final Value<int> skipSavedMs;
  final Value<int> trimSavedMs;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const ListeningStatsCompanion({
    this.day = const Value.absent(),
    this.feedUrl = const Value.absent(),
    this.deviceId = const Value.absent(),
    this.listenedMs = const Value.absent(),
    this.speedSavedMs = const Value.absent(),
    this.skipSavedMs = const Value.absent(),
    this.trimSavedMs = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ListeningStatsCompanion.insert({
    required String day,
    required String feedUrl,
    required String deviceId,
    this.listenedMs = const Value.absent(),
    this.speedSavedMs = const Value.absent(),
    this.skipSavedMs = const Value.absent(),
    this.trimSavedMs = const Value.absent(),
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  }) : day = Value(day),
       feedUrl = Value(feedUrl),
       deviceId = Value(deviceId),
       updatedAt = Value(updatedAt);
  static Insertable<ListeningStatRow> custom({
    Expression<String>? day,
    Expression<String>? feedUrl,
    Expression<String>? deviceId,
    Expression<int>? listenedMs,
    Expression<int>? speedSavedMs,
    Expression<int>? skipSavedMs,
    Expression<int>? trimSavedMs,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (day != null) 'day': day,
      if (feedUrl != null) 'feed_url': feedUrl,
      if (deviceId != null) 'device_id': deviceId,
      if (listenedMs != null) 'listened_ms': listenedMs,
      if (speedSavedMs != null) 'speed_saved_ms': speedSavedMs,
      if (skipSavedMs != null) 'skip_saved_ms': skipSavedMs,
      if (trimSavedMs != null) 'trim_saved_ms': trimSavedMs,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ListeningStatsCompanion copyWith({
    Value<String>? day,
    Value<String>? feedUrl,
    Value<String>? deviceId,
    Value<int>? listenedMs,
    Value<int>? speedSavedMs,
    Value<int>? skipSavedMs,
    Value<int>? trimSavedMs,
    Value<DateTime>? updatedAt,
    Value<int>? rowid,
  }) {
    return ListeningStatsCompanion(
      day: day ?? this.day,
      feedUrl: feedUrl ?? this.feedUrl,
      deviceId: deviceId ?? this.deviceId,
      listenedMs: listenedMs ?? this.listenedMs,
      speedSavedMs: speedSavedMs ?? this.speedSavedMs,
      skipSavedMs: skipSavedMs ?? this.skipSavedMs,
      trimSavedMs: trimSavedMs ?? this.trimSavedMs,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (day.present) {
      map['day'] = Variable<String>(day.value);
    }
    if (feedUrl.present) {
      map['feed_url'] = Variable<String>(feedUrl.value);
    }
    if (deviceId.present) {
      map['device_id'] = Variable<String>(deviceId.value);
    }
    if (listenedMs.present) {
      map['listened_ms'] = Variable<int>(listenedMs.value);
    }
    if (speedSavedMs.present) {
      map['speed_saved_ms'] = Variable<int>(speedSavedMs.value);
    }
    if (skipSavedMs.present) {
      map['skip_saved_ms'] = Variable<int>(skipSavedMs.value);
    }
    if (trimSavedMs.present) {
      map['trim_saved_ms'] = Variable<int>(trimSavedMs.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ListeningStatsCompanion(')
          ..write('day: $day, ')
          ..write('feedUrl: $feedUrl, ')
          ..write('deviceId: $deviceId, ')
          ..write('listenedMs: $listenedMs, ')
          ..write('speedSavedMs: $speedSavedMs, ')
          ..write('skipSavedMs: $skipSavedMs, ')
          ..write('trimSavedMs: $trimSavedMs, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $EpisodeArchiveTable extends EpisodeArchive
    with TableInfo<$EpisodeArchiveTable, EpisodeArchiveRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $EpisodeArchiveTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _feedUrlMeta = const VerificationMeta(
    'feedUrl',
  );
  @override
  late final GeneratedColumn<String> feedUrl = GeneratedColumn<String>(
    'feed_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _guidMeta = const VerificationMeta('guid');
  @override
  late final GeneratedColumn<String> guid = GeneratedColumn<String>(
    'guid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _archivedMeta = const VerificationMeta(
    'archived',
  );
  @override
  late final GeneratedColumn<bool> archived = GeneratedColumn<bool>(
    'archived',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("archived" IN (0, 1))',
    ),
    defaultValue: const Constant(true),
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deviceIdMeta = const VerificationMeta(
    'deviceId',
  );
  @override
  late final GeneratedColumn<String> deviceId = GeneratedColumn<String>(
    'device_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    feedUrl,
    guid,
    archived,
    updatedAt,
    deviceId,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'episode_archive';
  @override
  VerificationContext validateIntegrity(
    Insertable<EpisodeArchiveRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('feed_url')) {
      context.handle(
        _feedUrlMeta,
        feedUrl.isAcceptableOrUnknown(data['feed_url']!, _feedUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_feedUrlMeta);
    }
    if (data.containsKey('guid')) {
      context.handle(
        _guidMeta,
        guid.isAcceptableOrUnknown(data['guid']!, _guidMeta),
      );
    } else if (isInserting) {
      context.missing(_guidMeta);
    }
    if (data.containsKey('archived')) {
      context.handle(
        _archivedMeta,
        archived.isAcceptableOrUnknown(data['archived']!, _archivedMeta),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('device_id')) {
      context.handle(
        _deviceIdMeta,
        deviceId.isAcceptableOrUnknown(data['device_id']!, _deviceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {feedUrl, guid};
  @override
  EpisodeArchiveRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return EpisodeArchiveRow(
      feedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_url'],
      )!,
      guid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}guid'],
      )!,
      archived: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}archived'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      deviceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_id'],
      )!,
    );
  }

  @override
  $EpisodeArchiveTable createAlias(String alias) {
    return $EpisodeArchiveTable(attachedDatabase, alias);
  }
}

class EpisodeArchiveRow extends DataClass
    implements Insertable<EpisodeArchiveRow> {
  final String feedUrl;
  final String guid;
  final bool archived;
  final DateTime updatedAt;
  final String deviceId;
  const EpisodeArchiveRow({
    required this.feedUrl,
    required this.guid,
    required this.archived,
    required this.updatedAt,
    required this.deviceId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['feed_url'] = Variable<String>(feedUrl);
    map['guid'] = Variable<String>(guid);
    map['archived'] = Variable<bool>(archived);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    map['device_id'] = Variable<String>(deviceId);
    return map;
  }

  EpisodeArchiveCompanion toCompanion(bool nullToAbsent) {
    return EpisodeArchiveCompanion(
      feedUrl: Value(feedUrl),
      guid: Value(guid),
      archived: Value(archived),
      updatedAt: Value(updatedAt),
      deviceId: Value(deviceId),
    );
  }

  factory EpisodeArchiveRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return EpisodeArchiveRow(
      feedUrl: serializer.fromJson<String>(json['feedUrl']),
      guid: serializer.fromJson<String>(json['guid']),
      archived: serializer.fromJson<bool>(json['archived']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      deviceId: serializer.fromJson<String>(json['deviceId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'feedUrl': serializer.toJson<String>(feedUrl),
      'guid': serializer.toJson<String>(guid),
      'archived': serializer.toJson<bool>(archived),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'deviceId': serializer.toJson<String>(deviceId),
    };
  }

  EpisodeArchiveRow copyWith({
    String? feedUrl,
    String? guid,
    bool? archived,
    DateTime? updatedAt,
    String? deviceId,
  }) => EpisodeArchiveRow(
    feedUrl: feedUrl ?? this.feedUrl,
    guid: guid ?? this.guid,
    archived: archived ?? this.archived,
    updatedAt: updatedAt ?? this.updatedAt,
    deviceId: deviceId ?? this.deviceId,
  );
  EpisodeArchiveRow copyWithCompanion(EpisodeArchiveCompanion data) {
    return EpisodeArchiveRow(
      feedUrl: data.feedUrl.present ? data.feedUrl.value : this.feedUrl,
      guid: data.guid.present ? data.guid.value : this.guid,
      archived: data.archived.present ? data.archived.value : this.archived,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      deviceId: data.deviceId.present ? data.deviceId.value : this.deviceId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('EpisodeArchiveRow(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('archived: $archived, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(feedUrl, guid, archived, updatedAt, deviceId);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is EpisodeArchiveRow &&
          other.feedUrl == this.feedUrl &&
          other.guid == this.guid &&
          other.archived == this.archived &&
          other.updatedAt == this.updatedAt &&
          other.deviceId == this.deviceId);
}

class EpisodeArchiveCompanion extends UpdateCompanion<EpisodeArchiveRow> {
  final Value<String> feedUrl;
  final Value<String> guid;
  final Value<bool> archived;
  final Value<DateTime> updatedAt;
  final Value<String> deviceId;
  final Value<int> rowid;
  const EpisodeArchiveCompanion({
    this.feedUrl = const Value.absent(),
    this.guid = const Value.absent(),
    this.archived = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.deviceId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  EpisodeArchiveCompanion.insert({
    required String feedUrl,
    required String guid,
    this.archived = const Value.absent(),
    required DateTime updatedAt,
    required String deviceId,
    this.rowid = const Value.absent(),
  }) : feedUrl = Value(feedUrl),
       guid = Value(guid),
       updatedAt = Value(updatedAt),
       deviceId = Value(deviceId);
  static Insertable<EpisodeArchiveRow> custom({
    Expression<String>? feedUrl,
    Expression<String>? guid,
    Expression<bool>? archived,
    Expression<DateTime>? updatedAt,
    Expression<String>? deviceId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (feedUrl != null) 'feed_url': feedUrl,
      if (guid != null) 'guid': guid,
      if (archived != null) 'archived': archived,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (deviceId != null) 'device_id': deviceId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  EpisodeArchiveCompanion copyWith({
    Value<String>? feedUrl,
    Value<String>? guid,
    Value<bool>? archived,
    Value<DateTime>? updatedAt,
    Value<String>? deviceId,
    Value<int>? rowid,
  }) {
    return EpisodeArchiveCompanion(
      feedUrl: feedUrl ?? this.feedUrl,
      guid: guid ?? this.guid,
      archived: archived ?? this.archived,
      updatedAt: updatedAt ?? this.updatedAt,
      deviceId: deviceId ?? this.deviceId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (feedUrl.present) {
      map['feed_url'] = Variable<String>(feedUrl.value);
    }
    if (guid.present) {
      map['guid'] = Variable<String>(guid.value);
    }
    if (archived.present) {
      map['archived'] = Variable<bool>(archived.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (deviceId.present) {
      map['device_id'] = Variable<String>(deviceId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('EpisodeArchiveCompanion(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('archived: $archived, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SmartListsTable extends SmartLists
    with TableInfo<$SmartListsTable, SmartListRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SmartListsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _colourMeta = const VerificationMeta('colour');
  @override
  late final GeneratedColumn<String> colour = GeneratedColumn<String>(
    'colour',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _definitionJsonMeta = const VerificationMeta(
    'definitionJson',
  );
  @override
  late final GeneratedColumn<String> definitionJson = GeneratedColumn<String>(
    'definition_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _removedMeta = const VerificationMeta(
    'removed',
  );
  @override
  late final GeneratedColumn<bool> removed = GeneratedColumn<bool>(
    'removed',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("removed" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deviceIdMeta = const VerificationMeta(
    'deviceId',
  );
  @override
  late final GeneratedColumn<String> deviceId = GeneratedColumn<String>(
    'device_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    name,
    colour,
    definitionJson,
    removed,
    updatedAt,
    deviceId,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'smart_lists';
  @override
  VerificationContext validateIntegrity(
    Insertable<SmartListRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('colour')) {
      context.handle(
        _colourMeta,
        colour.isAcceptableOrUnknown(data['colour']!, _colourMeta),
      );
    } else if (isInserting) {
      context.missing(_colourMeta);
    }
    if (data.containsKey('definition_json')) {
      context.handle(
        _definitionJsonMeta,
        definitionJson.isAcceptableOrUnknown(
          data['definition_json']!,
          _definitionJsonMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_definitionJsonMeta);
    }
    if (data.containsKey('removed')) {
      context.handle(
        _removedMeta,
        removed.isAcceptableOrUnknown(data['removed']!, _removedMeta),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('device_id')) {
      context.handle(
        _deviceIdMeta,
        deviceId.isAcceptableOrUnknown(data['device_id']!, _deviceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  SmartListRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SmartListRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      colour: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}colour'],
      )!,
      definitionJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}definition_json'],
      )!,
      removed: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}removed'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      deviceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_id'],
      )!,
    );
  }

  @override
  $SmartListsTable createAlias(String alias) {
    return $SmartListsTable(attachedDatabase, alias);
  }
}

class SmartListRow extends DataClass implements Insertable<SmartListRow> {
  final String id;
  final String name;

  /// A colour token (`SmartListColour.name`).
  final String colour;
  final String definitionJson;
  final bool removed;
  final DateTime updatedAt;
  final String deviceId;
  const SmartListRow({
    required this.id,
    required this.name,
    required this.colour,
    required this.definitionJson,
    required this.removed,
    required this.updatedAt,
    required this.deviceId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    map['colour'] = Variable<String>(colour);
    map['definition_json'] = Variable<String>(definitionJson);
    map['removed'] = Variable<bool>(removed);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    map['device_id'] = Variable<String>(deviceId);
    return map;
  }

  SmartListsCompanion toCompanion(bool nullToAbsent) {
    return SmartListsCompanion(
      id: Value(id),
      name: Value(name),
      colour: Value(colour),
      definitionJson: Value(definitionJson),
      removed: Value(removed),
      updatedAt: Value(updatedAt),
      deviceId: Value(deviceId),
    );
  }

  factory SmartListRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SmartListRow(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      colour: serializer.fromJson<String>(json['colour']),
      definitionJson: serializer.fromJson<String>(json['definitionJson']),
      removed: serializer.fromJson<bool>(json['removed']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      deviceId: serializer.fromJson<String>(json['deviceId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'colour': serializer.toJson<String>(colour),
      'definitionJson': serializer.toJson<String>(definitionJson),
      'removed': serializer.toJson<bool>(removed),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'deviceId': serializer.toJson<String>(deviceId),
    };
  }

  SmartListRow copyWith({
    String? id,
    String? name,
    String? colour,
    String? definitionJson,
    bool? removed,
    DateTime? updatedAt,
    String? deviceId,
  }) => SmartListRow(
    id: id ?? this.id,
    name: name ?? this.name,
    colour: colour ?? this.colour,
    definitionJson: definitionJson ?? this.definitionJson,
    removed: removed ?? this.removed,
    updatedAt: updatedAt ?? this.updatedAt,
    deviceId: deviceId ?? this.deviceId,
  );
  SmartListRow copyWithCompanion(SmartListsCompanion data) {
    return SmartListRow(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      colour: data.colour.present ? data.colour.value : this.colour,
      definitionJson: data.definitionJson.present
          ? data.definitionJson.value
          : this.definitionJson,
      removed: data.removed.present ? data.removed.value : this.removed,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      deviceId: data.deviceId.present ? data.deviceId.value : this.deviceId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SmartListRow(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('colour: $colour, ')
          ..write('definitionJson: $definitionJson, ')
          ..write('removed: $removed, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    colour,
    definitionJson,
    removed,
    updatedAt,
    deviceId,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SmartListRow &&
          other.id == this.id &&
          other.name == this.name &&
          other.colour == this.colour &&
          other.definitionJson == this.definitionJson &&
          other.removed == this.removed &&
          other.updatedAt == this.updatedAt &&
          other.deviceId == this.deviceId);
}

class SmartListsCompanion extends UpdateCompanion<SmartListRow> {
  final Value<String> id;
  final Value<String> name;
  final Value<String> colour;
  final Value<String> definitionJson;
  final Value<bool> removed;
  final Value<DateTime> updatedAt;
  final Value<String> deviceId;
  final Value<int> rowid;
  const SmartListsCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.colour = const Value.absent(),
    this.definitionJson = const Value.absent(),
    this.removed = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.deviceId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SmartListsCompanion.insert({
    required String id,
    required String name,
    required String colour,
    required String definitionJson,
    this.removed = const Value.absent(),
    required DateTime updatedAt,
    required String deviceId,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       name = Value(name),
       colour = Value(colour),
       definitionJson = Value(definitionJson),
       updatedAt = Value(updatedAt),
       deviceId = Value(deviceId);
  static Insertable<SmartListRow> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? colour,
    Expression<String>? definitionJson,
    Expression<bool>? removed,
    Expression<DateTime>? updatedAt,
    Expression<String>? deviceId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (colour != null) 'colour': colour,
      if (definitionJson != null) 'definition_json': definitionJson,
      if (removed != null) 'removed': removed,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (deviceId != null) 'device_id': deviceId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SmartListsCompanion copyWith({
    Value<String>? id,
    Value<String>? name,
    Value<String>? colour,
    Value<String>? definitionJson,
    Value<bool>? removed,
    Value<DateTime>? updatedAt,
    Value<String>? deviceId,
    Value<int>? rowid,
  }) {
    return SmartListsCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      colour: colour ?? this.colour,
      definitionJson: definitionJson ?? this.definitionJson,
      removed: removed ?? this.removed,
      updatedAt: updatedAt ?? this.updatedAt,
      deviceId: deviceId ?? this.deviceId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (colour.present) {
      map['colour'] = Variable<String>(colour.value);
    }
    if (definitionJson.present) {
      map['definition_json'] = Variable<String>(definitionJson.value);
    }
    if (removed.present) {
      map['removed'] = Variable<bool>(removed.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (deviceId.present) {
      map['device_id'] = Variable<String>(deviceId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SmartListsCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('colour: $colour, ')
          ..write('definitionJson: $definitionJson, ')
          ..write('removed: $removed, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $BookmarksTable extends Bookmarks
    with TableInfo<$BookmarksTable, BookmarkRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $BookmarksTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _feedUrlMeta = const VerificationMeta(
    'feedUrl',
  );
  @override
  late final GeneratedColumn<String> feedUrl = GeneratedColumn<String>(
    'feed_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _guidMeta = const VerificationMeta('guid');
  @override
  late final GeneratedColumn<String> guid = GeneratedColumn<String>(
    'guid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _positionMsMeta = const VerificationMeta(
    'positionMs',
  );
  @override
  late final GeneratedColumn<int> positionMs = GeneratedColumn<int>(
    'position_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _noteMeta = const VerificationMeta('note');
  @override
  late final GeneratedColumn<String> note = GeneratedColumn<String>(
    'note',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _removedMeta = const VerificationMeta(
    'removed',
  );
  @override
  late final GeneratedColumn<bool> removed = GeneratedColumn<bool>(
    'removed',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("removed" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deviceIdMeta = const VerificationMeta(
    'deviceId',
  );
  @override
  late final GeneratedColumn<String> deviceId = GeneratedColumn<String>(
    'device_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    feedUrl,
    guid,
    positionMs,
    note,
    createdAt,
    removed,
    updatedAt,
    deviceId,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'bookmarks';
  @override
  VerificationContext validateIntegrity(
    Insertable<BookmarkRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('feed_url')) {
      context.handle(
        _feedUrlMeta,
        feedUrl.isAcceptableOrUnknown(data['feed_url']!, _feedUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_feedUrlMeta);
    }
    if (data.containsKey('guid')) {
      context.handle(
        _guidMeta,
        guid.isAcceptableOrUnknown(data['guid']!, _guidMeta),
      );
    } else if (isInserting) {
      context.missing(_guidMeta);
    }
    if (data.containsKey('position_ms')) {
      context.handle(
        _positionMsMeta,
        positionMs.isAcceptableOrUnknown(data['position_ms']!, _positionMsMeta),
      );
    } else if (isInserting) {
      context.missing(_positionMsMeta);
    }
    if (data.containsKey('note')) {
      context.handle(
        _noteMeta,
        note.isAcceptableOrUnknown(data['note']!, _noteMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('removed')) {
      context.handle(
        _removedMeta,
        removed.isAcceptableOrUnknown(data['removed']!, _removedMeta),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('device_id')) {
      context.handle(
        _deviceIdMeta,
        deviceId.isAcceptableOrUnknown(data['device_id']!, _deviceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  BookmarkRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return BookmarkRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      feedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_url'],
      )!,
      guid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}guid'],
      )!,
      positionMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position_ms'],
      )!,
      note: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}note'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
      removed: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}removed'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      deviceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_id'],
      )!,
    );
  }

  @override
  $BookmarksTable createAlias(String alias) {
    return $BookmarksTable(attachedDatabase, alias);
  }
}

class BookmarkRow extends DataClass implements Insertable<BookmarkRow> {
  final String id;
  final String feedUrl;
  final String guid;
  final int positionMs;
  final String note;
  final DateTime createdAt;
  final bool removed;
  final DateTime updatedAt;
  final String deviceId;
  const BookmarkRow({
    required this.id,
    required this.feedUrl,
    required this.guid,
    required this.positionMs,
    required this.note,
    required this.createdAt,
    required this.removed,
    required this.updatedAt,
    required this.deviceId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['feed_url'] = Variable<String>(feedUrl);
    map['guid'] = Variable<String>(guid);
    map['position_ms'] = Variable<int>(positionMs);
    map['note'] = Variable<String>(note);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['removed'] = Variable<bool>(removed);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    map['device_id'] = Variable<String>(deviceId);
    return map;
  }

  BookmarksCompanion toCompanion(bool nullToAbsent) {
    return BookmarksCompanion(
      id: Value(id),
      feedUrl: Value(feedUrl),
      guid: Value(guid),
      positionMs: Value(positionMs),
      note: Value(note),
      createdAt: Value(createdAt),
      removed: Value(removed),
      updatedAt: Value(updatedAt),
      deviceId: Value(deviceId),
    );
  }

  factory BookmarkRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return BookmarkRow(
      id: serializer.fromJson<String>(json['id']),
      feedUrl: serializer.fromJson<String>(json['feedUrl']),
      guid: serializer.fromJson<String>(json['guid']),
      positionMs: serializer.fromJson<int>(json['positionMs']),
      note: serializer.fromJson<String>(json['note']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      removed: serializer.fromJson<bool>(json['removed']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      deviceId: serializer.fromJson<String>(json['deviceId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'feedUrl': serializer.toJson<String>(feedUrl),
      'guid': serializer.toJson<String>(guid),
      'positionMs': serializer.toJson<int>(positionMs),
      'note': serializer.toJson<String>(note),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'removed': serializer.toJson<bool>(removed),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'deviceId': serializer.toJson<String>(deviceId),
    };
  }

  BookmarkRow copyWith({
    String? id,
    String? feedUrl,
    String? guid,
    int? positionMs,
    String? note,
    DateTime? createdAt,
    bool? removed,
    DateTime? updatedAt,
    String? deviceId,
  }) => BookmarkRow(
    id: id ?? this.id,
    feedUrl: feedUrl ?? this.feedUrl,
    guid: guid ?? this.guid,
    positionMs: positionMs ?? this.positionMs,
    note: note ?? this.note,
    createdAt: createdAt ?? this.createdAt,
    removed: removed ?? this.removed,
    updatedAt: updatedAt ?? this.updatedAt,
    deviceId: deviceId ?? this.deviceId,
  );
  BookmarkRow copyWithCompanion(BookmarksCompanion data) {
    return BookmarkRow(
      id: data.id.present ? data.id.value : this.id,
      feedUrl: data.feedUrl.present ? data.feedUrl.value : this.feedUrl,
      guid: data.guid.present ? data.guid.value : this.guid,
      positionMs: data.positionMs.present
          ? data.positionMs.value
          : this.positionMs,
      note: data.note.present ? data.note.value : this.note,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      removed: data.removed.present ? data.removed.value : this.removed,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      deviceId: data.deviceId.present ? data.deviceId.value : this.deviceId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('BookmarkRow(')
          ..write('id: $id, ')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('positionMs: $positionMs, ')
          ..write('note: $note, ')
          ..write('createdAt: $createdAt, ')
          ..write('removed: $removed, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    feedUrl,
    guid,
    positionMs,
    note,
    createdAt,
    removed,
    updatedAt,
    deviceId,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is BookmarkRow &&
          other.id == this.id &&
          other.feedUrl == this.feedUrl &&
          other.guid == this.guid &&
          other.positionMs == this.positionMs &&
          other.note == this.note &&
          other.createdAt == this.createdAt &&
          other.removed == this.removed &&
          other.updatedAt == this.updatedAt &&
          other.deviceId == this.deviceId);
}

class BookmarksCompanion extends UpdateCompanion<BookmarkRow> {
  final Value<String> id;
  final Value<String> feedUrl;
  final Value<String> guid;
  final Value<int> positionMs;
  final Value<String> note;
  final Value<DateTime> createdAt;
  final Value<bool> removed;
  final Value<DateTime> updatedAt;
  final Value<String> deviceId;
  final Value<int> rowid;
  const BookmarksCompanion({
    this.id = const Value.absent(),
    this.feedUrl = const Value.absent(),
    this.guid = const Value.absent(),
    this.positionMs = const Value.absent(),
    this.note = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.removed = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.deviceId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  BookmarksCompanion.insert({
    required String id,
    required String feedUrl,
    required String guid,
    required int positionMs,
    this.note = const Value.absent(),
    required DateTime createdAt,
    this.removed = const Value.absent(),
    required DateTime updatedAt,
    required String deviceId,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       feedUrl = Value(feedUrl),
       guid = Value(guid),
       positionMs = Value(positionMs),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt),
       deviceId = Value(deviceId);
  static Insertable<BookmarkRow> custom({
    Expression<String>? id,
    Expression<String>? feedUrl,
    Expression<String>? guid,
    Expression<int>? positionMs,
    Expression<String>? note,
    Expression<DateTime>? createdAt,
    Expression<bool>? removed,
    Expression<DateTime>? updatedAt,
    Expression<String>? deviceId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (feedUrl != null) 'feed_url': feedUrl,
      if (guid != null) 'guid': guid,
      if (positionMs != null) 'position_ms': positionMs,
      if (note != null) 'note': note,
      if (createdAt != null) 'created_at': createdAt,
      if (removed != null) 'removed': removed,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (deviceId != null) 'device_id': deviceId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  BookmarksCompanion copyWith({
    Value<String>? id,
    Value<String>? feedUrl,
    Value<String>? guid,
    Value<int>? positionMs,
    Value<String>? note,
    Value<DateTime>? createdAt,
    Value<bool>? removed,
    Value<DateTime>? updatedAt,
    Value<String>? deviceId,
    Value<int>? rowid,
  }) {
    return BookmarksCompanion(
      id: id ?? this.id,
      feedUrl: feedUrl ?? this.feedUrl,
      guid: guid ?? this.guid,
      positionMs: positionMs ?? this.positionMs,
      note: note ?? this.note,
      createdAt: createdAt ?? this.createdAt,
      removed: removed ?? this.removed,
      updatedAt: updatedAt ?? this.updatedAt,
      deviceId: deviceId ?? this.deviceId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (feedUrl.present) {
      map['feed_url'] = Variable<String>(feedUrl.value);
    }
    if (guid.present) {
      map['guid'] = Variable<String>(guid.value);
    }
    if (positionMs.present) {
      map['position_ms'] = Variable<int>(positionMs.value);
    }
    if (note.present) {
      map['note'] = Variable<String>(note.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (removed.present) {
      map['removed'] = Variable<bool>(removed.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (deviceId.present) {
      map['device_id'] = Variable<String>(deviceId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('BookmarksCompanion(')
          ..write('id: $id, ')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('positionMs: $positionMs, ')
          ..write('note: $note, ')
          ..write('createdAt: $createdAt, ')
          ..write('removed: $removed, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $FoldersTable extends Folders with TableInfo<$FoldersTable, FolderRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $FoldersTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _colourMeta = const VerificationMeta('colour');
  @override
  late final GeneratedColumn<String> colour = GeneratedColumn<String>(
    'colour',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _iconMeta = const VerificationMeta('icon');
  @override
  late final GeneratedColumn<String> icon = GeneratedColumn<String>(
    'icon',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _positionMeta = const VerificationMeta(
    'position',
  );
  @override
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _removedMeta = const VerificationMeta(
    'removed',
  );
  @override
  late final GeneratedColumn<bool> removed = GeneratedColumn<bool>(
    'removed',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("removed" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deviceIdMeta = const VerificationMeta(
    'deviceId',
  );
  @override
  late final GeneratedColumn<String> deviceId = GeneratedColumn<String>(
    'device_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    name,
    colour,
    icon,
    position,
    removed,
    updatedAt,
    deviceId,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'folders';
  @override
  VerificationContext validateIntegrity(
    Insertable<FolderRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('colour')) {
      context.handle(
        _colourMeta,
        colour.isAcceptableOrUnknown(data['colour']!, _colourMeta),
      );
    } else if (isInserting) {
      context.missing(_colourMeta);
    }
    if (data.containsKey('icon')) {
      context.handle(
        _iconMeta,
        icon.isAcceptableOrUnknown(data['icon']!, _iconMeta),
      );
    } else if (isInserting) {
      context.missing(_iconMeta);
    }
    if (data.containsKey('position')) {
      context.handle(
        _positionMeta,
        position.isAcceptableOrUnknown(data['position']!, _positionMeta),
      );
    } else if (isInserting) {
      context.missing(_positionMeta);
    }
    if (data.containsKey('removed')) {
      context.handle(
        _removedMeta,
        removed.isAcceptableOrUnknown(data['removed']!, _removedMeta),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('device_id')) {
      context.handle(
        _deviceIdMeta,
        deviceId.isAcceptableOrUnknown(data['device_id']!, _deviceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  FolderRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return FolderRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      colour: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}colour'],
      )!,
      icon: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}icon'],
      )!,
      position: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position'],
      )!,
      removed: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}removed'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      deviceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_id'],
      )!,
    );
  }

  @override
  $FoldersTable createAlias(String alias) {
    return $FoldersTable(attachedDatabase, alias);
  }
}

class FolderRow extends DataClass implements Insertable<FolderRow> {
  final String id;
  final String name;
  final String colour;
  final String icon;
  final int position;
  final bool removed;
  final DateTime updatedAt;
  final String deviceId;
  const FolderRow({
    required this.id,
    required this.name,
    required this.colour,
    required this.icon,
    required this.position,
    required this.removed,
    required this.updatedAt,
    required this.deviceId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    map['colour'] = Variable<String>(colour);
    map['icon'] = Variable<String>(icon);
    map['position'] = Variable<int>(position);
    map['removed'] = Variable<bool>(removed);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    map['device_id'] = Variable<String>(deviceId);
    return map;
  }

  FoldersCompanion toCompanion(bool nullToAbsent) {
    return FoldersCompanion(
      id: Value(id),
      name: Value(name),
      colour: Value(colour),
      icon: Value(icon),
      position: Value(position),
      removed: Value(removed),
      updatedAt: Value(updatedAt),
      deviceId: Value(deviceId),
    );
  }

  factory FolderRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return FolderRow(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      colour: serializer.fromJson<String>(json['colour']),
      icon: serializer.fromJson<String>(json['icon']),
      position: serializer.fromJson<int>(json['position']),
      removed: serializer.fromJson<bool>(json['removed']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      deviceId: serializer.fromJson<String>(json['deviceId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'colour': serializer.toJson<String>(colour),
      'icon': serializer.toJson<String>(icon),
      'position': serializer.toJson<int>(position),
      'removed': serializer.toJson<bool>(removed),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'deviceId': serializer.toJson<String>(deviceId),
    };
  }

  FolderRow copyWith({
    String? id,
    String? name,
    String? colour,
    String? icon,
    int? position,
    bool? removed,
    DateTime? updatedAt,
    String? deviceId,
  }) => FolderRow(
    id: id ?? this.id,
    name: name ?? this.name,
    colour: colour ?? this.colour,
    icon: icon ?? this.icon,
    position: position ?? this.position,
    removed: removed ?? this.removed,
    updatedAt: updatedAt ?? this.updatedAt,
    deviceId: deviceId ?? this.deviceId,
  );
  FolderRow copyWithCompanion(FoldersCompanion data) {
    return FolderRow(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      colour: data.colour.present ? data.colour.value : this.colour,
      icon: data.icon.present ? data.icon.value : this.icon,
      position: data.position.present ? data.position.value : this.position,
      removed: data.removed.present ? data.removed.value : this.removed,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      deviceId: data.deviceId.present ? data.deviceId.value : this.deviceId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('FolderRow(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('colour: $colour, ')
          ..write('icon: $icon, ')
          ..write('position: $position, ')
          ..write('removed: $removed, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    colour,
    icon,
    position,
    removed,
    updatedAt,
    deviceId,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is FolderRow &&
          other.id == this.id &&
          other.name == this.name &&
          other.colour == this.colour &&
          other.icon == this.icon &&
          other.position == this.position &&
          other.removed == this.removed &&
          other.updatedAt == this.updatedAt &&
          other.deviceId == this.deviceId);
}

class FoldersCompanion extends UpdateCompanion<FolderRow> {
  final Value<String> id;
  final Value<String> name;
  final Value<String> colour;
  final Value<String> icon;
  final Value<int> position;
  final Value<bool> removed;
  final Value<DateTime> updatedAt;
  final Value<String> deviceId;
  final Value<int> rowid;
  const FoldersCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.colour = const Value.absent(),
    this.icon = const Value.absent(),
    this.position = const Value.absent(),
    this.removed = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.deviceId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  FoldersCompanion.insert({
    required String id,
    required String name,
    required String colour,
    required String icon,
    required int position,
    this.removed = const Value.absent(),
    required DateTime updatedAt,
    required String deviceId,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       name = Value(name),
       colour = Value(colour),
       icon = Value(icon),
       position = Value(position),
       updatedAt = Value(updatedAt),
       deviceId = Value(deviceId);
  static Insertable<FolderRow> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? colour,
    Expression<String>? icon,
    Expression<int>? position,
    Expression<bool>? removed,
    Expression<DateTime>? updatedAt,
    Expression<String>? deviceId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (colour != null) 'colour': colour,
      if (icon != null) 'icon': icon,
      if (position != null) 'position': position,
      if (removed != null) 'removed': removed,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (deviceId != null) 'device_id': deviceId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  FoldersCompanion copyWith({
    Value<String>? id,
    Value<String>? name,
    Value<String>? colour,
    Value<String>? icon,
    Value<int>? position,
    Value<bool>? removed,
    Value<DateTime>? updatedAt,
    Value<String>? deviceId,
    Value<int>? rowid,
  }) {
    return FoldersCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      colour: colour ?? this.colour,
      icon: icon ?? this.icon,
      position: position ?? this.position,
      removed: removed ?? this.removed,
      updatedAt: updatedAt ?? this.updatedAt,
      deviceId: deviceId ?? this.deviceId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (colour.present) {
      map['colour'] = Variable<String>(colour.value);
    }
    if (icon.present) {
      map['icon'] = Variable<String>(icon.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (removed.present) {
      map['removed'] = Variable<bool>(removed.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (deviceId.present) {
      map['device_id'] = Variable<String>(deviceId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('FoldersCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('colour: $colour, ')
          ..write('icon: $icon, ')
          ..write('position: $position, ')
          ..write('removed: $removed, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $PodcastFoldersTable extends PodcastFolders
    with TableInfo<$PodcastFoldersTable, PodcastFolderRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PodcastFoldersTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _feedUrlMeta = const VerificationMeta(
    'feedUrl',
  );
  @override
  late final GeneratedColumn<String> feedUrl = GeneratedColumn<String>(
    'feed_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _folderIdMeta = const VerificationMeta(
    'folderId',
  );
  @override
  late final GeneratedColumn<String> folderId = GeneratedColumn<String>(
    'folder_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deviceIdMeta = const VerificationMeta(
    'deviceId',
  );
  @override
  late final GeneratedColumn<String> deviceId = GeneratedColumn<String>(
    'device_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    feedUrl,
    folderId,
    updatedAt,
    deviceId,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'podcast_folders';
  @override
  VerificationContext validateIntegrity(
    Insertable<PodcastFolderRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('feed_url')) {
      context.handle(
        _feedUrlMeta,
        feedUrl.isAcceptableOrUnknown(data['feed_url']!, _feedUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_feedUrlMeta);
    }
    if (data.containsKey('folder_id')) {
      context.handle(
        _folderIdMeta,
        folderId.isAcceptableOrUnknown(data['folder_id']!, _folderIdMeta),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('device_id')) {
      context.handle(
        _deviceIdMeta,
        deviceId.isAcceptableOrUnknown(data['device_id']!, _deviceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {feedUrl};
  @override
  PodcastFolderRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PodcastFolderRow(
      feedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_url'],
      )!,
      folderId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}folder_id'],
      ),
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      deviceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_id'],
      )!,
    );
  }

  @override
  $PodcastFoldersTable createAlias(String alias) {
    return $PodcastFoldersTable(attachedDatabase, alias);
  }
}

class PodcastFolderRow extends DataClass
    implements Insertable<PodcastFolderRow> {
  final String feedUrl;
  final String? folderId;
  final DateTime updatedAt;
  final String deviceId;
  const PodcastFolderRow({
    required this.feedUrl,
    this.folderId,
    required this.updatedAt,
    required this.deviceId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['feed_url'] = Variable<String>(feedUrl);
    if (!nullToAbsent || folderId != null) {
      map['folder_id'] = Variable<String>(folderId);
    }
    map['updated_at'] = Variable<DateTime>(updatedAt);
    map['device_id'] = Variable<String>(deviceId);
    return map;
  }

  PodcastFoldersCompanion toCompanion(bool nullToAbsent) {
    return PodcastFoldersCompanion(
      feedUrl: Value(feedUrl),
      folderId: folderId == null && nullToAbsent
          ? const Value.absent()
          : Value(folderId),
      updatedAt: Value(updatedAt),
      deviceId: Value(deviceId),
    );
  }

  factory PodcastFolderRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PodcastFolderRow(
      feedUrl: serializer.fromJson<String>(json['feedUrl']),
      folderId: serializer.fromJson<String?>(json['folderId']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      deviceId: serializer.fromJson<String>(json['deviceId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'feedUrl': serializer.toJson<String>(feedUrl),
      'folderId': serializer.toJson<String?>(folderId),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'deviceId': serializer.toJson<String>(deviceId),
    };
  }

  PodcastFolderRow copyWith({
    String? feedUrl,
    Value<String?> folderId = const Value.absent(),
    DateTime? updatedAt,
    String? deviceId,
  }) => PodcastFolderRow(
    feedUrl: feedUrl ?? this.feedUrl,
    folderId: folderId.present ? folderId.value : this.folderId,
    updatedAt: updatedAt ?? this.updatedAt,
    deviceId: deviceId ?? this.deviceId,
  );
  PodcastFolderRow copyWithCompanion(PodcastFoldersCompanion data) {
    return PodcastFolderRow(
      feedUrl: data.feedUrl.present ? data.feedUrl.value : this.feedUrl,
      folderId: data.folderId.present ? data.folderId.value : this.folderId,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      deviceId: data.deviceId.present ? data.deviceId.value : this.deviceId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PodcastFolderRow(')
          ..write('feedUrl: $feedUrl, ')
          ..write('folderId: $folderId, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(feedUrl, folderId, updatedAt, deviceId);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PodcastFolderRow &&
          other.feedUrl == this.feedUrl &&
          other.folderId == this.folderId &&
          other.updatedAt == this.updatedAt &&
          other.deviceId == this.deviceId);
}

class PodcastFoldersCompanion extends UpdateCompanion<PodcastFolderRow> {
  final Value<String> feedUrl;
  final Value<String?> folderId;
  final Value<DateTime> updatedAt;
  final Value<String> deviceId;
  final Value<int> rowid;
  const PodcastFoldersCompanion({
    this.feedUrl = const Value.absent(),
    this.folderId = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.deviceId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PodcastFoldersCompanion.insert({
    required String feedUrl,
    this.folderId = const Value.absent(),
    required DateTime updatedAt,
    required String deviceId,
    this.rowid = const Value.absent(),
  }) : feedUrl = Value(feedUrl),
       updatedAt = Value(updatedAt),
       deviceId = Value(deviceId);
  static Insertable<PodcastFolderRow> custom({
    Expression<String>? feedUrl,
    Expression<String>? folderId,
    Expression<DateTime>? updatedAt,
    Expression<String>? deviceId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (feedUrl != null) 'feed_url': feedUrl,
      if (folderId != null) 'folder_id': folderId,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (deviceId != null) 'device_id': deviceId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PodcastFoldersCompanion copyWith({
    Value<String>? feedUrl,
    Value<String?>? folderId,
    Value<DateTime>? updatedAt,
    Value<String>? deviceId,
    Value<int>? rowid,
  }) {
    return PodcastFoldersCompanion(
      feedUrl: feedUrl ?? this.feedUrl,
      folderId: folderId ?? this.folderId,
      updatedAt: updatedAt ?? this.updatedAt,
      deviceId: deviceId ?? this.deviceId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (feedUrl.present) {
      map['feed_url'] = Variable<String>(feedUrl.value);
    }
    if (folderId.present) {
      map['folder_id'] = Variable<String>(folderId.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (deviceId.present) {
      map['device_id'] = Variable<String>(deviceId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PodcastFoldersCompanion(')
          ..write('feedUrl: $feedUrl, ')
          ..write('folderId: $folderId, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $PodcastEpisodeSortsTable extends PodcastEpisodeSorts
    with TableInfo<$PodcastEpisodeSortsTable, PodcastEpisodeSortRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PodcastEpisodeSortsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _feedUrlMeta = const VerificationMeta(
    'feedUrl',
  );
  @override
  late final GeneratedColumn<String> feedUrl = GeneratedColumn<String>(
    'feed_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sortMeta = const VerificationMeta('sort');
  @override
  late final GeneratedColumn<String> sort = GeneratedColumn<String>(
    'sort',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deviceIdMeta = const VerificationMeta(
    'deviceId',
  );
  @override
  late final GeneratedColumn<String> deviceId = GeneratedColumn<String>(
    'device_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [feedUrl, sort, updatedAt, deviceId];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'podcast_episode_sorts';
  @override
  VerificationContext validateIntegrity(
    Insertable<PodcastEpisodeSortRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('feed_url')) {
      context.handle(
        _feedUrlMeta,
        feedUrl.isAcceptableOrUnknown(data['feed_url']!, _feedUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_feedUrlMeta);
    }
    if (data.containsKey('sort')) {
      context.handle(
        _sortMeta,
        sort.isAcceptableOrUnknown(data['sort']!, _sortMeta),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('device_id')) {
      context.handle(
        _deviceIdMeta,
        deviceId.isAcceptableOrUnknown(data['device_id']!, _deviceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {feedUrl};
  @override
  PodcastEpisodeSortRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PodcastEpisodeSortRow(
      feedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_url'],
      )!,
      sort: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}sort'],
      ),
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      deviceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_id'],
      )!,
    );
  }

  @override
  $PodcastEpisodeSortsTable createAlias(String alias) {
    return $PodcastEpisodeSortsTable(attachedDatabase, alias);
  }
}

class PodcastEpisodeSortRow extends DataClass
    implements Insertable<PodcastEpisodeSortRow> {
  final String feedUrl;
  final String? sort;
  final DateTime updatedAt;
  final String deviceId;
  const PodcastEpisodeSortRow({
    required this.feedUrl,
    this.sort,
    required this.updatedAt,
    required this.deviceId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['feed_url'] = Variable<String>(feedUrl);
    if (!nullToAbsent || sort != null) {
      map['sort'] = Variable<String>(sort);
    }
    map['updated_at'] = Variable<DateTime>(updatedAt);
    map['device_id'] = Variable<String>(deviceId);
    return map;
  }

  PodcastEpisodeSortsCompanion toCompanion(bool nullToAbsent) {
    return PodcastEpisodeSortsCompanion(
      feedUrl: Value(feedUrl),
      sort: sort == null && nullToAbsent ? const Value.absent() : Value(sort),
      updatedAt: Value(updatedAt),
      deviceId: Value(deviceId),
    );
  }

  factory PodcastEpisodeSortRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PodcastEpisodeSortRow(
      feedUrl: serializer.fromJson<String>(json['feedUrl']),
      sort: serializer.fromJson<String?>(json['sort']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      deviceId: serializer.fromJson<String>(json['deviceId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'feedUrl': serializer.toJson<String>(feedUrl),
      'sort': serializer.toJson<String?>(sort),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'deviceId': serializer.toJson<String>(deviceId),
    };
  }

  PodcastEpisodeSortRow copyWith({
    String? feedUrl,
    Value<String?> sort = const Value.absent(),
    DateTime? updatedAt,
    String? deviceId,
  }) => PodcastEpisodeSortRow(
    feedUrl: feedUrl ?? this.feedUrl,
    sort: sort.present ? sort.value : this.sort,
    updatedAt: updatedAt ?? this.updatedAt,
    deviceId: deviceId ?? this.deviceId,
  );
  PodcastEpisodeSortRow copyWithCompanion(PodcastEpisodeSortsCompanion data) {
    return PodcastEpisodeSortRow(
      feedUrl: data.feedUrl.present ? data.feedUrl.value : this.feedUrl,
      sort: data.sort.present ? data.sort.value : this.sort,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      deviceId: data.deviceId.present ? data.deviceId.value : this.deviceId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PodcastEpisodeSortRow(')
          ..write('feedUrl: $feedUrl, ')
          ..write('sort: $sort, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(feedUrl, sort, updatedAt, deviceId);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PodcastEpisodeSortRow &&
          other.feedUrl == this.feedUrl &&
          other.sort == this.sort &&
          other.updatedAt == this.updatedAt &&
          other.deviceId == this.deviceId);
}

class PodcastEpisodeSortsCompanion
    extends UpdateCompanion<PodcastEpisodeSortRow> {
  final Value<String> feedUrl;
  final Value<String?> sort;
  final Value<DateTime> updatedAt;
  final Value<String> deviceId;
  final Value<int> rowid;
  const PodcastEpisodeSortsCompanion({
    this.feedUrl = const Value.absent(),
    this.sort = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.deviceId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PodcastEpisodeSortsCompanion.insert({
    required String feedUrl,
    this.sort = const Value.absent(),
    required DateTime updatedAt,
    required String deviceId,
    this.rowid = const Value.absent(),
  }) : feedUrl = Value(feedUrl),
       updatedAt = Value(updatedAt),
       deviceId = Value(deviceId);
  static Insertable<PodcastEpisodeSortRow> custom({
    Expression<String>? feedUrl,
    Expression<String>? sort,
    Expression<DateTime>? updatedAt,
    Expression<String>? deviceId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (feedUrl != null) 'feed_url': feedUrl,
      if (sort != null) 'sort': sort,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (deviceId != null) 'device_id': deviceId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PodcastEpisodeSortsCompanion copyWith({
    Value<String>? feedUrl,
    Value<String?>? sort,
    Value<DateTime>? updatedAt,
    Value<String>? deviceId,
    Value<int>? rowid,
  }) {
    return PodcastEpisodeSortsCompanion(
      feedUrl: feedUrl ?? this.feedUrl,
      sort: sort ?? this.sort,
      updatedAt: updatedAt ?? this.updatedAt,
      deviceId: deviceId ?? this.deviceId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (feedUrl.present) {
      map['feed_url'] = Variable<String>(feedUrl.value);
    }
    if (sort.present) {
      map['sort'] = Variable<String>(sort.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (deviceId.present) {
      map['device_id'] = Variable<String>(deviceId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PodcastEpisodeSortsCompanion(')
          ..write('feedUrl: $feedUrl, ')
          ..write('sort: $sort, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $RadioFavouritesTable extends RadioFavourites
    with TableInfo<$RadioFavouritesTable, RadioFavouriteRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $RadioFavouritesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _stationIdMeta = const VerificationMeta(
    'stationId',
  );
  @override
  late final GeneratedColumn<String> stationId = GeneratedColumn<String>(
    'station_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _streamUrlMeta = const VerificationMeta(
    'streamUrl',
  );
  @override
  late final GeneratedColumn<String> streamUrl = GeneratedColumn<String>(
    'stream_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _faviconMeta = const VerificationMeta(
    'favicon',
  );
  @override
  late final GeneratedColumn<String> favicon = GeneratedColumn<String>(
    'favicon',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _countryCodeMeta = const VerificationMeta(
    'countryCode',
  );
  @override
  late final GeneratedColumn<String> countryCode = GeneratedColumn<String>(
    'country_code',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _languagesMeta = const VerificationMeta(
    'languages',
  );
  @override
  late final GeneratedColumn<String> languages = GeneratedColumn<String>(
    'languages',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('[]'),
  );
  static const VerificationMeta _hlsMeta = const VerificationMeta('hls');
  @override
  late final GeneratedColumn<bool> hls = GeneratedColumn<bool>(
    'hls',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("hls" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _positionMeta = const VerificationMeta(
    'position',
  );
  @override
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _removedMeta = const VerificationMeta(
    'removed',
  );
  @override
  late final GeneratedColumn<bool> removed = GeneratedColumn<bool>(
    'removed',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("removed" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deviceIdMeta = const VerificationMeta(
    'deviceId',
  );
  @override
  late final GeneratedColumn<String> deviceId = GeneratedColumn<String>(
    'device_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    stationId,
    name,
    streamUrl,
    favicon,
    countryCode,
    languages,
    hls,
    position,
    removed,
    updatedAt,
    deviceId,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'radio_favourites';
  @override
  VerificationContext validateIntegrity(
    Insertable<RadioFavouriteRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('station_id')) {
      context.handle(
        _stationIdMeta,
        stationId.isAcceptableOrUnknown(data['station_id']!, _stationIdMeta),
      );
    } else if (isInserting) {
      context.missing(_stationIdMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('stream_url')) {
      context.handle(
        _streamUrlMeta,
        streamUrl.isAcceptableOrUnknown(data['stream_url']!, _streamUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_streamUrlMeta);
    }
    if (data.containsKey('favicon')) {
      context.handle(
        _faviconMeta,
        favicon.isAcceptableOrUnknown(data['favicon']!, _faviconMeta),
      );
    }
    if (data.containsKey('country_code')) {
      context.handle(
        _countryCodeMeta,
        countryCode.isAcceptableOrUnknown(
          data['country_code']!,
          _countryCodeMeta,
        ),
      );
    }
    if (data.containsKey('languages')) {
      context.handle(
        _languagesMeta,
        languages.isAcceptableOrUnknown(data['languages']!, _languagesMeta),
      );
    }
    if (data.containsKey('hls')) {
      context.handle(
        _hlsMeta,
        hls.isAcceptableOrUnknown(data['hls']!, _hlsMeta),
      );
    }
    if (data.containsKey('position')) {
      context.handle(
        _positionMeta,
        position.isAcceptableOrUnknown(data['position']!, _positionMeta),
      );
    } else if (isInserting) {
      context.missing(_positionMeta);
    }
    if (data.containsKey('removed')) {
      context.handle(
        _removedMeta,
        removed.isAcceptableOrUnknown(data['removed']!, _removedMeta),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('device_id')) {
      context.handle(
        _deviceIdMeta,
        deviceId.isAcceptableOrUnknown(data['device_id']!, _deviceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {stationId};
  @override
  RadioFavouriteRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return RadioFavouriteRow(
      stationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}station_id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      streamUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}stream_url'],
      )!,
      favicon: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}favicon'],
      ),
      countryCode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}country_code'],
      ),
      languages: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}languages'],
      )!,
      hls: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}hls'],
      )!,
      position: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position'],
      )!,
      removed: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}removed'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      deviceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_id'],
      )!,
    );
  }

  @override
  $RadioFavouritesTable createAlias(String alias) {
    return $RadioFavouritesTable(attachedDatabase, alias);
  }
}

class RadioFavouriteRow extends DataClass
    implements Insertable<RadioFavouriteRow> {
  final String stationId;
  final String name;
  final String streamUrl;
  final String? favicon;
  final String? countryCode;
  final String languages;
  final bool hls;
  final int position;
  final bool removed;
  final DateTime updatedAt;
  final String deviceId;
  const RadioFavouriteRow({
    required this.stationId,
    required this.name,
    required this.streamUrl,
    this.favicon,
    this.countryCode,
    required this.languages,
    required this.hls,
    required this.position,
    required this.removed,
    required this.updatedAt,
    required this.deviceId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['station_id'] = Variable<String>(stationId);
    map['name'] = Variable<String>(name);
    map['stream_url'] = Variable<String>(streamUrl);
    if (!nullToAbsent || favicon != null) {
      map['favicon'] = Variable<String>(favicon);
    }
    if (!nullToAbsent || countryCode != null) {
      map['country_code'] = Variable<String>(countryCode);
    }
    map['languages'] = Variable<String>(languages);
    map['hls'] = Variable<bool>(hls);
    map['position'] = Variable<int>(position);
    map['removed'] = Variable<bool>(removed);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    map['device_id'] = Variable<String>(deviceId);
    return map;
  }

  RadioFavouritesCompanion toCompanion(bool nullToAbsent) {
    return RadioFavouritesCompanion(
      stationId: Value(stationId),
      name: Value(name),
      streamUrl: Value(streamUrl),
      favicon: favicon == null && nullToAbsent
          ? const Value.absent()
          : Value(favicon),
      countryCode: countryCode == null && nullToAbsent
          ? const Value.absent()
          : Value(countryCode),
      languages: Value(languages),
      hls: Value(hls),
      position: Value(position),
      removed: Value(removed),
      updatedAt: Value(updatedAt),
      deviceId: Value(deviceId),
    );
  }

  factory RadioFavouriteRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return RadioFavouriteRow(
      stationId: serializer.fromJson<String>(json['stationId']),
      name: serializer.fromJson<String>(json['name']),
      streamUrl: serializer.fromJson<String>(json['streamUrl']),
      favicon: serializer.fromJson<String?>(json['favicon']),
      countryCode: serializer.fromJson<String?>(json['countryCode']),
      languages: serializer.fromJson<String>(json['languages']),
      hls: serializer.fromJson<bool>(json['hls']),
      position: serializer.fromJson<int>(json['position']),
      removed: serializer.fromJson<bool>(json['removed']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      deviceId: serializer.fromJson<String>(json['deviceId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'stationId': serializer.toJson<String>(stationId),
      'name': serializer.toJson<String>(name),
      'streamUrl': serializer.toJson<String>(streamUrl),
      'favicon': serializer.toJson<String?>(favicon),
      'countryCode': serializer.toJson<String?>(countryCode),
      'languages': serializer.toJson<String>(languages),
      'hls': serializer.toJson<bool>(hls),
      'position': serializer.toJson<int>(position),
      'removed': serializer.toJson<bool>(removed),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'deviceId': serializer.toJson<String>(deviceId),
    };
  }

  RadioFavouriteRow copyWith({
    String? stationId,
    String? name,
    String? streamUrl,
    Value<String?> favicon = const Value.absent(),
    Value<String?> countryCode = const Value.absent(),
    String? languages,
    bool? hls,
    int? position,
    bool? removed,
    DateTime? updatedAt,
    String? deviceId,
  }) => RadioFavouriteRow(
    stationId: stationId ?? this.stationId,
    name: name ?? this.name,
    streamUrl: streamUrl ?? this.streamUrl,
    favicon: favicon.present ? favicon.value : this.favicon,
    countryCode: countryCode.present ? countryCode.value : this.countryCode,
    languages: languages ?? this.languages,
    hls: hls ?? this.hls,
    position: position ?? this.position,
    removed: removed ?? this.removed,
    updatedAt: updatedAt ?? this.updatedAt,
    deviceId: deviceId ?? this.deviceId,
  );
  RadioFavouriteRow copyWithCompanion(RadioFavouritesCompanion data) {
    return RadioFavouriteRow(
      stationId: data.stationId.present ? data.stationId.value : this.stationId,
      name: data.name.present ? data.name.value : this.name,
      streamUrl: data.streamUrl.present ? data.streamUrl.value : this.streamUrl,
      favicon: data.favicon.present ? data.favicon.value : this.favicon,
      countryCode: data.countryCode.present
          ? data.countryCode.value
          : this.countryCode,
      languages: data.languages.present ? data.languages.value : this.languages,
      hls: data.hls.present ? data.hls.value : this.hls,
      position: data.position.present ? data.position.value : this.position,
      removed: data.removed.present ? data.removed.value : this.removed,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      deviceId: data.deviceId.present ? data.deviceId.value : this.deviceId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('RadioFavouriteRow(')
          ..write('stationId: $stationId, ')
          ..write('name: $name, ')
          ..write('streamUrl: $streamUrl, ')
          ..write('favicon: $favicon, ')
          ..write('countryCode: $countryCode, ')
          ..write('languages: $languages, ')
          ..write('hls: $hls, ')
          ..write('position: $position, ')
          ..write('removed: $removed, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    stationId,
    name,
    streamUrl,
    favicon,
    countryCode,
    languages,
    hls,
    position,
    removed,
    updatedAt,
    deviceId,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is RadioFavouriteRow &&
          other.stationId == this.stationId &&
          other.name == this.name &&
          other.streamUrl == this.streamUrl &&
          other.favicon == this.favicon &&
          other.countryCode == this.countryCode &&
          other.languages == this.languages &&
          other.hls == this.hls &&
          other.position == this.position &&
          other.removed == this.removed &&
          other.updatedAt == this.updatedAt &&
          other.deviceId == this.deviceId);
}

class RadioFavouritesCompanion extends UpdateCompanion<RadioFavouriteRow> {
  final Value<String> stationId;
  final Value<String> name;
  final Value<String> streamUrl;
  final Value<String?> favicon;
  final Value<String?> countryCode;
  final Value<String> languages;
  final Value<bool> hls;
  final Value<int> position;
  final Value<bool> removed;
  final Value<DateTime> updatedAt;
  final Value<String> deviceId;
  final Value<int> rowid;
  const RadioFavouritesCompanion({
    this.stationId = const Value.absent(),
    this.name = const Value.absent(),
    this.streamUrl = const Value.absent(),
    this.favicon = const Value.absent(),
    this.countryCode = const Value.absent(),
    this.languages = const Value.absent(),
    this.hls = const Value.absent(),
    this.position = const Value.absent(),
    this.removed = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.deviceId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  RadioFavouritesCompanion.insert({
    required String stationId,
    required String name,
    required String streamUrl,
    this.favicon = const Value.absent(),
    this.countryCode = const Value.absent(),
    this.languages = const Value.absent(),
    this.hls = const Value.absent(),
    required int position,
    this.removed = const Value.absent(),
    required DateTime updatedAt,
    required String deviceId,
    this.rowid = const Value.absent(),
  }) : stationId = Value(stationId),
       name = Value(name),
       streamUrl = Value(streamUrl),
       position = Value(position),
       updatedAt = Value(updatedAt),
       deviceId = Value(deviceId);
  static Insertable<RadioFavouriteRow> custom({
    Expression<String>? stationId,
    Expression<String>? name,
    Expression<String>? streamUrl,
    Expression<String>? favicon,
    Expression<String>? countryCode,
    Expression<String>? languages,
    Expression<bool>? hls,
    Expression<int>? position,
    Expression<bool>? removed,
    Expression<DateTime>? updatedAt,
    Expression<String>? deviceId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (stationId != null) 'station_id': stationId,
      if (name != null) 'name': name,
      if (streamUrl != null) 'stream_url': streamUrl,
      if (favicon != null) 'favicon': favicon,
      if (countryCode != null) 'country_code': countryCode,
      if (languages != null) 'languages': languages,
      if (hls != null) 'hls': hls,
      if (position != null) 'position': position,
      if (removed != null) 'removed': removed,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (deviceId != null) 'device_id': deviceId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  RadioFavouritesCompanion copyWith({
    Value<String>? stationId,
    Value<String>? name,
    Value<String>? streamUrl,
    Value<String?>? favicon,
    Value<String?>? countryCode,
    Value<String>? languages,
    Value<bool>? hls,
    Value<int>? position,
    Value<bool>? removed,
    Value<DateTime>? updatedAt,
    Value<String>? deviceId,
    Value<int>? rowid,
  }) {
    return RadioFavouritesCompanion(
      stationId: stationId ?? this.stationId,
      name: name ?? this.name,
      streamUrl: streamUrl ?? this.streamUrl,
      favicon: favicon ?? this.favicon,
      countryCode: countryCode ?? this.countryCode,
      languages: languages ?? this.languages,
      hls: hls ?? this.hls,
      position: position ?? this.position,
      removed: removed ?? this.removed,
      updatedAt: updatedAt ?? this.updatedAt,
      deviceId: deviceId ?? this.deviceId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (stationId.present) {
      map['station_id'] = Variable<String>(stationId.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (streamUrl.present) {
      map['stream_url'] = Variable<String>(streamUrl.value);
    }
    if (favicon.present) {
      map['favicon'] = Variable<String>(favicon.value);
    }
    if (countryCode.present) {
      map['country_code'] = Variable<String>(countryCode.value);
    }
    if (languages.present) {
      map['languages'] = Variable<String>(languages.value);
    }
    if (hls.present) {
      map['hls'] = Variable<bool>(hls.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (removed.present) {
      map['removed'] = Variable<bool>(removed.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (deviceId.present) {
      map['device_id'] = Variable<String>(deviceId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('RadioFavouritesCompanion(')
          ..write('stationId: $stationId, ')
          ..write('name: $name, ')
          ..write('streamUrl: $streamUrl, ')
          ..write('favicon: $favicon, ')
          ..write('countryCode: $countryCode, ')
          ..write('languages: $languages, ')
          ..write('hls: $hls, ')
          ..write('position: $position, ')
          ..write('removed: $removed, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $LocalFilesTable extends LocalFiles
    with TableInfo<$LocalFilesTable, LocalFileRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $LocalFilesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _artistMeta = const VerificationMeta('artist');
  @override
  late final GeneratedColumn<String> artist = GeneratedColumn<String>(
    'artist',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _albumMeta = const VerificationMeta('album');
  @override
  late final GeneratedColumn<String> album = GeneratedColumn<String>(
    'album',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _durationMsMeta = const VerificationMeta(
    'durationMs',
  );
  @override
  late final GeneratedColumn<int> durationMs = GeneratedColumn<int>(
    'duration_ms',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _fileNameMeta = const VerificationMeta(
    'fileName',
  );
  @override
  late final GeneratedColumn<String> fileName = GeneratedColumn<String>(
    'file_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _coverFileNameMeta = const VerificationMeta(
    'coverFileName',
  );
  @override
  late final GeneratedColumn<String> coverFileName = GeneratedColumn<String>(
    'cover_file_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _originalNameMeta = const VerificationMeta(
    'originalName',
  );
  @override
  late final GeneratedColumn<String> originalName = GeneratedColumn<String>(
    'original_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sizeBytesMeta = const VerificationMeta(
    'sizeBytes',
  );
  @override
  late final GeneratedColumn<int> sizeBytes = GeneratedColumn<int>(
    'size_bytes',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _mimeTypeMeta = const VerificationMeta(
    'mimeType',
  );
  @override
  late final GeneratedColumn<String> mimeType = GeneratedColumn<String>(
    'mime_type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _addedAtMeta = const VerificationMeta(
    'addedAt',
  );
  @override
  late final GeneratedColumn<DateTime> addedAt = GeneratedColumn<DateTime>(
    'added_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _renamedTitleMeta = const VerificationMeta(
    'renamedTitle',
  );
  @override
  late final GeneratedColumn<String> renamedTitle = GeneratedColumn<String>(
    'renamed_title',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _titleFromTagsMeta = const VerificationMeta(
    'titleFromTags',
  );
  @override
  late final GeneratedColumn<bool> titleFromTags = GeneratedColumn<bool>(
    'title_from_tags',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("title_from_tags" IN (0, 1))',
    ),
    defaultValue: const Constant(true),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    title,
    artist,
    album,
    durationMs,
    fileName,
    coverFileName,
    originalName,
    sizeBytes,
    mimeType,
    addedAt,
    renamedTitle,
    titleFromTags,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'local_files';
  @override
  VerificationContext validateIntegrity(
    Insertable<LocalFileRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('artist')) {
      context.handle(
        _artistMeta,
        artist.isAcceptableOrUnknown(data['artist']!, _artistMeta),
      );
    }
    if (data.containsKey('album')) {
      context.handle(
        _albumMeta,
        album.isAcceptableOrUnknown(data['album']!, _albumMeta),
      );
    }
    if (data.containsKey('duration_ms')) {
      context.handle(
        _durationMsMeta,
        durationMs.isAcceptableOrUnknown(data['duration_ms']!, _durationMsMeta),
      );
    }
    if (data.containsKey('file_name')) {
      context.handle(
        _fileNameMeta,
        fileName.isAcceptableOrUnknown(data['file_name']!, _fileNameMeta),
      );
    } else if (isInserting) {
      context.missing(_fileNameMeta);
    }
    if (data.containsKey('cover_file_name')) {
      context.handle(
        _coverFileNameMeta,
        coverFileName.isAcceptableOrUnknown(
          data['cover_file_name']!,
          _coverFileNameMeta,
        ),
      );
    }
    if (data.containsKey('original_name')) {
      context.handle(
        _originalNameMeta,
        originalName.isAcceptableOrUnknown(
          data['original_name']!,
          _originalNameMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_originalNameMeta);
    }
    if (data.containsKey('size_bytes')) {
      context.handle(
        _sizeBytesMeta,
        sizeBytes.isAcceptableOrUnknown(data['size_bytes']!, _sizeBytesMeta),
      );
    } else if (isInserting) {
      context.missing(_sizeBytesMeta);
    }
    if (data.containsKey('mime_type')) {
      context.handle(
        _mimeTypeMeta,
        mimeType.isAcceptableOrUnknown(data['mime_type']!, _mimeTypeMeta),
      );
    } else if (isInserting) {
      context.missing(_mimeTypeMeta);
    }
    if (data.containsKey('added_at')) {
      context.handle(
        _addedAtMeta,
        addedAt.isAcceptableOrUnknown(data['added_at']!, _addedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_addedAtMeta);
    }
    if (data.containsKey('renamed_title')) {
      context.handle(
        _renamedTitleMeta,
        renamedTitle.isAcceptableOrUnknown(
          data['renamed_title']!,
          _renamedTitleMeta,
        ),
      );
    }
    if (data.containsKey('title_from_tags')) {
      context.handle(
        _titleFromTagsMeta,
        titleFromTags.isAcceptableOrUnknown(
          data['title_from_tags']!,
          _titleFromTagsMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  LocalFileRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LocalFileRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      artist: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}artist'],
      ),
      album: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}album'],
      ),
      durationMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}duration_ms'],
      ),
      fileName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}file_name'],
      )!,
      coverFileName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}cover_file_name'],
      ),
      originalName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}original_name'],
      )!,
      sizeBytes: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}size_bytes'],
      )!,
      mimeType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}mime_type'],
      )!,
      addedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}added_at'],
      )!,
      renamedTitle: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}renamed_title'],
      ),
      titleFromTags: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}title_from_tags'],
      )!,
    );
  }

  @override
  $LocalFilesTable createAlias(String alias) {
    return $LocalFilesTable(attachedDatabase, alias);
  }
}

class LocalFileRow extends DataClass implements Insertable<LocalFileRow> {
  final String id;
  final String title;
  final String? artist;
  final String? album;
  final int? durationMs;
  final String fileName;
  final String? coverFileName;
  final String originalName;
  final int sizeBytes;
  final String mimeType;
  final DateTime addedAt;
  final String? renamedTitle;

  /// Whether [title] was read from a tag (v25, S6/S15): false when it is the
  /// file-name fallback or was completed from a followed podcast's episode, so
  /// only a title that is not a tag may be completed.
  final bool titleFromTags;
  const LocalFileRow({
    required this.id,
    required this.title,
    this.artist,
    this.album,
    this.durationMs,
    required this.fileName,
    this.coverFileName,
    required this.originalName,
    required this.sizeBytes,
    required this.mimeType,
    required this.addedAt,
    this.renamedTitle,
    required this.titleFromTags,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['title'] = Variable<String>(title);
    if (!nullToAbsent || artist != null) {
      map['artist'] = Variable<String>(artist);
    }
    if (!nullToAbsent || album != null) {
      map['album'] = Variable<String>(album);
    }
    if (!nullToAbsent || durationMs != null) {
      map['duration_ms'] = Variable<int>(durationMs);
    }
    map['file_name'] = Variable<String>(fileName);
    if (!nullToAbsent || coverFileName != null) {
      map['cover_file_name'] = Variable<String>(coverFileName);
    }
    map['original_name'] = Variable<String>(originalName);
    map['size_bytes'] = Variable<int>(sizeBytes);
    map['mime_type'] = Variable<String>(mimeType);
    map['added_at'] = Variable<DateTime>(addedAt);
    if (!nullToAbsent || renamedTitle != null) {
      map['renamed_title'] = Variable<String>(renamedTitle);
    }
    map['title_from_tags'] = Variable<bool>(titleFromTags);
    return map;
  }

  LocalFilesCompanion toCompanion(bool nullToAbsent) {
    return LocalFilesCompanion(
      id: Value(id),
      title: Value(title),
      artist: artist == null && nullToAbsent
          ? const Value.absent()
          : Value(artist),
      album: album == null && nullToAbsent
          ? const Value.absent()
          : Value(album),
      durationMs: durationMs == null && nullToAbsent
          ? const Value.absent()
          : Value(durationMs),
      fileName: Value(fileName),
      coverFileName: coverFileName == null && nullToAbsent
          ? const Value.absent()
          : Value(coverFileName),
      originalName: Value(originalName),
      sizeBytes: Value(sizeBytes),
      mimeType: Value(mimeType),
      addedAt: Value(addedAt),
      renamedTitle: renamedTitle == null && nullToAbsent
          ? const Value.absent()
          : Value(renamedTitle),
      titleFromTags: Value(titleFromTags),
    );
  }

  factory LocalFileRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LocalFileRow(
      id: serializer.fromJson<String>(json['id']),
      title: serializer.fromJson<String>(json['title']),
      artist: serializer.fromJson<String?>(json['artist']),
      album: serializer.fromJson<String?>(json['album']),
      durationMs: serializer.fromJson<int?>(json['durationMs']),
      fileName: serializer.fromJson<String>(json['fileName']),
      coverFileName: serializer.fromJson<String?>(json['coverFileName']),
      originalName: serializer.fromJson<String>(json['originalName']),
      sizeBytes: serializer.fromJson<int>(json['sizeBytes']),
      mimeType: serializer.fromJson<String>(json['mimeType']),
      addedAt: serializer.fromJson<DateTime>(json['addedAt']),
      renamedTitle: serializer.fromJson<String?>(json['renamedTitle']),
      titleFromTags: serializer.fromJson<bool>(json['titleFromTags']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'title': serializer.toJson<String>(title),
      'artist': serializer.toJson<String?>(artist),
      'album': serializer.toJson<String?>(album),
      'durationMs': serializer.toJson<int?>(durationMs),
      'fileName': serializer.toJson<String>(fileName),
      'coverFileName': serializer.toJson<String?>(coverFileName),
      'originalName': serializer.toJson<String>(originalName),
      'sizeBytes': serializer.toJson<int>(sizeBytes),
      'mimeType': serializer.toJson<String>(mimeType),
      'addedAt': serializer.toJson<DateTime>(addedAt),
      'renamedTitle': serializer.toJson<String?>(renamedTitle),
      'titleFromTags': serializer.toJson<bool>(titleFromTags),
    };
  }

  LocalFileRow copyWith({
    String? id,
    String? title,
    Value<String?> artist = const Value.absent(),
    Value<String?> album = const Value.absent(),
    Value<int?> durationMs = const Value.absent(),
    String? fileName,
    Value<String?> coverFileName = const Value.absent(),
    String? originalName,
    int? sizeBytes,
    String? mimeType,
    DateTime? addedAt,
    Value<String?> renamedTitle = const Value.absent(),
    bool? titleFromTags,
  }) => LocalFileRow(
    id: id ?? this.id,
    title: title ?? this.title,
    artist: artist.present ? artist.value : this.artist,
    album: album.present ? album.value : this.album,
    durationMs: durationMs.present ? durationMs.value : this.durationMs,
    fileName: fileName ?? this.fileName,
    coverFileName: coverFileName.present
        ? coverFileName.value
        : this.coverFileName,
    originalName: originalName ?? this.originalName,
    sizeBytes: sizeBytes ?? this.sizeBytes,
    mimeType: mimeType ?? this.mimeType,
    addedAt: addedAt ?? this.addedAt,
    renamedTitle: renamedTitle.present ? renamedTitle.value : this.renamedTitle,
    titleFromTags: titleFromTags ?? this.titleFromTags,
  );
  LocalFileRow copyWithCompanion(LocalFilesCompanion data) {
    return LocalFileRow(
      id: data.id.present ? data.id.value : this.id,
      title: data.title.present ? data.title.value : this.title,
      artist: data.artist.present ? data.artist.value : this.artist,
      album: data.album.present ? data.album.value : this.album,
      durationMs: data.durationMs.present
          ? data.durationMs.value
          : this.durationMs,
      fileName: data.fileName.present ? data.fileName.value : this.fileName,
      coverFileName: data.coverFileName.present
          ? data.coverFileName.value
          : this.coverFileName,
      originalName: data.originalName.present
          ? data.originalName.value
          : this.originalName,
      sizeBytes: data.sizeBytes.present ? data.sizeBytes.value : this.sizeBytes,
      mimeType: data.mimeType.present ? data.mimeType.value : this.mimeType,
      addedAt: data.addedAt.present ? data.addedAt.value : this.addedAt,
      renamedTitle: data.renamedTitle.present
          ? data.renamedTitle.value
          : this.renamedTitle,
      titleFromTags: data.titleFromTags.present
          ? data.titleFromTags.value
          : this.titleFromTags,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LocalFileRow(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('artist: $artist, ')
          ..write('album: $album, ')
          ..write('durationMs: $durationMs, ')
          ..write('fileName: $fileName, ')
          ..write('coverFileName: $coverFileName, ')
          ..write('originalName: $originalName, ')
          ..write('sizeBytes: $sizeBytes, ')
          ..write('mimeType: $mimeType, ')
          ..write('addedAt: $addedAt, ')
          ..write('renamedTitle: $renamedTitle, ')
          ..write('titleFromTags: $titleFromTags')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    title,
    artist,
    album,
    durationMs,
    fileName,
    coverFileName,
    originalName,
    sizeBytes,
    mimeType,
    addedAt,
    renamedTitle,
    titleFromTags,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LocalFileRow &&
          other.id == this.id &&
          other.title == this.title &&
          other.artist == this.artist &&
          other.album == this.album &&
          other.durationMs == this.durationMs &&
          other.fileName == this.fileName &&
          other.coverFileName == this.coverFileName &&
          other.originalName == this.originalName &&
          other.sizeBytes == this.sizeBytes &&
          other.mimeType == this.mimeType &&
          other.addedAt == this.addedAt &&
          other.renamedTitle == this.renamedTitle &&
          other.titleFromTags == this.titleFromTags);
}

class LocalFilesCompanion extends UpdateCompanion<LocalFileRow> {
  final Value<String> id;
  final Value<String> title;
  final Value<String?> artist;
  final Value<String?> album;
  final Value<int?> durationMs;
  final Value<String> fileName;
  final Value<String?> coverFileName;
  final Value<String> originalName;
  final Value<int> sizeBytes;
  final Value<String> mimeType;
  final Value<DateTime> addedAt;
  final Value<String?> renamedTitle;
  final Value<bool> titleFromTags;
  final Value<int> rowid;
  const LocalFilesCompanion({
    this.id = const Value.absent(),
    this.title = const Value.absent(),
    this.artist = const Value.absent(),
    this.album = const Value.absent(),
    this.durationMs = const Value.absent(),
    this.fileName = const Value.absent(),
    this.coverFileName = const Value.absent(),
    this.originalName = const Value.absent(),
    this.sizeBytes = const Value.absent(),
    this.mimeType = const Value.absent(),
    this.addedAt = const Value.absent(),
    this.renamedTitle = const Value.absent(),
    this.titleFromTags = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LocalFilesCompanion.insert({
    required String id,
    required String title,
    this.artist = const Value.absent(),
    this.album = const Value.absent(),
    this.durationMs = const Value.absent(),
    required String fileName,
    this.coverFileName = const Value.absent(),
    required String originalName,
    required int sizeBytes,
    required String mimeType,
    required DateTime addedAt,
    this.renamedTitle = const Value.absent(),
    this.titleFromTags = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       title = Value(title),
       fileName = Value(fileName),
       originalName = Value(originalName),
       sizeBytes = Value(sizeBytes),
       mimeType = Value(mimeType),
       addedAt = Value(addedAt);
  static Insertable<LocalFileRow> custom({
    Expression<String>? id,
    Expression<String>? title,
    Expression<String>? artist,
    Expression<String>? album,
    Expression<int>? durationMs,
    Expression<String>? fileName,
    Expression<String>? coverFileName,
    Expression<String>? originalName,
    Expression<int>? sizeBytes,
    Expression<String>? mimeType,
    Expression<DateTime>? addedAt,
    Expression<String>? renamedTitle,
    Expression<bool>? titleFromTags,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (title != null) 'title': title,
      if (artist != null) 'artist': artist,
      if (album != null) 'album': album,
      if (durationMs != null) 'duration_ms': durationMs,
      if (fileName != null) 'file_name': fileName,
      if (coverFileName != null) 'cover_file_name': coverFileName,
      if (originalName != null) 'original_name': originalName,
      if (sizeBytes != null) 'size_bytes': sizeBytes,
      if (mimeType != null) 'mime_type': mimeType,
      if (addedAt != null) 'added_at': addedAt,
      if (renamedTitle != null) 'renamed_title': renamedTitle,
      if (titleFromTags != null) 'title_from_tags': titleFromTags,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LocalFilesCompanion copyWith({
    Value<String>? id,
    Value<String>? title,
    Value<String?>? artist,
    Value<String?>? album,
    Value<int?>? durationMs,
    Value<String>? fileName,
    Value<String?>? coverFileName,
    Value<String>? originalName,
    Value<int>? sizeBytes,
    Value<String>? mimeType,
    Value<DateTime>? addedAt,
    Value<String?>? renamedTitle,
    Value<bool>? titleFromTags,
    Value<int>? rowid,
  }) {
    return LocalFilesCompanion(
      id: id ?? this.id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      durationMs: durationMs ?? this.durationMs,
      fileName: fileName ?? this.fileName,
      coverFileName: coverFileName ?? this.coverFileName,
      originalName: originalName ?? this.originalName,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      mimeType: mimeType ?? this.mimeType,
      addedAt: addedAt ?? this.addedAt,
      renamedTitle: renamedTitle ?? this.renamedTitle,
      titleFromTags: titleFromTags ?? this.titleFromTags,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (artist.present) {
      map['artist'] = Variable<String>(artist.value);
    }
    if (album.present) {
      map['album'] = Variable<String>(album.value);
    }
    if (durationMs.present) {
      map['duration_ms'] = Variable<int>(durationMs.value);
    }
    if (fileName.present) {
      map['file_name'] = Variable<String>(fileName.value);
    }
    if (coverFileName.present) {
      map['cover_file_name'] = Variable<String>(coverFileName.value);
    }
    if (originalName.present) {
      map['original_name'] = Variable<String>(originalName.value);
    }
    if (sizeBytes.present) {
      map['size_bytes'] = Variable<int>(sizeBytes.value);
    }
    if (mimeType.present) {
      map['mime_type'] = Variable<String>(mimeType.value);
    }
    if (addedAt.present) {
      map['added_at'] = Variable<DateTime>(addedAt.value);
    }
    if (renamedTitle.present) {
      map['renamed_title'] = Variable<String>(renamedTitle.value);
    }
    if (titleFromTags.present) {
      map['title_from_tags'] = Variable<bool>(titleFromTags.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LocalFilesCompanion(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('artist: $artist, ')
          ..write('album: $album, ')
          ..write('durationMs: $durationMs, ')
          ..write('fileName: $fileName, ')
          ..write('coverFileName: $coverFileName, ')
          ..write('originalName: $originalName, ')
          ..write('sizeBytes: $sizeBytes, ')
          ..write('mimeType: $mimeType, ')
          ..write('addedAt: $addedAt, ')
          ..write('renamedTitle: $renamedTitle, ')
          ..write('titleFromTags: $titleFromTags, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $GeneratedTranscriptsTable extends GeneratedTranscripts
    with TableInfo<$GeneratedTranscriptsTable, GeneratedTranscriptRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $GeneratedTranscriptsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _feedUrlMeta = const VerificationMeta(
    'feedUrl',
  );
  @override
  late final GeneratedColumn<String> feedUrl = GeneratedColumn<String>(
    'feed_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _guidMeta = const VerificationMeta('guid');
  @override
  late final GeneratedColumn<String> guid = GeneratedColumn<String>(
    'guid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _languageMeta = const VerificationMeta(
    'language',
  );
  @override
  late final GeneratedColumn<String> language = GeneratedColumn<String>(
    'language',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _modelMeta = const VerificationMeta('model');
  @override
  late final GeneratedColumn<String> model = GeneratedColumn<String>(
    'model',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _sizeMeta = const VerificationMeta('size');
  @override
  late final GeneratedColumn<int> size = GeneratedColumn<int>(
    'size',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sha256Meta = const VerificationMeta('sha256');
  @override
  late final GeneratedColumn<String> sha256 = GeneratedColumn<String>(
    'sha256',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _removedMeta = const VerificationMeta(
    'removed',
  );
  @override
  late final GeneratedColumn<bool> removed = GeneratedColumn<bool>(
    'removed',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("removed" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deviceIdMeta = const VerificationMeta(
    'deviceId',
  );
  @override
  late final GeneratedColumn<String> deviceId = GeneratedColumn<String>(
    'device_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _originDeviceIdMeta = const VerificationMeta(
    'originDeviceId',
  );
  @override
  late final GeneratedColumn<String> originDeviceId = GeneratedColumn<String>(
    'origin_device_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _downloadedMeta = const VerificationMeta(
    'downloaded',
  );
  @override
  late final GeneratedColumn<bool> downloaded = GeneratedColumn<bool>(
    'downloaded',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("downloaded" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _originPlatformMeta = const VerificationMeta(
    'originPlatform',
  );
  @override
  late final GeneratedColumn<String> originPlatform = GeneratedColumn<String>(
    'origin_platform',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    feedUrl,
    guid,
    language,
    model,
    size,
    sha256,
    createdAt,
    removed,
    updatedAt,
    deviceId,
    originDeviceId,
    downloaded,
    originPlatform,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'generated_transcripts';
  @override
  VerificationContext validateIntegrity(
    Insertable<GeneratedTranscriptRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('feed_url')) {
      context.handle(
        _feedUrlMeta,
        feedUrl.isAcceptableOrUnknown(data['feed_url']!, _feedUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_feedUrlMeta);
    }
    if (data.containsKey('guid')) {
      context.handle(
        _guidMeta,
        guid.isAcceptableOrUnknown(data['guid']!, _guidMeta),
      );
    } else if (isInserting) {
      context.missing(_guidMeta);
    }
    if (data.containsKey('language')) {
      context.handle(
        _languageMeta,
        language.isAcceptableOrUnknown(data['language']!, _languageMeta),
      );
    }
    if (data.containsKey('model')) {
      context.handle(
        _modelMeta,
        model.isAcceptableOrUnknown(data['model']!, _modelMeta),
      );
    }
    if (data.containsKey('size')) {
      context.handle(
        _sizeMeta,
        size.isAcceptableOrUnknown(data['size']!, _sizeMeta),
      );
    } else if (isInserting) {
      context.missing(_sizeMeta);
    }
    if (data.containsKey('sha256')) {
      context.handle(
        _sha256Meta,
        sha256.isAcceptableOrUnknown(data['sha256']!, _sha256Meta),
      );
    } else if (isInserting) {
      context.missing(_sha256Meta);
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('removed')) {
      context.handle(
        _removedMeta,
        removed.isAcceptableOrUnknown(data['removed']!, _removedMeta),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('device_id')) {
      context.handle(
        _deviceIdMeta,
        deviceId.isAcceptableOrUnknown(data['device_id']!, _deviceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceIdMeta);
    }
    if (data.containsKey('origin_device_id')) {
      context.handle(
        _originDeviceIdMeta,
        originDeviceId.isAcceptableOrUnknown(
          data['origin_device_id']!,
          _originDeviceIdMeta,
        ),
      );
    }
    if (data.containsKey('downloaded')) {
      context.handle(
        _downloadedMeta,
        downloaded.isAcceptableOrUnknown(data['downloaded']!, _downloadedMeta),
      );
    }
    if (data.containsKey('origin_platform')) {
      context.handle(
        _originPlatformMeta,
        originPlatform.isAcceptableOrUnknown(
          data['origin_platform']!,
          _originPlatformMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  GeneratedTranscriptRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return GeneratedTranscriptRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      feedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_url'],
      )!,
      guid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}guid'],
      )!,
      language: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}language'],
      )!,
      model: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}model'],
      )!,
      size: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}size'],
      )!,
      sha256: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}sha256'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
      removed: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}removed'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      deviceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_id'],
      )!,
      originDeviceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}origin_device_id'],
      )!,
      downloaded: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}downloaded'],
      )!,
      originPlatform: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}origin_platform'],
      ),
    );
  }

  @override
  $GeneratedTranscriptsTable createAlias(String alias) {
    return $GeneratedTranscriptsTable(attachedDatabase, alias);
  }
}

class GeneratedTranscriptRow extends DataClass
    implements Insertable<GeneratedTranscriptRow> {
  final String id;
  final String feedUrl;
  final String guid;
  final String language;
  final String model;
  final int size;
  final String sha256;
  final DateTime createdAt;
  final bool removed;
  final DateTime updatedAt;
  final String deviceId;
  final String originDeviceId;
  final bool downloaded;
  final String? originPlatform;
  const GeneratedTranscriptRow({
    required this.id,
    required this.feedUrl,
    required this.guid,
    required this.language,
    required this.model,
    required this.size,
    required this.sha256,
    required this.createdAt,
    required this.removed,
    required this.updatedAt,
    required this.deviceId,
    required this.originDeviceId,
    required this.downloaded,
    this.originPlatform,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['feed_url'] = Variable<String>(feedUrl);
    map['guid'] = Variable<String>(guid);
    map['language'] = Variable<String>(language);
    map['model'] = Variable<String>(model);
    map['size'] = Variable<int>(size);
    map['sha256'] = Variable<String>(sha256);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['removed'] = Variable<bool>(removed);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    map['device_id'] = Variable<String>(deviceId);
    map['origin_device_id'] = Variable<String>(originDeviceId);
    map['downloaded'] = Variable<bool>(downloaded);
    if (!nullToAbsent || originPlatform != null) {
      map['origin_platform'] = Variable<String>(originPlatform);
    }
    return map;
  }

  GeneratedTranscriptsCompanion toCompanion(bool nullToAbsent) {
    return GeneratedTranscriptsCompanion(
      id: Value(id),
      feedUrl: Value(feedUrl),
      guid: Value(guid),
      language: Value(language),
      model: Value(model),
      size: Value(size),
      sha256: Value(sha256),
      createdAt: Value(createdAt),
      removed: Value(removed),
      updatedAt: Value(updatedAt),
      deviceId: Value(deviceId),
      originDeviceId: Value(originDeviceId),
      downloaded: Value(downloaded),
      originPlatform: originPlatform == null && nullToAbsent
          ? const Value.absent()
          : Value(originPlatform),
    );
  }

  factory GeneratedTranscriptRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return GeneratedTranscriptRow(
      id: serializer.fromJson<String>(json['id']),
      feedUrl: serializer.fromJson<String>(json['feedUrl']),
      guid: serializer.fromJson<String>(json['guid']),
      language: serializer.fromJson<String>(json['language']),
      model: serializer.fromJson<String>(json['model']),
      size: serializer.fromJson<int>(json['size']),
      sha256: serializer.fromJson<String>(json['sha256']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      removed: serializer.fromJson<bool>(json['removed']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      deviceId: serializer.fromJson<String>(json['deviceId']),
      originDeviceId: serializer.fromJson<String>(json['originDeviceId']),
      downloaded: serializer.fromJson<bool>(json['downloaded']),
      originPlatform: serializer.fromJson<String?>(json['originPlatform']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'feedUrl': serializer.toJson<String>(feedUrl),
      'guid': serializer.toJson<String>(guid),
      'language': serializer.toJson<String>(language),
      'model': serializer.toJson<String>(model),
      'size': serializer.toJson<int>(size),
      'sha256': serializer.toJson<String>(sha256),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'removed': serializer.toJson<bool>(removed),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'deviceId': serializer.toJson<String>(deviceId),
      'originDeviceId': serializer.toJson<String>(originDeviceId),
      'downloaded': serializer.toJson<bool>(downloaded),
      'originPlatform': serializer.toJson<String?>(originPlatform),
    };
  }

  GeneratedTranscriptRow copyWith({
    String? id,
    String? feedUrl,
    String? guid,
    String? language,
    String? model,
    int? size,
    String? sha256,
    DateTime? createdAt,
    bool? removed,
    DateTime? updatedAt,
    String? deviceId,
    String? originDeviceId,
    bool? downloaded,
    Value<String?> originPlatform = const Value.absent(),
  }) => GeneratedTranscriptRow(
    id: id ?? this.id,
    feedUrl: feedUrl ?? this.feedUrl,
    guid: guid ?? this.guid,
    language: language ?? this.language,
    model: model ?? this.model,
    size: size ?? this.size,
    sha256: sha256 ?? this.sha256,
    createdAt: createdAt ?? this.createdAt,
    removed: removed ?? this.removed,
    updatedAt: updatedAt ?? this.updatedAt,
    deviceId: deviceId ?? this.deviceId,
    originDeviceId: originDeviceId ?? this.originDeviceId,
    downloaded: downloaded ?? this.downloaded,
    originPlatform: originPlatform.present
        ? originPlatform.value
        : this.originPlatform,
  );
  GeneratedTranscriptRow copyWithCompanion(GeneratedTranscriptsCompanion data) {
    return GeneratedTranscriptRow(
      id: data.id.present ? data.id.value : this.id,
      feedUrl: data.feedUrl.present ? data.feedUrl.value : this.feedUrl,
      guid: data.guid.present ? data.guid.value : this.guid,
      language: data.language.present ? data.language.value : this.language,
      model: data.model.present ? data.model.value : this.model,
      size: data.size.present ? data.size.value : this.size,
      sha256: data.sha256.present ? data.sha256.value : this.sha256,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      removed: data.removed.present ? data.removed.value : this.removed,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      deviceId: data.deviceId.present ? data.deviceId.value : this.deviceId,
      originDeviceId: data.originDeviceId.present
          ? data.originDeviceId.value
          : this.originDeviceId,
      downloaded: data.downloaded.present
          ? data.downloaded.value
          : this.downloaded,
      originPlatform: data.originPlatform.present
          ? data.originPlatform.value
          : this.originPlatform,
    );
  }

  @override
  String toString() {
    return (StringBuffer('GeneratedTranscriptRow(')
          ..write('id: $id, ')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('language: $language, ')
          ..write('model: $model, ')
          ..write('size: $size, ')
          ..write('sha256: $sha256, ')
          ..write('createdAt: $createdAt, ')
          ..write('removed: $removed, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId, ')
          ..write('originDeviceId: $originDeviceId, ')
          ..write('downloaded: $downloaded, ')
          ..write('originPlatform: $originPlatform')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    feedUrl,
    guid,
    language,
    model,
    size,
    sha256,
    createdAt,
    removed,
    updatedAt,
    deviceId,
    originDeviceId,
    downloaded,
    originPlatform,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is GeneratedTranscriptRow &&
          other.id == this.id &&
          other.feedUrl == this.feedUrl &&
          other.guid == this.guid &&
          other.language == this.language &&
          other.model == this.model &&
          other.size == this.size &&
          other.sha256 == this.sha256 &&
          other.createdAt == this.createdAt &&
          other.removed == this.removed &&
          other.updatedAt == this.updatedAt &&
          other.deviceId == this.deviceId &&
          other.originDeviceId == this.originDeviceId &&
          other.downloaded == this.downloaded &&
          other.originPlatform == this.originPlatform);
}

class GeneratedTranscriptsCompanion
    extends UpdateCompanion<GeneratedTranscriptRow> {
  final Value<String> id;
  final Value<String> feedUrl;
  final Value<String> guid;
  final Value<String> language;
  final Value<String> model;
  final Value<int> size;
  final Value<String> sha256;
  final Value<DateTime> createdAt;
  final Value<bool> removed;
  final Value<DateTime> updatedAt;
  final Value<String> deviceId;
  final Value<String> originDeviceId;
  final Value<bool> downloaded;
  final Value<String?> originPlatform;
  final Value<int> rowid;
  const GeneratedTranscriptsCompanion({
    this.id = const Value.absent(),
    this.feedUrl = const Value.absent(),
    this.guid = const Value.absent(),
    this.language = const Value.absent(),
    this.model = const Value.absent(),
    this.size = const Value.absent(),
    this.sha256 = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.removed = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.deviceId = const Value.absent(),
    this.originDeviceId = const Value.absent(),
    this.downloaded = const Value.absent(),
    this.originPlatform = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  GeneratedTranscriptsCompanion.insert({
    required String id,
    required String feedUrl,
    required String guid,
    this.language = const Value.absent(),
    this.model = const Value.absent(),
    required int size,
    required String sha256,
    required DateTime createdAt,
    this.removed = const Value.absent(),
    required DateTime updatedAt,
    required String deviceId,
    this.originDeviceId = const Value.absent(),
    this.downloaded = const Value.absent(),
    this.originPlatform = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       feedUrl = Value(feedUrl),
       guid = Value(guid),
       size = Value(size),
       sha256 = Value(sha256),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt),
       deviceId = Value(deviceId);
  static Insertable<GeneratedTranscriptRow> custom({
    Expression<String>? id,
    Expression<String>? feedUrl,
    Expression<String>? guid,
    Expression<String>? language,
    Expression<String>? model,
    Expression<int>? size,
    Expression<String>? sha256,
    Expression<DateTime>? createdAt,
    Expression<bool>? removed,
    Expression<DateTime>? updatedAt,
    Expression<String>? deviceId,
    Expression<String>? originDeviceId,
    Expression<bool>? downloaded,
    Expression<String>? originPlatform,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (feedUrl != null) 'feed_url': feedUrl,
      if (guid != null) 'guid': guid,
      if (language != null) 'language': language,
      if (model != null) 'model': model,
      if (size != null) 'size': size,
      if (sha256 != null) 'sha256': sha256,
      if (createdAt != null) 'created_at': createdAt,
      if (removed != null) 'removed': removed,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (deviceId != null) 'device_id': deviceId,
      if (originDeviceId != null) 'origin_device_id': originDeviceId,
      if (downloaded != null) 'downloaded': downloaded,
      if (originPlatform != null) 'origin_platform': originPlatform,
      if (rowid != null) 'rowid': rowid,
    });
  }

  GeneratedTranscriptsCompanion copyWith({
    Value<String>? id,
    Value<String>? feedUrl,
    Value<String>? guid,
    Value<String>? language,
    Value<String>? model,
    Value<int>? size,
    Value<String>? sha256,
    Value<DateTime>? createdAt,
    Value<bool>? removed,
    Value<DateTime>? updatedAt,
    Value<String>? deviceId,
    Value<String>? originDeviceId,
    Value<bool>? downloaded,
    Value<String?>? originPlatform,
    Value<int>? rowid,
  }) {
    return GeneratedTranscriptsCompanion(
      id: id ?? this.id,
      feedUrl: feedUrl ?? this.feedUrl,
      guid: guid ?? this.guid,
      language: language ?? this.language,
      model: model ?? this.model,
      size: size ?? this.size,
      sha256: sha256 ?? this.sha256,
      createdAt: createdAt ?? this.createdAt,
      removed: removed ?? this.removed,
      updatedAt: updatedAt ?? this.updatedAt,
      deviceId: deviceId ?? this.deviceId,
      originDeviceId: originDeviceId ?? this.originDeviceId,
      downloaded: downloaded ?? this.downloaded,
      originPlatform: originPlatform ?? this.originPlatform,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (feedUrl.present) {
      map['feed_url'] = Variable<String>(feedUrl.value);
    }
    if (guid.present) {
      map['guid'] = Variable<String>(guid.value);
    }
    if (language.present) {
      map['language'] = Variable<String>(language.value);
    }
    if (model.present) {
      map['model'] = Variable<String>(model.value);
    }
    if (size.present) {
      map['size'] = Variable<int>(size.value);
    }
    if (sha256.present) {
      map['sha256'] = Variable<String>(sha256.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (removed.present) {
      map['removed'] = Variable<bool>(removed.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (deviceId.present) {
      map['device_id'] = Variable<String>(deviceId.value);
    }
    if (originDeviceId.present) {
      map['origin_device_id'] = Variable<String>(originDeviceId.value);
    }
    if (downloaded.present) {
      map['downloaded'] = Variable<bool>(downloaded.value);
    }
    if (originPlatform.present) {
      map['origin_platform'] = Variable<String>(originPlatform.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('GeneratedTranscriptsCompanion(')
          ..write('id: $id, ')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('language: $language, ')
          ..write('model: $model, ')
          ..write('size: $size, ')
          ..write('sha256: $sha256, ')
          ..write('createdAt: $createdAt, ')
          ..write('removed: $removed, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('deviceId: $deviceId, ')
          ..write('originDeviceId: $originDeviceId, ')
          ..write('downloaded: $downloaded, ')
          ..write('originPlatform: $originPlatform, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $PodcastPodrollTable extends PodcastPodroll
    with TableInfo<$PodcastPodrollTable, PodrollItemRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PodcastPodrollTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _feedUrlMeta = const VerificationMeta(
    'feedUrl',
  );
  @override
  late final GeneratedColumn<String> feedUrl = GeneratedColumn<String>(
    'feed_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _positionMeta = const VerificationMeta(
    'position',
  );
  @override
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _feedGuidMeta = const VerificationMeta(
    'feedGuid',
  );
  @override
  late final GeneratedColumn<String> feedGuid = GeneratedColumn<String>(
    'feed_guid',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _remoteFeedUrlMeta = const VerificationMeta(
    'remoteFeedUrl',
  );
  @override
  late final GeneratedColumn<String> remoteFeedUrl = GeneratedColumn<String>(
    'remote_feed_url',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _mediumMeta = const VerificationMeta('medium');
  @override
  late final GeneratedColumn<String> medium = GeneratedColumn<String>(
    'medium',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    feedUrl,
    position,
    feedGuid,
    remoteFeedUrl,
    title,
    medium,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'podcast_podroll';
  @override
  VerificationContext validateIntegrity(
    Insertable<PodrollItemRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('feed_url')) {
      context.handle(
        _feedUrlMeta,
        feedUrl.isAcceptableOrUnknown(data['feed_url']!, _feedUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_feedUrlMeta);
    }
    if (data.containsKey('position')) {
      context.handle(
        _positionMeta,
        position.isAcceptableOrUnknown(data['position']!, _positionMeta),
      );
    } else if (isInserting) {
      context.missing(_positionMeta);
    }
    if (data.containsKey('feed_guid')) {
      context.handle(
        _feedGuidMeta,
        feedGuid.isAcceptableOrUnknown(data['feed_guid']!, _feedGuidMeta),
      );
    }
    if (data.containsKey('remote_feed_url')) {
      context.handle(
        _remoteFeedUrlMeta,
        remoteFeedUrl.isAcceptableOrUnknown(
          data['remote_feed_url']!,
          _remoteFeedUrlMeta,
        ),
      );
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    }
    if (data.containsKey('medium')) {
      context.handle(
        _mediumMeta,
        medium.isAcceptableOrUnknown(data['medium']!, _mediumMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {feedUrl, position};
  @override
  PodrollItemRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PodrollItemRow(
      feedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_url'],
      )!,
      position: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position'],
      )!,
      feedGuid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_guid'],
      ),
      remoteFeedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}remote_feed_url'],
      ),
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      ),
      medium: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}medium'],
      ),
    );
  }

  @override
  $PodcastPodrollTable createAlias(String alias) {
    return $PodcastPodrollTable(attachedDatabase, alias);
  }
}

class PodrollItemRow extends DataClass implements Insertable<PodrollItemRow> {
  final String feedUrl;
  final int position;
  final String? feedGuid;

  /// The recommended feed's URL (http or https); null for a GUID-only item.
  final String? remoteFeedUrl;
  final String? title;
  final String? medium;
  const PodrollItemRow({
    required this.feedUrl,
    required this.position,
    this.feedGuid,
    this.remoteFeedUrl,
    this.title,
    this.medium,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['feed_url'] = Variable<String>(feedUrl);
    map['position'] = Variable<int>(position);
    if (!nullToAbsent || feedGuid != null) {
      map['feed_guid'] = Variable<String>(feedGuid);
    }
    if (!nullToAbsent || remoteFeedUrl != null) {
      map['remote_feed_url'] = Variable<String>(remoteFeedUrl);
    }
    if (!nullToAbsent || title != null) {
      map['title'] = Variable<String>(title);
    }
    if (!nullToAbsent || medium != null) {
      map['medium'] = Variable<String>(medium);
    }
    return map;
  }

  PodcastPodrollCompanion toCompanion(bool nullToAbsent) {
    return PodcastPodrollCompanion(
      feedUrl: Value(feedUrl),
      position: Value(position),
      feedGuid: feedGuid == null && nullToAbsent
          ? const Value.absent()
          : Value(feedGuid),
      remoteFeedUrl: remoteFeedUrl == null && nullToAbsent
          ? const Value.absent()
          : Value(remoteFeedUrl),
      title: title == null && nullToAbsent
          ? const Value.absent()
          : Value(title),
      medium: medium == null && nullToAbsent
          ? const Value.absent()
          : Value(medium),
    );
  }

  factory PodrollItemRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PodrollItemRow(
      feedUrl: serializer.fromJson<String>(json['feedUrl']),
      position: serializer.fromJson<int>(json['position']),
      feedGuid: serializer.fromJson<String?>(json['feedGuid']),
      remoteFeedUrl: serializer.fromJson<String?>(json['remoteFeedUrl']),
      title: serializer.fromJson<String?>(json['title']),
      medium: serializer.fromJson<String?>(json['medium']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'feedUrl': serializer.toJson<String>(feedUrl),
      'position': serializer.toJson<int>(position),
      'feedGuid': serializer.toJson<String?>(feedGuid),
      'remoteFeedUrl': serializer.toJson<String?>(remoteFeedUrl),
      'title': serializer.toJson<String?>(title),
      'medium': serializer.toJson<String?>(medium),
    };
  }

  PodrollItemRow copyWith({
    String? feedUrl,
    int? position,
    Value<String?> feedGuid = const Value.absent(),
    Value<String?> remoteFeedUrl = const Value.absent(),
    Value<String?> title = const Value.absent(),
    Value<String?> medium = const Value.absent(),
  }) => PodrollItemRow(
    feedUrl: feedUrl ?? this.feedUrl,
    position: position ?? this.position,
    feedGuid: feedGuid.present ? feedGuid.value : this.feedGuid,
    remoteFeedUrl: remoteFeedUrl.present
        ? remoteFeedUrl.value
        : this.remoteFeedUrl,
    title: title.present ? title.value : this.title,
    medium: medium.present ? medium.value : this.medium,
  );
  PodrollItemRow copyWithCompanion(PodcastPodrollCompanion data) {
    return PodrollItemRow(
      feedUrl: data.feedUrl.present ? data.feedUrl.value : this.feedUrl,
      position: data.position.present ? data.position.value : this.position,
      feedGuid: data.feedGuid.present ? data.feedGuid.value : this.feedGuid,
      remoteFeedUrl: data.remoteFeedUrl.present
          ? data.remoteFeedUrl.value
          : this.remoteFeedUrl,
      title: data.title.present ? data.title.value : this.title,
      medium: data.medium.present ? data.medium.value : this.medium,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PodrollItemRow(')
          ..write('feedUrl: $feedUrl, ')
          ..write('position: $position, ')
          ..write('feedGuid: $feedGuid, ')
          ..write('remoteFeedUrl: $remoteFeedUrl, ')
          ..write('title: $title, ')
          ..write('medium: $medium')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(feedUrl, position, feedGuid, remoteFeedUrl, title, medium);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PodrollItemRow &&
          other.feedUrl == this.feedUrl &&
          other.position == this.position &&
          other.feedGuid == this.feedGuid &&
          other.remoteFeedUrl == this.remoteFeedUrl &&
          other.title == this.title &&
          other.medium == this.medium);
}

class PodcastPodrollCompanion extends UpdateCompanion<PodrollItemRow> {
  final Value<String> feedUrl;
  final Value<int> position;
  final Value<String?> feedGuid;
  final Value<String?> remoteFeedUrl;
  final Value<String?> title;
  final Value<String?> medium;
  final Value<int> rowid;
  const PodcastPodrollCompanion({
    this.feedUrl = const Value.absent(),
    this.position = const Value.absent(),
    this.feedGuid = const Value.absent(),
    this.remoteFeedUrl = const Value.absent(),
    this.title = const Value.absent(),
    this.medium = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PodcastPodrollCompanion.insert({
    required String feedUrl,
    required int position,
    this.feedGuid = const Value.absent(),
    this.remoteFeedUrl = const Value.absent(),
    this.title = const Value.absent(),
    this.medium = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : feedUrl = Value(feedUrl),
       position = Value(position);
  static Insertable<PodrollItemRow> custom({
    Expression<String>? feedUrl,
    Expression<int>? position,
    Expression<String>? feedGuid,
    Expression<String>? remoteFeedUrl,
    Expression<String>? title,
    Expression<String>? medium,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (feedUrl != null) 'feed_url': feedUrl,
      if (position != null) 'position': position,
      if (feedGuid != null) 'feed_guid': feedGuid,
      if (remoteFeedUrl != null) 'remote_feed_url': remoteFeedUrl,
      if (title != null) 'title': title,
      if (medium != null) 'medium': medium,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PodcastPodrollCompanion copyWith({
    Value<String>? feedUrl,
    Value<int>? position,
    Value<String?>? feedGuid,
    Value<String?>? remoteFeedUrl,
    Value<String?>? title,
    Value<String?>? medium,
    Value<int>? rowid,
  }) {
    return PodcastPodrollCompanion(
      feedUrl: feedUrl ?? this.feedUrl,
      position: position ?? this.position,
      feedGuid: feedGuid ?? this.feedGuid,
      remoteFeedUrl: remoteFeedUrl ?? this.remoteFeedUrl,
      title: title ?? this.title,
      medium: medium ?? this.medium,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (feedUrl.present) {
      map['feed_url'] = Variable<String>(feedUrl.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (feedGuid.present) {
      map['feed_guid'] = Variable<String>(feedGuid.value);
    }
    if (remoteFeedUrl.present) {
      map['remote_feed_url'] = Variable<String>(remoteFeedUrl.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (medium.present) {
      map['medium'] = Variable<String>(medium.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PodcastPodrollCompanion(')
          ..write('feedUrl: $feedUrl, ')
          ..write('position: $position, ')
          ..write('feedGuid: $feedGuid, ')
          ..write('remoteFeedUrl: $remoteFeedUrl, ')
          ..write('title: $title, ')
          ..write('medium: $medium, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $PodcastPeopleTable extends PodcastPeople
    with TableInfo<$PodcastPeopleTable, PersonRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PodcastPeopleTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _feedUrlMeta = const VerificationMeta(
    'feedUrl',
  );
  @override
  late final GeneratedColumn<String> feedUrl = GeneratedColumn<String>(
    'feed_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _guidMeta = const VerificationMeta('guid');
  @override
  late final GeneratedColumn<String> guid = GeneratedColumn<String>(
    'guid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _positionMeta = const VerificationMeta(
    'position',
  );
  @override
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameKeyMeta = const VerificationMeta(
    'nameKey',
  );
  @override
  late final GeneratedColumn<String> nameKey = GeneratedColumn<String>(
    'name_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _roleMeta = const VerificationMeta('role');
  @override
  late final GeneratedColumn<String> role = GeneratedColumn<String>(
    'role',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _personGroupMeta = const VerificationMeta(
    'personGroup',
  );
  @override
  late final GeneratedColumn<String> personGroup = GeneratedColumn<String>(
    'person_group',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _imageUrlMeta = const VerificationMeta(
    'imageUrl',
  );
  @override
  late final GeneratedColumn<String> imageUrl = GeneratedColumn<String>(
    'image_url',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _hrefMeta = const VerificationMeta('href');
  @override
  late final GeneratedColumn<String> href = GeneratedColumn<String>(
    'href',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    feedUrl,
    guid,
    position,
    name,
    nameKey,
    role,
    personGroup,
    imageUrl,
    href,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'podcast_people';
  @override
  VerificationContext validateIntegrity(
    Insertable<PersonRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('feed_url')) {
      context.handle(
        _feedUrlMeta,
        feedUrl.isAcceptableOrUnknown(data['feed_url']!, _feedUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_feedUrlMeta);
    }
    if (data.containsKey('guid')) {
      context.handle(
        _guidMeta,
        guid.isAcceptableOrUnknown(data['guid']!, _guidMeta),
      );
    }
    if (data.containsKey('position')) {
      context.handle(
        _positionMeta,
        position.isAcceptableOrUnknown(data['position']!, _positionMeta),
      );
    } else if (isInserting) {
      context.missing(_positionMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('name_key')) {
      context.handle(
        _nameKeyMeta,
        nameKey.isAcceptableOrUnknown(data['name_key']!, _nameKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_nameKeyMeta);
    }
    if (data.containsKey('role')) {
      context.handle(
        _roleMeta,
        role.isAcceptableOrUnknown(data['role']!, _roleMeta),
      );
    } else if (isInserting) {
      context.missing(_roleMeta);
    }
    if (data.containsKey('person_group')) {
      context.handle(
        _personGroupMeta,
        personGroup.isAcceptableOrUnknown(
          data['person_group']!,
          _personGroupMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_personGroupMeta);
    }
    if (data.containsKey('image_url')) {
      context.handle(
        _imageUrlMeta,
        imageUrl.isAcceptableOrUnknown(data['image_url']!, _imageUrlMeta),
      );
    }
    if (data.containsKey('href')) {
      context.handle(
        _hrefMeta,
        href.isAcceptableOrUnknown(data['href']!, _hrefMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {feedUrl, guid, position};
  @override
  PersonRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PersonRow(
      feedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_url'],
      )!,
      guid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}guid'],
      )!,
      position: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      nameKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name_key'],
      )!,
      role: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}role'],
      )!,
      personGroup: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}person_group'],
      )!,
      imageUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}image_url'],
      ),
      href: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}href'],
      ),
    );
  }

  @override
  $PodcastPeopleTable createAlias(String alias) {
    return $PodcastPeopleTable(attachedDatabase, alias);
  }
}

class PersonRow extends DataClass implements Insertable<PersonRow> {
  final String feedUrl;
  final String guid;
  final int position;
  final String name;
  final String nameKey;
  final String role;
  final String personGroup;
  final String? imageUrl;
  final String? href;
  const PersonRow({
    required this.feedUrl,
    required this.guid,
    required this.position,
    required this.name,
    required this.nameKey,
    required this.role,
    required this.personGroup,
    this.imageUrl,
    this.href,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['feed_url'] = Variable<String>(feedUrl);
    map['guid'] = Variable<String>(guid);
    map['position'] = Variable<int>(position);
    map['name'] = Variable<String>(name);
    map['name_key'] = Variable<String>(nameKey);
    map['role'] = Variable<String>(role);
    map['person_group'] = Variable<String>(personGroup);
    if (!nullToAbsent || imageUrl != null) {
      map['image_url'] = Variable<String>(imageUrl);
    }
    if (!nullToAbsent || href != null) {
      map['href'] = Variable<String>(href);
    }
    return map;
  }

  PodcastPeopleCompanion toCompanion(bool nullToAbsent) {
    return PodcastPeopleCompanion(
      feedUrl: Value(feedUrl),
      guid: Value(guid),
      position: Value(position),
      name: Value(name),
      nameKey: Value(nameKey),
      role: Value(role),
      personGroup: Value(personGroup),
      imageUrl: imageUrl == null && nullToAbsent
          ? const Value.absent()
          : Value(imageUrl),
      href: href == null && nullToAbsent ? const Value.absent() : Value(href),
    );
  }

  factory PersonRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PersonRow(
      feedUrl: serializer.fromJson<String>(json['feedUrl']),
      guid: serializer.fromJson<String>(json['guid']),
      position: serializer.fromJson<int>(json['position']),
      name: serializer.fromJson<String>(json['name']),
      nameKey: serializer.fromJson<String>(json['nameKey']),
      role: serializer.fromJson<String>(json['role']),
      personGroup: serializer.fromJson<String>(json['personGroup']),
      imageUrl: serializer.fromJson<String?>(json['imageUrl']),
      href: serializer.fromJson<String?>(json['href']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'feedUrl': serializer.toJson<String>(feedUrl),
      'guid': serializer.toJson<String>(guid),
      'position': serializer.toJson<int>(position),
      'name': serializer.toJson<String>(name),
      'nameKey': serializer.toJson<String>(nameKey),
      'role': serializer.toJson<String>(role),
      'personGroup': serializer.toJson<String>(personGroup),
      'imageUrl': serializer.toJson<String?>(imageUrl),
      'href': serializer.toJson<String?>(href),
    };
  }

  PersonRow copyWith({
    String? feedUrl,
    String? guid,
    int? position,
    String? name,
    String? nameKey,
    String? role,
    String? personGroup,
    Value<String?> imageUrl = const Value.absent(),
    Value<String?> href = const Value.absent(),
  }) => PersonRow(
    feedUrl: feedUrl ?? this.feedUrl,
    guid: guid ?? this.guid,
    position: position ?? this.position,
    name: name ?? this.name,
    nameKey: nameKey ?? this.nameKey,
    role: role ?? this.role,
    personGroup: personGroup ?? this.personGroup,
    imageUrl: imageUrl.present ? imageUrl.value : this.imageUrl,
    href: href.present ? href.value : this.href,
  );
  PersonRow copyWithCompanion(PodcastPeopleCompanion data) {
    return PersonRow(
      feedUrl: data.feedUrl.present ? data.feedUrl.value : this.feedUrl,
      guid: data.guid.present ? data.guid.value : this.guid,
      position: data.position.present ? data.position.value : this.position,
      name: data.name.present ? data.name.value : this.name,
      nameKey: data.nameKey.present ? data.nameKey.value : this.nameKey,
      role: data.role.present ? data.role.value : this.role,
      personGroup: data.personGroup.present
          ? data.personGroup.value
          : this.personGroup,
      imageUrl: data.imageUrl.present ? data.imageUrl.value : this.imageUrl,
      href: data.href.present ? data.href.value : this.href,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PersonRow(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('position: $position, ')
          ..write('name: $name, ')
          ..write('nameKey: $nameKey, ')
          ..write('role: $role, ')
          ..write('personGroup: $personGroup, ')
          ..write('imageUrl: $imageUrl, ')
          ..write('href: $href')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    feedUrl,
    guid,
    position,
    name,
    nameKey,
    role,
    personGroup,
    imageUrl,
    href,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PersonRow &&
          other.feedUrl == this.feedUrl &&
          other.guid == this.guid &&
          other.position == this.position &&
          other.name == this.name &&
          other.nameKey == this.nameKey &&
          other.role == this.role &&
          other.personGroup == this.personGroup &&
          other.imageUrl == this.imageUrl &&
          other.href == this.href);
}

class PodcastPeopleCompanion extends UpdateCompanion<PersonRow> {
  final Value<String> feedUrl;
  final Value<String> guid;
  final Value<int> position;
  final Value<String> name;
  final Value<String> nameKey;
  final Value<String> role;
  final Value<String> personGroup;
  final Value<String?> imageUrl;
  final Value<String?> href;
  final Value<int> rowid;
  const PodcastPeopleCompanion({
    this.feedUrl = const Value.absent(),
    this.guid = const Value.absent(),
    this.position = const Value.absent(),
    this.name = const Value.absent(),
    this.nameKey = const Value.absent(),
    this.role = const Value.absent(),
    this.personGroup = const Value.absent(),
    this.imageUrl = const Value.absent(),
    this.href = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PodcastPeopleCompanion.insert({
    required String feedUrl,
    this.guid = const Value.absent(),
    required int position,
    required String name,
    required String nameKey,
    required String role,
    required String personGroup,
    this.imageUrl = const Value.absent(),
    this.href = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : feedUrl = Value(feedUrl),
       position = Value(position),
       name = Value(name),
       nameKey = Value(nameKey),
       role = Value(role),
       personGroup = Value(personGroup);
  static Insertable<PersonRow> custom({
    Expression<String>? feedUrl,
    Expression<String>? guid,
    Expression<int>? position,
    Expression<String>? name,
    Expression<String>? nameKey,
    Expression<String>? role,
    Expression<String>? personGroup,
    Expression<String>? imageUrl,
    Expression<String>? href,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (feedUrl != null) 'feed_url': feedUrl,
      if (guid != null) 'guid': guid,
      if (position != null) 'position': position,
      if (name != null) 'name': name,
      if (nameKey != null) 'name_key': nameKey,
      if (role != null) 'role': role,
      if (personGroup != null) 'person_group': personGroup,
      if (imageUrl != null) 'image_url': imageUrl,
      if (href != null) 'href': href,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PodcastPeopleCompanion copyWith({
    Value<String>? feedUrl,
    Value<String>? guid,
    Value<int>? position,
    Value<String>? name,
    Value<String>? nameKey,
    Value<String>? role,
    Value<String>? personGroup,
    Value<String?>? imageUrl,
    Value<String?>? href,
    Value<int>? rowid,
  }) {
    return PodcastPeopleCompanion(
      feedUrl: feedUrl ?? this.feedUrl,
      guid: guid ?? this.guid,
      position: position ?? this.position,
      name: name ?? this.name,
      nameKey: nameKey ?? this.nameKey,
      role: role ?? this.role,
      personGroup: personGroup ?? this.personGroup,
      imageUrl: imageUrl ?? this.imageUrl,
      href: href ?? this.href,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (feedUrl.present) {
      map['feed_url'] = Variable<String>(feedUrl.value);
    }
    if (guid.present) {
      map['guid'] = Variable<String>(guid.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (nameKey.present) {
      map['name_key'] = Variable<String>(nameKey.value);
    }
    if (role.present) {
      map['role'] = Variable<String>(role.value);
    }
    if (personGroup.present) {
      map['person_group'] = Variable<String>(personGroup.value);
    }
    if (imageUrl.present) {
      map['image_url'] = Variable<String>(imageUrl.value);
    }
    if (href.present) {
      map['href'] = Variable<String>(href.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PodcastPeopleCompanion(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('position: $position, ')
          ..write('name: $name, ')
          ..write('nameKey: $nameKey, ')
          ..write('role: $role, ')
          ..write('personGroup: $personGroup, ')
          ..write('imageUrl: $imageUrl, ')
          ..write('href: $href, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $EpisodeSoundbitesTable extends EpisodeSoundbites
    with TableInfo<$EpisodeSoundbitesTable, SoundbiteRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $EpisodeSoundbitesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _feedUrlMeta = const VerificationMeta(
    'feedUrl',
  );
  @override
  late final GeneratedColumn<String> feedUrl = GeneratedColumn<String>(
    'feed_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _guidMeta = const VerificationMeta('guid');
  @override
  late final GeneratedColumn<String> guid = GeneratedColumn<String>(
    'guid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _positionMeta = const VerificationMeta(
    'position',
  );
  @override
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _startMsMeta = const VerificationMeta(
    'startMs',
  );
  @override
  late final GeneratedColumn<int> startMs = GeneratedColumn<int>(
    'start_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _durationMsMeta = const VerificationMeta(
    'durationMs',
  );
  @override
  late final GeneratedColumn<int> durationMs = GeneratedColumn<int>(
    'duration_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    feedUrl,
    guid,
    position,
    startMs,
    durationMs,
    title,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'episode_soundbites';
  @override
  VerificationContext validateIntegrity(
    Insertable<SoundbiteRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('feed_url')) {
      context.handle(
        _feedUrlMeta,
        feedUrl.isAcceptableOrUnknown(data['feed_url']!, _feedUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_feedUrlMeta);
    }
    if (data.containsKey('guid')) {
      context.handle(
        _guidMeta,
        guid.isAcceptableOrUnknown(data['guid']!, _guidMeta),
      );
    } else if (isInserting) {
      context.missing(_guidMeta);
    }
    if (data.containsKey('position')) {
      context.handle(
        _positionMeta,
        position.isAcceptableOrUnknown(data['position']!, _positionMeta),
      );
    } else if (isInserting) {
      context.missing(_positionMeta);
    }
    if (data.containsKey('start_ms')) {
      context.handle(
        _startMsMeta,
        startMs.isAcceptableOrUnknown(data['start_ms']!, _startMsMeta),
      );
    } else if (isInserting) {
      context.missing(_startMsMeta);
    }
    if (data.containsKey('duration_ms')) {
      context.handle(
        _durationMsMeta,
        durationMs.isAcceptableOrUnknown(data['duration_ms']!, _durationMsMeta),
      );
    } else if (isInserting) {
      context.missing(_durationMsMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {feedUrl, guid, position};
  @override
  SoundbiteRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SoundbiteRow(
      feedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_url'],
      )!,
      guid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}guid'],
      )!,
      position: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position'],
      )!,
      startMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}start_ms'],
      )!,
      durationMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}duration_ms'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      ),
    );
  }

  @override
  $EpisodeSoundbitesTable createAlias(String alias) {
    return $EpisodeSoundbitesTable(attachedDatabase, alias);
  }
}

class SoundbiteRow extends DataClass implements Insertable<SoundbiteRow> {
  final String feedUrl;
  final String guid;
  final int position;
  final int startMs;
  final int durationMs;
  final String? title;
  const SoundbiteRow({
    required this.feedUrl,
    required this.guid,
    required this.position,
    required this.startMs,
    required this.durationMs,
    this.title,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['feed_url'] = Variable<String>(feedUrl);
    map['guid'] = Variable<String>(guid);
    map['position'] = Variable<int>(position);
    map['start_ms'] = Variable<int>(startMs);
    map['duration_ms'] = Variable<int>(durationMs);
    if (!nullToAbsent || title != null) {
      map['title'] = Variable<String>(title);
    }
    return map;
  }

  EpisodeSoundbitesCompanion toCompanion(bool nullToAbsent) {
    return EpisodeSoundbitesCompanion(
      feedUrl: Value(feedUrl),
      guid: Value(guid),
      position: Value(position),
      startMs: Value(startMs),
      durationMs: Value(durationMs),
      title: title == null && nullToAbsent
          ? const Value.absent()
          : Value(title),
    );
  }

  factory SoundbiteRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SoundbiteRow(
      feedUrl: serializer.fromJson<String>(json['feedUrl']),
      guid: serializer.fromJson<String>(json['guid']),
      position: serializer.fromJson<int>(json['position']),
      startMs: serializer.fromJson<int>(json['startMs']),
      durationMs: serializer.fromJson<int>(json['durationMs']),
      title: serializer.fromJson<String?>(json['title']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'feedUrl': serializer.toJson<String>(feedUrl),
      'guid': serializer.toJson<String>(guid),
      'position': serializer.toJson<int>(position),
      'startMs': serializer.toJson<int>(startMs),
      'durationMs': serializer.toJson<int>(durationMs),
      'title': serializer.toJson<String?>(title),
    };
  }

  SoundbiteRow copyWith({
    String? feedUrl,
    String? guid,
    int? position,
    int? startMs,
    int? durationMs,
    Value<String?> title = const Value.absent(),
  }) => SoundbiteRow(
    feedUrl: feedUrl ?? this.feedUrl,
    guid: guid ?? this.guid,
    position: position ?? this.position,
    startMs: startMs ?? this.startMs,
    durationMs: durationMs ?? this.durationMs,
    title: title.present ? title.value : this.title,
  );
  SoundbiteRow copyWithCompanion(EpisodeSoundbitesCompanion data) {
    return SoundbiteRow(
      feedUrl: data.feedUrl.present ? data.feedUrl.value : this.feedUrl,
      guid: data.guid.present ? data.guid.value : this.guid,
      position: data.position.present ? data.position.value : this.position,
      startMs: data.startMs.present ? data.startMs.value : this.startMs,
      durationMs: data.durationMs.present
          ? data.durationMs.value
          : this.durationMs,
      title: data.title.present ? data.title.value : this.title,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SoundbiteRow(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('position: $position, ')
          ..write('startMs: $startMs, ')
          ..write('durationMs: $durationMs, ')
          ..write('title: $title')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(feedUrl, guid, position, startMs, durationMs, title);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SoundbiteRow &&
          other.feedUrl == this.feedUrl &&
          other.guid == this.guid &&
          other.position == this.position &&
          other.startMs == this.startMs &&
          other.durationMs == this.durationMs &&
          other.title == this.title);
}

class EpisodeSoundbitesCompanion extends UpdateCompanion<SoundbiteRow> {
  final Value<String> feedUrl;
  final Value<String> guid;
  final Value<int> position;
  final Value<int> startMs;
  final Value<int> durationMs;
  final Value<String?> title;
  final Value<int> rowid;
  const EpisodeSoundbitesCompanion({
    this.feedUrl = const Value.absent(),
    this.guid = const Value.absent(),
    this.position = const Value.absent(),
    this.startMs = const Value.absent(),
    this.durationMs = const Value.absent(),
    this.title = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  EpisodeSoundbitesCompanion.insert({
    required String feedUrl,
    required String guid,
    required int position,
    required int startMs,
    required int durationMs,
    this.title = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : feedUrl = Value(feedUrl),
       guid = Value(guid),
       position = Value(position),
       startMs = Value(startMs),
       durationMs = Value(durationMs);
  static Insertable<SoundbiteRow> custom({
    Expression<String>? feedUrl,
    Expression<String>? guid,
    Expression<int>? position,
    Expression<int>? startMs,
    Expression<int>? durationMs,
    Expression<String>? title,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (feedUrl != null) 'feed_url': feedUrl,
      if (guid != null) 'guid': guid,
      if (position != null) 'position': position,
      if (startMs != null) 'start_ms': startMs,
      if (durationMs != null) 'duration_ms': durationMs,
      if (title != null) 'title': title,
      if (rowid != null) 'rowid': rowid,
    });
  }

  EpisodeSoundbitesCompanion copyWith({
    Value<String>? feedUrl,
    Value<String>? guid,
    Value<int>? position,
    Value<int>? startMs,
    Value<int>? durationMs,
    Value<String?>? title,
    Value<int>? rowid,
  }) {
    return EpisodeSoundbitesCompanion(
      feedUrl: feedUrl ?? this.feedUrl,
      guid: guid ?? this.guid,
      position: position ?? this.position,
      startMs: startMs ?? this.startMs,
      durationMs: durationMs ?? this.durationMs,
      title: title ?? this.title,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (feedUrl.present) {
      map['feed_url'] = Variable<String>(feedUrl.value);
    }
    if (guid.present) {
      map['guid'] = Variable<String>(guid.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (startMs.present) {
      map['start_ms'] = Variable<int>(startMs.value);
    }
    if (durationMs.present) {
      map['duration_ms'] = Variable<int>(durationMs.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('EpisodeSoundbitesCompanion(')
          ..write('feedUrl: $feedUrl, ')
          ..write('guid: $guid, ')
          ..write('position: $position, ')
          ..write('startMs: $startMs, ')
          ..write('durationMs: $durationMs, ')
          ..write('title: $title, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $PodcastCategoriesTable extends PodcastCategories
    with TableInfo<$PodcastCategoriesTable, FeedCategoryRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PodcastCategoriesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _feedUrlMeta = const VerificationMeta(
    'feedUrl',
  );
  @override
  late final GeneratedColumn<String> feedUrl = GeneratedColumn<String>(
    'feed_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _positionMeta = const VerificationMeta(
    'position',
  );
  @override
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [feedUrl, position, name];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'podcast_categories';
  @override
  VerificationContext validateIntegrity(
    Insertable<FeedCategoryRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('feed_url')) {
      context.handle(
        _feedUrlMeta,
        feedUrl.isAcceptableOrUnknown(data['feed_url']!, _feedUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_feedUrlMeta);
    }
    if (data.containsKey('position')) {
      context.handle(
        _positionMeta,
        position.isAcceptableOrUnknown(data['position']!, _positionMeta),
      );
    } else if (isInserting) {
      context.missing(_positionMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {feedUrl, position};
  @override
  FeedCategoryRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return FeedCategoryRow(
      feedUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}feed_url'],
      )!,
      position: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
    );
  }

  @override
  $PodcastCategoriesTable createAlias(String alias) {
    return $PodcastCategoriesTable(attachedDatabase, alias);
  }
}

class FeedCategoryRow extends DataClass implements Insertable<FeedCategoryRow> {
  final String feedUrl;
  final int position;
  final String name;
  const FeedCategoryRow({
    required this.feedUrl,
    required this.position,
    required this.name,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['feed_url'] = Variable<String>(feedUrl);
    map['position'] = Variable<int>(position);
    map['name'] = Variable<String>(name);
    return map;
  }

  PodcastCategoriesCompanion toCompanion(bool nullToAbsent) {
    return PodcastCategoriesCompanion(
      feedUrl: Value(feedUrl),
      position: Value(position),
      name: Value(name),
    );
  }

  factory FeedCategoryRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return FeedCategoryRow(
      feedUrl: serializer.fromJson<String>(json['feedUrl']),
      position: serializer.fromJson<int>(json['position']),
      name: serializer.fromJson<String>(json['name']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'feedUrl': serializer.toJson<String>(feedUrl),
      'position': serializer.toJson<int>(position),
      'name': serializer.toJson<String>(name),
    };
  }

  FeedCategoryRow copyWith({String? feedUrl, int? position, String? name}) =>
      FeedCategoryRow(
        feedUrl: feedUrl ?? this.feedUrl,
        position: position ?? this.position,
        name: name ?? this.name,
      );
  FeedCategoryRow copyWithCompanion(PodcastCategoriesCompanion data) {
    return FeedCategoryRow(
      feedUrl: data.feedUrl.present ? data.feedUrl.value : this.feedUrl,
      position: data.position.present ? data.position.value : this.position,
      name: data.name.present ? data.name.value : this.name,
    );
  }

  @override
  String toString() {
    return (StringBuffer('FeedCategoryRow(')
          ..write('feedUrl: $feedUrl, ')
          ..write('position: $position, ')
          ..write('name: $name')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(feedUrl, position, name);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is FeedCategoryRow &&
          other.feedUrl == this.feedUrl &&
          other.position == this.position &&
          other.name == this.name);
}

class PodcastCategoriesCompanion extends UpdateCompanion<FeedCategoryRow> {
  final Value<String> feedUrl;
  final Value<int> position;
  final Value<String> name;
  final Value<int> rowid;
  const PodcastCategoriesCompanion({
    this.feedUrl = const Value.absent(),
    this.position = const Value.absent(),
    this.name = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PodcastCategoriesCompanion.insert({
    required String feedUrl,
    required int position,
    required String name,
    this.rowid = const Value.absent(),
  }) : feedUrl = Value(feedUrl),
       position = Value(position),
       name = Value(name);
  static Insertable<FeedCategoryRow> custom({
    Expression<String>? feedUrl,
    Expression<int>? position,
    Expression<String>? name,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (feedUrl != null) 'feed_url': feedUrl,
      if (position != null) 'position': position,
      if (name != null) 'name': name,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PodcastCategoriesCompanion copyWith({
    Value<String>? feedUrl,
    Value<int>? position,
    Value<String>? name,
    Value<int>? rowid,
  }) {
    return PodcastCategoriesCompanion(
      feedUrl: feedUrl ?? this.feedUrl,
      position: position ?? this.position,
      name: name ?? this.name,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (feedUrl.present) {
      map['feed_url'] = Variable<String>(feedUrl.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PodcastCategoriesCompanion(')
          ..write('feedUrl: $feedUrl, ')
          ..write('position: $position, ')
          ..write('name: $name, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final TranscriptLines transcriptLines = TranscriptLines(this);
  late final Index transcriptLinesEpisode = Index(
    'transcript_lines_episode',
    'CREATE INDEX transcript_lines_episode ON transcript_lines (feed_url, guid)',
  );
  late final TranscriptSearch transcriptSearch = TranscriptSearch(this);
  late final Trigger transcriptLinesInsert = Trigger(
    'CREATE TRIGGER transcript_lines_insert AFTER INSERT ON transcript_lines BEGIN INSERT INTO transcript_search ("rowid", text) VALUES (new.id, new.text);END',
    'transcript_lines_insert',
  );
  late final Trigger transcriptLinesDelete = Trigger(
    'CREATE TRIGGER transcript_lines_delete AFTER DELETE ON transcript_lines BEGIN INSERT INTO transcript_search (transcript_search, "rowid", text) VALUES (\'delete\', old.id, old.text);END',
    'transcript_lines_delete',
  );
  late final TranscriptIndexed transcriptIndexed = TranscriptIndexed(this);
  late final EpisodeSearch episodeSearch = EpisodeSearch(this);
  late final $PodcastsTable podcasts = $PodcastsTable(this);
  late final $EpisodesTable episodes = $EpisodesTable(this);
  late final $EpisodeStatesTable episodeStates = $EpisodeStatesTable(this);
  late final $SettingsTable settings = $SettingsTable(this);
  late final $QueueItemsTable queueItems = $QueueItemsTable(this);
  late final $QueueMetaTable queueMeta = $QueueMetaTable(this);
  late final $DownloadsTable downloads = $DownloadsTable(this);
  late final $PodcastDownloadSettingsTable podcastDownloadSettings =
      $PodcastDownloadSettingsTable(this);
  late final $AutoDownloadDecisionsTable autoDownloadDecisions =
      $AutoDownloadDecisionsTable(this);
  late final $SyncOutboxTable syncOutbox = $SyncOutboxTable(this);
  late final $SettingStampsTable settingStamps = $SettingStampsTable(this);
  late final $SyncQueueRetainedTable syncQueueRetained =
      $SyncQueueRetainedTable(this);
  late final $PodcastPlaybackSettingsTable podcastPlaybackSettings =
      $PodcastPlaybackSettingsTable(this);
  late final $ListeningHistoryTable listeningHistory = $ListeningHistoryTable(
    this,
  );
  late final $ListeningStatsTable listeningStats = $ListeningStatsTable(this);
  late final $EpisodeArchiveTable episodeArchive = $EpisodeArchiveTable(this);
  late final $SmartListsTable smartLists = $SmartListsTable(this);
  late final $BookmarksTable bookmarks = $BookmarksTable(this);
  late final $FoldersTable folders = $FoldersTable(this);
  late final $PodcastFoldersTable podcastFolders = $PodcastFoldersTable(this);
  late final $PodcastEpisodeSortsTable podcastEpisodeSorts =
      $PodcastEpisodeSortsTable(this);
  late final $RadioFavouritesTable radioFavourites = $RadioFavouritesTable(
    this,
  );
  late final $LocalFilesTable localFiles = $LocalFilesTable(this);
  late final $GeneratedTranscriptsTable generatedTranscripts =
      $GeneratedTranscriptsTable(this);
  late final $PodcastPodrollTable podcastPodroll = $PodcastPodrollTable(this);
  late final $PodcastPeopleTable podcastPeople = $PodcastPeopleTable(this);
  late final $EpisodeSoundbitesTable episodeSoundbites =
      $EpisodeSoundbitesTable(this);
  late final $PodcastCategoriesTable podcastCategories =
      $PodcastCategoriesTable(this);
  late final Index personNameKey = Index(
    'person_name_key',
    'CREATE INDEX person_name_key ON podcast_people (name_key)',
  );
  late final Index personHref = Index(
    'person_href',
    'CREATE INDEX person_href ON podcast_people (href)',
  );
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    transcriptLines,
    transcriptLinesEpisode,
    transcriptSearch,
    transcriptLinesInsert,
    transcriptLinesDelete,
    transcriptIndexed,
    episodeSearch,
    podcasts,
    episodes,
    episodeStates,
    settings,
    queueItems,
    queueMeta,
    downloads,
    podcastDownloadSettings,
    autoDownloadDecisions,
    syncOutbox,
    settingStamps,
    syncQueueRetained,
    podcastPlaybackSettings,
    listeningHistory,
    listeningStats,
    episodeArchive,
    smartLists,
    bookmarks,
    folders,
    podcastFolders,
    podcastEpisodeSorts,
    radioFavourites,
    localFiles,
    generatedTranscripts,
    podcastPodroll,
    podcastPeople,
    episodeSoundbites,
    podcastCategories,
    personNameKey,
    personHref,
  ];
  @override
  StreamQueryUpdateRules get streamUpdateRules => const StreamQueryUpdateRules([
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'transcript_lines',
        limitUpdateKind: UpdateKind.insert,
      ),
      result: [TableUpdate('transcript_search', kind: UpdateKind.insert)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'transcript_lines',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('transcript_search', kind: UpdateKind.insert)],
    ),
  ]);
  @override
  DriftDatabaseOptions get options =>
      const DriftDatabaseOptions(storeDateTimeAsText: true);
}

typedef $TranscriptLinesCreateCompanionBuilder =
    TranscriptLinesCompanion Function({
      Value<int> id,
      required String feedUrl,
      required String guid,
      Value<int?> startMs,
      required String text$,
    });
typedef $TranscriptLinesUpdateCompanionBuilder =
    TranscriptLinesCompanion Function({
      Value<int> id,
      Value<String> feedUrl,
      Value<String> guid,
      Value<int?> startMs,
      Value<String> text$,
    });

class $TranscriptLinesFilterComposer
    extends Composer<_$AppDatabase, TranscriptLines> {
  $TranscriptLinesFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get startMs => $composableBuilder(
    column: $table.startMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get text$ => $composableBuilder(
    column: $table.text$,
    builder: (column) => ColumnFilters(column),
  );
}

class $TranscriptLinesOrderingComposer
    extends Composer<_$AppDatabase, TranscriptLines> {
  $TranscriptLinesOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get startMs => $composableBuilder(
    column: $table.startMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get text$ => $composableBuilder(
    column: $table.text$,
    builder: (column) => ColumnOrderings(column),
  );
}

class $TranscriptLinesAnnotationComposer
    extends Composer<_$AppDatabase, TranscriptLines> {
  $TranscriptLinesAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get feedUrl =>
      $composableBuilder(column: $table.feedUrl, builder: (column) => column);

  GeneratedColumn<String> get guid =>
      $composableBuilder(column: $table.guid, builder: (column) => column);

  GeneratedColumn<int> get startMs =>
      $composableBuilder(column: $table.startMs, builder: (column) => column);

  GeneratedColumn<String> get text$ =>
      $composableBuilder(column: $table.text$, builder: (column) => column);
}

class $TranscriptLinesTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          TranscriptLines,
          TranscriptLineRow,
          $TranscriptLinesFilterComposer,
          $TranscriptLinesOrderingComposer,
          $TranscriptLinesAnnotationComposer,
          $TranscriptLinesCreateCompanionBuilder,
          $TranscriptLinesUpdateCompanionBuilder,
          (
            TranscriptLineRow,
            BaseReferences<_$AppDatabase, TranscriptLines, TranscriptLineRow>,
          ),
          TranscriptLineRow,
          PrefetchHooks Function()
        > {
  $TranscriptLinesTableManager(_$AppDatabase db, TranscriptLines table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $TranscriptLinesFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $TranscriptLinesOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $TranscriptLinesAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> feedUrl = const Value.absent(),
                Value<String> guid = const Value.absent(),
                Value<int?> startMs = const Value.absent(),
                Value<String> text$ = const Value.absent(),
              }) => TranscriptLinesCompanion(
                id: id,
                feedUrl: feedUrl,
                guid: guid,
                startMs: startMs,
                text$: text$,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String feedUrl,
                required String guid,
                Value<int?> startMs = const Value.absent(),
                required String text$,
              }) => TranscriptLinesCompanion.insert(
                id: id,
                feedUrl: feedUrl,
                guid: guid,
                startMs: startMs,
                text$: text$,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<TranscriptLines, TranscriptLineRow>(table),
                  BaseReferences<
                    _$AppDatabase,
                    TranscriptLines,
                    TranscriptLineRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $TranscriptLinesProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      TranscriptLines,
      TranscriptLineRow,
      $TranscriptLinesFilterComposer,
      $TranscriptLinesOrderingComposer,
      $TranscriptLinesAnnotationComposer,
      $TranscriptLinesCreateCompanionBuilder,
      $TranscriptLinesUpdateCompanionBuilder,
      (
        TranscriptLineRow,
        BaseReferences<_$AppDatabase, TranscriptLines, TranscriptLineRow>,
      ),
      TranscriptLineRow,
      PrefetchHooks Function()
    >;
typedef $TranscriptSearchCreateCompanionBuilder =
    TranscriptSearchCompanion Function({
      required String text$,
      Value<int> rowid,
    });
typedef $TranscriptSearchUpdateCompanionBuilder =
    TranscriptSearchCompanion Function({Value<String> text$, Value<int> rowid});

class $TranscriptSearchFilterComposer
    extends Composer<_$AppDatabase, TranscriptSearch> {
  $TranscriptSearchFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get text$ => $composableBuilder(
    column: $table.text$,
    builder: (column) => ColumnFilters(column),
  );
}

class $TranscriptSearchOrderingComposer
    extends Composer<_$AppDatabase, TranscriptSearch> {
  $TranscriptSearchOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get text$ => $composableBuilder(
    column: $table.text$,
    builder: (column) => ColumnOrderings(column),
  );
}

class $TranscriptSearchAnnotationComposer
    extends Composer<_$AppDatabase, TranscriptSearch> {
  $TranscriptSearchAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get text$ =>
      $composableBuilder(column: $table.text$, builder: (column) => column);
}

class $TranscriptSearchTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          TranscriptSearch,
          TranscriptSearchData,
          $TranscriptSearchFilterComposer,
          $TranscriptSearchOrderingComposer,
          $TranscriptSearchAnnotationComposer,
          $TranscriptSearchCreateCompanionBuilder,
          $TranscriptSearchUpdateCompanionBuilder,
          (
            TranscriptSearchData,
            BaseReferences<
              _$AppDatabase,
              TranscriptSearch,
              TranscriptSearchData
            >,
          ),
          TranscriptSearchData,
          PrefetchHooks Function()
        > {
  $TranscriptSearchTableManager(_$AppDatabase db, TranscriptSearch table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $TranscriptSearchFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $TranscriptSearchOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $TranscriptSearchAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> text$ = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) => TranscriptSearchCompanion(text$: text$, rowid: rowid),
          createCompanionCallback: ({
            required String text$,
            Value<int> rowid = const Value.absent(),
          }) => TranscriptSearchCompanion.insert(text$: text$, rowid: rowid),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<TranscriptSearch, TranscriptSearchData>(table),
                  BaseReferences<
                    _$AppDatabase,
                    TranscriptSearch,
                    TranscriptSearchData
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $TranscriptSearchProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      TranscriptSearch,
      TranscriptSearchData,
      $TranscriptSearchFilterComposer,
      $TranscriptSearchOrderingComposer,
      $TranscriptSearchAnnotationComposer,
      $TranscriptSearchCreateCompanionBuilder,
      $TranscriptSearchUpdateCompanionBuilder,
      (
        TranscriptSearchData,
        BaseReferences<_$AppDatabase, TranscriptSearch, TranscriptSearchData>,
      ),
      TranscriptSearchData,
      PrefetchHooks Function()
    >;
typedef $TranscriptIndexedCreateCompanionBuilder =
    TranscriptIndexedCompanion Function({
      required String feedUrl,
      required String guid,
      required String source,
      required int lineCount,
      required String fileStamp,
    });
typedef $TranscriptIndexedUpdateCompanionBuilder =
    TranscriptIndexedCompanion Function({
      Value<String> feedUrl,
      Value<String> guid,
      Value<String> source,
      Value<int> lineCount,
      Value<String> fileStamp,
    });

class $TranscriptIndexedFilterComposer
    extends Composer<_$AppDatabase, TranscriptIndexed> {
  $TranscriptIndexedFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get source => $composableBuilder(
    column: $table.source,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lineCount => $composableBuilder(
    column: $table.lineCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get fileStamp => $composableBuilder(
    column: $table.fileStamp,
    builder: (column) => ColumnFilters(column),
  );
}

class $TranscriptIndexedOrderingComposer
    extends Composer<_$AppDatabase, TranscriptIndexed> {
  $TranscriptIndexedOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get source => $composableBuilder(
    column: $table.source,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lineCount => $composableBuilder(
    column: $table.lineCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get fileStamp => $composableBuilder(
    column: $table.fileStamp,
    builder: (column) => ColumnOrderings(column),
  );
}

class $TranscriptIndexedAnnotationComposer
    extends Composer<_$AppDatabase, TranscriptIndexed> {
  $TranscriptIndexedAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get feedUrl =>
      $composableBuilder(column: $table.feedUrl, builder: (column) => column);

  GeneratedColumn<String> get guid =>
      $composableBuilder(column: $table.guid, builder: (column) => column);

  GeneratedColumn<String> get source =>
      $composableBuilder(column: $table.source, builder: (column) => column);

  GeneratedColumn<int> get lineCount =>
      $composableBuilder(column: $table.lineCount, builder: (column) => column);

  GeneratedColumn<String> get fileStamp =>
      $composableBuilder(column: $table.fileStamp, builder: (column) => column);
}

class $TranscriptIndexedTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          TranscriptIndexed,
          TranscriptIndexedRow,
          $TranscriptIndexedFilterComposer,
          $TranscriptIndexedOrderingComposer,
          $TranscriptIndexedAnnotationComposer,
          $TranscriptIndexedCreateCompanionBuilder,
          $TranscriptIndexedUpdateCompanionBuilder,
          (
            TranscriptIndexedRow,
            BaseReferences<
              _$AppDatabase,
              TranscriptIndexed,
              TranscriptIndexedRow
            >,
          ),
          TranscriptIndexedRow,
          PrefetchHooks Function()
        > {
  $TranscriptIndexedTableManager(_$AppDatabase db, TranscriptIndexed table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $TranscriptIndexedFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $TranscriptIndexedOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $TranscriptIndexedAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> feedUrl = const Value.absent(),
                Value<String> guid = const Value.absent(),
                Value<String> source = const Value.absent(),
                Value<int> lineCount = const Value.absent(),
                Value<String> fileStamp = const Value.absent(),
              }) => TranscriptIndexedCompanion(
                feedUrl: feedUrl,
                guid: guid,
                source: source,
                lineCount: lineCount,
                fileStamp: fileStamp,
              ),
          createCompanionCallback:
              ({
                required String feedUrl,
                required String guid,
                required String source,
                required int lineCount,
                required String fileStamp,
              }) => TranscriptIndexedCompanion.insert(
                feedUrl: feedUrl,
                guid: guid,
                source: source,
                lineCount: lineCount,
                fileStamp: fileStamp,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<TranscriptIndexed, TranscriptIndexedRow>(table),
                  BaseReferences<
                    _$AppDatabase,
                    TranscriptIndexed,
                    TranscriptIndexedRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $TranscriptIndexedProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      TranscriptIndexed,
      TranscriptIndexedRow,
      $TranscriptIndexedFilterComposer,
      $TranscriptIndexedOrderingComposer,
      $TranscriptIndexedAnnotationComposer,
      $TranscriptIndexedCreateCompanionBuilder,
      $TranscriptIndexedUpdateCompanionBuilder,
      (
        TranscriptIndexedRow,
        BaseReferences<_$AppDatabase, TranscriptIndexed, TranscriptIndexedRow>,
      ),
      TranscriptIndexedRow,
      PrefetchHooks Function()
    >;
typedef $EpisodeSearchCreateCompanionBuilder = EpisodeSearchCompanion Function({
  required String feedUrl,
  required String guid,
  required String title,
  required String notes,
  Value<int> rowid,
});
typedef $EpisodeSearchUpdateCompanionBuilder = EpisodeSearchCompanion Function({
  Value<String> feedUrl,
  Value<String> guid,
  Value<String> title,
  Value<String> notes,
  Value<int> rowid,
});

class $EpisodeSearchFilterComposer
    extends Composer<_$AppDatabase, EpisodeSearch> {
  $EpisodeSearchFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get notes => $composableBuilder(
    column: $table.notes,
    builder: (column) => ColumnFilters(column),
  );
}

class $EpisodeSearchOrderingComposer
    extends Composer<_$AppDatabase, EpisodeSearch> {
  $EpisodeSearchOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get notes => $composableBuilder(
    column: $table.notes,
    builder: (column) => ColumnOrderings(column),
  );
}

class $EpisodeSearchAnnotationComposer
    extends Composer<_$AppDatabase, EpisodeSearch> {
  $EpisodeSearchAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get feedUrl =>
      $composableBuilder(column: $table.feedUrl, builder: (column) => column);

  GeneratedColumn<String> get guid =>
      $composableBuilder(column: $table.guid, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get notes =>
      $composableBuilder(column: $table.notes, builder: (column) => column);
}

class $EpisodeSearchTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          EpisodeSearch,
          EpisodeSearchData,
          $EpisodeSearchFilterComposer,
          $EpisodeSearchOrderingComposer,
          $EpisodeSearchAnnotationComposer,
          $EpisodeSearchCreateCompanionBuilder,
          $EpisodeSearchUpdateCompanionBuilder,
          (
            EpisodeSearchData,
            BaseReferences<_$AppDatabase, EpisodeSearch, EpisodeSearchData>,
          ),
          EpisodeSearchData,
          PrefetchHooks Function()
        > {
  $EpisodeSearchTableManager(_$AppDatabase db, EpisodeSearch table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $EpisodeSearchFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $EpisodeSearchOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $EpisodeSearchAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> feedUrl = const Value.absent(),
                Value<String> guid = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String> notes = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => EpisodeSearchCompanion(
                feedUrl: feedUrl,
                guid: guid,
                title: title,
                notes: notes,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String feedUrl,
                required String guid,
                required String title,
                required String notes,
                Value<int> rowid = const Value.absent(),
              }) => EpisodeSearchCompanion.insert(
                feedUrl: feedUrl,
                guid: guid,
                title: title,
                notes: notes,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<EpisodeSearch, EpisodeSearchData>(table),
                  BaseReferences<
                    _$AppDatabase,
                    EpisodeSearch,
                    EpisodeSearchData
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $EpisodeSearchProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      EpisodeSearch,
      EpisodeSearchData,
      $EpisodeSearchFilterComposer,
      $EpisodeSearchOrderingComposer,
      $EpisodeSearchAnnotationComposer,
      $EpisodeSearchCreateCompanionBuilder,
      $EpisodeSearchUpdateCompanionBuilder,
      (
        EpisodeSearchData,
        BaseReferences<_$AppDatabase, EpisodeSearch, EpisodeSearchData>,
      ),
      EpisodeSearchData,
      PrefetchHooks Function()
    >;
typedef $$PodcastsTableCreateCompanionBuilder = PodcastsCompanion Function({
  required String feedUrl,
  required String title,
  Value<String?> author,
  Value<String?> description,
  Value<String?> link,
  Value<String?> imageUrl,
  Value<String?> language,
  required String type,
  required DateTime addedAt,
  Value<bool> removed,
  required DateTime updatedAt,
  required String deviceId,
  Value<String?> etag,
  Value<String?> lastModified,
  Value<String?> bodyHash,
  Value<DateTime?> lastRefreshedAt,
  Value<String?> refreshError,
  Value<int> revision,
  Value<bool> usesCredentials,
  Value<String?> fundingUrl,
  Value<String?> fundingText,
  Value<int?> episodeCap,
  Value<int?> feedEpisodeCount,
  Value<int> rowid,
});
typedef $$PodcastsTableUpdateCompanionBuilder = PodcastsCompanion Function({
  Value<String> feedUrl,
  Value<String> title,
  Value<String?> author,
  Value<String?> description,
  Value<String?> link,
  Value<String?> imageUrl,
  Value<String?> language,
  Value<String> type,
  Value<DateTime> addedAt,
  Value<bool> removed,
  Value<DateTime> updatedAt,
  Value<String> deviceId,
  Value<String?> etag,
  Value<String?> lastModified,
  Value<String?> bodyHash,
  Value<DateTime?> lastRefreshedAt,
  Value<String?> refreshError,
  Value<int> revision,
  Value<bool> usesCredentials,
  Value<String?> fundingUrl,
  Value<String?> fundingText,
  Value<int?> episodeCap,
  Value<int?> feedEpisodeCount,
  Value<int> rowid,
});

class $$PodcastsTableFilterComposer
    extends Composer<_$AppDatabase, $PodcastsTable> {
  $$PodcastsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get author => $composableBuilder(
    column: $table.author,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get description => $composableBuilder(
    column: $table.description,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get link => $composableBuilder(
    column: $table.link,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get imageUrl => $composableBuilder(
    column: $table.imageUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get language => $composableBuilder(
    column: $table.language,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get addedAt => $composableBuilder(
    column: $table.addedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get removed => $composableBuilder(
    column: $table.removed,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get etag => $composableBuilder(
    column: $table.etag,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get lastModified => $composableBuilder(
    column: $table.lastModified,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get bodyHash => $composableBuilder(
    column: $table.bodyHash,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get lastRefreshedAt => $composableBuilder(
    column: $table.lastRefreshedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get refreshError => $composableBuilder(
    column: $table.refreshError,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get usesCredentials => $composableBuilder(
    column: $table.usesCredentials,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get fundingUrl => $composableBuilder(
    column: $table.fundingUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get fundingText => $composableBuilder(
    column: $table.fundingText,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get episodeCap => $composableBuilder(
    column: $table.episodeCap,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get feedEpisodeCount => $composableBuilder(
    column: $table.feedEpisodeCount,
    builder: (column) => ColumnFilters(column),
  );
}

class $$PodcastsTableOrderingComposer
    extends Composer<_$AppDatabase, $PodcastsTable> {
  $$PodcastsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get author => $composableBuilder(
    column: $table.author,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get description => $composableBuilder(
    column: $table.description,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get link => $composableBuilder(
    column: $table.link,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get imageUrl => $composableBuilder(
    column: $table.imageUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get language => $composableBuilder(
    column: $table.language,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get addedAt => $composableBuilder(
    column: $table.addedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get removed => $composableBuilder(
    column: $table.removed,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get etag => $composableBuilder(
    column: $table.etag,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get lastModified => $composableBuilder(
    column: $table.lastModified,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get bodyHash => $composableBuilder(
    column: $table.bodyHash,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get lastRefreshedAt => $composableBuilder(
    column: $table.lastRefreshedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get refreshError => $composableBuilder(
    column: $table.refreshError,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get usesCredentials => $composableBuilder(
    column: $table.usesCredentials,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get fundingUrl => $composableBuilder(
    column: $table.fundingUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get fundingText => $composableBuilder(
    column: $table.fundingText,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get episodeCap => $composableBuilder(
    column: $table.episodeCap,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get feedEpisodeCount => $composableBuilder(
    column: $table.feedEpisodeCount,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$PodcastsTableAnnotationComposer
    extends Composer<_$AppDatabase, $PodcastsTable> {
  $$PodcastsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get feedUrl =>
      $composableBuilder(column: $table.feedUrl, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get author =>
      $composableBuilder(column: $table.author, builder: (column) => column);

  GeneratedColumn<String> get description => $composableBuilder(
    column: $table.description,
    builder: (column) => column,
  );

  GeneratedColumn<String> get link =>
      $composableBuilder(column: $table.link, builder: (column) => column);

  GeneratedColumn<String> get imageUrl =>
      $composableBuilder(column: $table.imageUrl, builder: (column) => column);

  GeneratedColumn<String> get language =>
      $composableBuilder(column: $table.language, builder: (column) => column);

  GeneratedColumn<String> get type =>
      $composableBuilder(column: $table.type, builder: (column) => column);

  GeneratedColumn<DateTime> get addedAt =>
      $composableBuilder(column: $table.addedAt, builder: (column) => column);

  GeneratedColumn<bool> get removed =>
      $composableBuilder(column: $table.removed, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<String> get deviceId =>
      $composableBuilder(column: $table.deviceId, builder: (column) => column);

  GeneratedColumn<String> get etag =>
      $composableBuilder(column: $table.etag, builder: (column) => column);

  GeneratedColumn<String> get lastModified => $composableBuilder(
    column: $table.lastModified,
    builder: (column) => column,
  );

  GeneratedColumn<String> get bodyHash =>
      $composableBuilder(column: $table.bodyHash, builder: (column) => column);

  GeneratedColumn<DateTime> get lastRefreshedAt => $composableBuilder(
    column: $table.lastRefreshedAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get refreshError => $composableBuilder(
    column: $table.refreshError,
    builder: (column) => column,
  );

  GeneratedColumn<int> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => column);

  GeneratedColumn<bool> get usesCredentials => $composableBuilder(
    column: $table.usesCredentials,
    builder: (column) => column,
  );

  GeneratedColumn<String> get fundingUrl => $composableBuilder(
    column: $table.fundingUrl,
    builder: (column) => column,
  );

  GeneratedColumn<String> get fundingText => $composableBuilder(
    column: $table.fundingText,
    builder: (column) => column,
  );

  GeneratedColumn<int> get episodeCap => $composableBuilder(
    column: $table.episodeCap,
    builder: (column) => column,
  );

  GeneratedColumn<int> get feedEpisodeCount => $composableBuilder(
    column: $table.feedEpisodeCount,
    builder: (column) => column,
  );
}

class $$PodcastsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $PodcastsTable,
          PodcastRow,
          $$PodcastsTableFilterComposer,
          $$PodcastsTableOrderingComposer,
          $$PodcastsTableAnnotationComposer,
          $$PodcastsTableCreateCompanionBuilder,
          $$PodcastsTableUpdateCompanionBuilder,
          (
            PodcastRow,
            BaseReferences<_$AppDatabase, $PodcastsTable, PodcastRow>,
          ),
          PodcastRow,
          PrefetchHooks Function()
        > {
  $$PodcastsTableTableManager(_$AppDatabase db, $PodcastsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PodcastsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$PodcastsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$PodcastsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> feedUrl = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String?> author = const Value.absent(),
                Value<String?> description = const Value.absent(),
                Value<String?> link = const Value.absent(),
                Value<String?> imageUrl = const Value.absent(),
                Value<String?> language = const Value.absent(),
                Value<String> type = const Value.absent(),
                Value<DateTime> addedAt = const Value.absent(),
                Value<bool> removed = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<String> deviceId = const Value.absent(),
                Value<String?> etag = const Value.absent(),
                Value<String?> lastModified = const Value.absent(),
                Value<String?> bodyHash = const Value.absent(),
                Value<DateTime?> lastRefreshedAt = const Value.absent(),
                Value<String?> refreshError = const Value.absent(),
                Value<int> revision = const Value.absent(),
                Value<bool> usesCredentials = const Value.absent(),
                Value<String?> fundingUrl = const Value.absent(),
                Value<String?> fundingText = const Value.absent(),
                Value<int?> episodeCap = const Value.absent(),
                Value<int?> feedEpisodeCount = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PodcastsCompanion(
                feedUrl: feedUrl,
                title: title,
                author: author,
                description: description,
                link: link,
                imageUrl: imageUrl,
                language: language,
                type: type,
                addedAt: addedAt,
                removed: removed,
                updatedAt: updatedAt,
                deviceId: deviceId,
                etag: etag,
                lastModified: lastModified,
                bodyHash: bodyHash,
                lastRefreshedAt: lastRefreshedAt,
                refreshError: refreshError,
                revision: revision,
                usesCredentials: usesCredentials,
                fundingUrl: fundingUrl,
                fundingText: fundingText,
                episodeCap: episodeCap,
                feedEpisodeCount: feedEpisodeCount,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String feedUrl,
                required String title,
                Value<String?> author = const Value.absent(),
                Value<String?> description = const Value.absent(),
                Value<String?> link = const Value.absent(),
                Value<String?> imageUrl = const Value.absent(),
                Value<String?> language = const Value.absent(),
                required String type,
                required DateTime addedAt,
                Value<bool> removed = const Value.absent(),
                required DateTime updatedAt,
                required String deviceId,
                Value<String?> etag = const Value.absent(),
                Value<String?> lastModified = const Value.absent(),
                Value<String?> bodyHash = const Value.absent(),
                Value<DateTime?> lastRefreshedAt = const Value.absent(),
                Value<String?> refreshError = const Value.absent(),
                Value<int> revision = const Value.absent(),
                Value<bool> usesCredentials = const Value.absent(),
                Value<String?> fundingUrl = const Value.absent(),
                Value<String?> fundingText = const Value.absent(),
                Value<int?> episodeCap = const Value.absent(),
                Value<int?> feedEpisodeCount = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PodcastsCompanion.insert(
                feedUrl: feedUrl,
                title: title,
                author: author,
                description: description,
                link: link,
                imageUrl: imageUrl,
                language: language,
                type: type,
                addedAt: addedAt,
                removed: removed,
                updatedAt: updatedAt,
                deviceId: deviceId,
                etag: etag,
                lastModified: lastModified,
                bodyHash: bodyHash,
                lastRefreshedAt: lastRefreshedAt,
                refreshError: refreshError,
                revision: revision,
                usesCredentials: usesCredentials,
                fundingUrl: fundingUrl,
                fundingText: fundingText,
                episodeCap: episodeCap,
                feedEpisodeCount: feedEpisodeCount,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$PodcastsTable, PodcastRow>(table),
                  BaseReferences<_$AppDatabase, $PodcastsTable, PodcastRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$PodcastsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $PodcastsTable,
      PodcastRow,
      $$PodcastsTableFilterComposer,
      $$PodcastsTableOrderingComposer,
      $$PodcastsTableAnnotationComposer,
      $$PodcastsTableCreateCompanionBuilder,
      $$PodcastsTableUpdateCompanionBuilder,
      (PodcastRow, BaseReferences<_$AppDatabase, $PodcastsTable, PodcastRow>),
      PodcastRow,
      PrefetchHooks Function()
    >;
typedef $$EpisodesTableCreateCompanionBuilder = EpisodesCompanion Function({
  required String feedUrl,
  required String guid,
  required int feedIndex,
  required String title,
  Value<String?> description,
  Value<String?> link,
  Value<String?> imageUrl,
  required String enclosureUrl,
  Value<int?> enclosureLengthBytes,
  Value<String?> enclosureMimeType,
  Value<DateTime?> publishedAt,
  Value<int?> durationMs,
  Value<int?> season,
  Value<String?> seasonName,
  Value<double?> number,
  Value<String?> numberDisplay,
  required String type,
  Value<bool?> explicit,
  Value<String> transcripts,
  Value<String?> chaptersUrl,
  Value<String?> chaptersMimeType,
  Value<DateTime?> firstSeenAt,
  Value<int> rowid,
});
typedef $$EpisodesTableUpdateCompanionBuilder = EpisodesCompanion Function({
  Value<String> feedUrl,
  Value<String> guid,
  Value<int> feedIndex,
  Value<String> title,
  Value<String?> description,
  Value<String?> link,
  Value<String?> imageUrl,
  Value<String> enclosureUrl,
  Value<int?> enclosureLengthBytes,
  Value<String?> enclosureMimeType,
  Value<DateTime?> publishedAt,
  Value<int?> durationMs,
  Value<int?> season,
  Value<String?> seasonName,
  Value<double?> number,
  Value<String?> numberDisplay,
  Value<String> type,
  Value<bool?> explicit,
  Value<String> transcripts,
  Value<String?> chaptersUrl,
  Value<String?> chaptersMimeType,
  Value<DateTime?> firstSeenAt,
  Value<int> rowid,
});

class $$EpisodesTableFilterComposer
    extends Composer<_$AppDatabase, $EpisodesTable> {
  $$EpisodesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get feedIndex => $composableBuilder(
    column: $table.feedIndex,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get description => $composableBuilder(
    column: $table.description,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get link => $composableBuilder(
    column: $table.link,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get imageUrl => $composableBuilder(
    column: $table.imageUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get enclosureUrl => $composableBuilder(
    column: $table.enclosureUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get enclosureLengthBytes => $composableBuilder(
    column: $table.enclosureLengthBytes,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get enclosureMimeType => $composableBuilder(
    column: $table.enclosureMimeType,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get publishedAt => $composableBuilder(
    column: $table.publishedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get season => $composableBuilder(
    column: $table.season,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get seasonName => $composableBuilder(
    column: $table.seasonName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get number => $composableBuilder(
    column: $table.number,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get numberDisplay => $composableBuilder(
    column: $table.numberDisplay,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get explicit => $composableBuilder(
    column: $table.explicit,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get transcripts => $composableBuilder(
    column: $table.transcripts,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get chaptersUrl => $composableBuilder(
    column: $table.chaptersUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get chaptersMimeType => $composableBuilder(
    column: $table.chaptersMimeType,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get firstSeenAt => $composableBuilder(
    column: $table.firstSeenAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$EpisodesTableOrderingComposer
    extends Composer<_$AppDatabase, $EpisodesTable> {
  $$EpisodesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get feedIndex => $composableBuilder(
    column: $table.feedIndex,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get description => $composableBuilder(
    column: $table.description,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get link => $composableBuilder(
    column: $table.link,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get imageUrl => $composableBuilder(
    column: $table.imageUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get enclosureUrl => $composableBuilder(
    column: $table.enclosureUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get enclosureLengthBytes => $composableBuilder(
    column: $table.enclosureLengthBytes,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get enclosureMimeType => $composableBuilder(
    column: $table.enclosureMimeType,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get publishedAt => $composableBuilder(
    column: $table.publishedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get season => $composableBuilder(
    column: $table.season,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get seasonName => $composableBuilder(
    column: $table.seasonName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get number => $composableBuilder(
    column: $table.number,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get numberDisplay => $composableBuilder(
    column: $table.numberDisplay,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get explicit => $composableBuilder(
    column: $table.explicit,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get transcripts => $composableBuilder(
    column: $table.transcripts,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get chaptersUrl => $composableBuilder(
    column: $table.chaptersUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get chaptersMimeType => $composableBuilder(
    column: $table.chaptersMimeType,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get firstSeenAt => $composableBuilder(
    column: $table.firstSeenAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$EpisodesTableAnnotationComposer
    extends Composer<_$AppDatabase, $EpisodesTable> {
  $$EpisodesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get feedUrl =>
      $composableBuilder(column: $table.feedUrl, builder: (column) => column);

  GeneratedColumn<String> get guid =>
      $composableBuilder(column: $table.guid, builder: (column) => column);

  GeneratedColumn<int> get feedIndex =>
      $composableBuilder(column: $table.feedIndex, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get description => $composableBuilder(
    column: $table.description,
    builder: (column) => column,
  );

  GeneratedColumn<String> get link =>
      $composableBuilder(column: $table.link, builder: (column) => column);

  GeneratedColumn<String> get imageUrl =>
      $composableBuilder(column: $table.imageUrl, builder: (column) => column);

  GeneratedColumn<String> get enclosureUrl => $composableBuilder(
    column: $table.enclosureUrl,
    builder: (column) => column,
  );

  GeneratedColumn<int> get enclosureLengthBytes => $composableBuilder(
    column: $table.enclosureLengthBytes,
    builder: (column) => column,
  );

  GeneratedColumn<String> get enclosureMimeType => $composableBuilder(
    column: $table.enclosureMimeType,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get publishedAt => $composableBuilder(
    column: $table.publishedAt,
    builder: (column) => column,
  );

  GeneratedColumn<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => column,
  );

  GeneratedColumn<int> get season =>
      $composableBuilder(column: $table.season, builder: (column) => column);

  GeneratedColumn<String> get seasonName => $composableBuilder(
    column: $table.seasonName,
    builder: (column) => column,
  );

  GeneratedColumn<double> get number =>
      $composableBuilder(column: $table.number, builder: (column) => column);

  GeneratedColumn<String> get numberDisplay => $composableBuilder(
    column: $table.numberDisplay,
    builder: (column) => column,
  );

  GeneratedColumn<String> get type =>
      $composableBuilder(column: $table.type, builder: (column) => column);

  GeneratedColumn<bool> get explicit =>
      $composableBuilder(column: $table.explicit, builder: (column) => column);

  GeneratedColumn<String> get transcripts => $composableBuilder(
    column: $table.transcripts,
    builder: (column) => column,
  );

  GeneratedColumn<String> get chaptersUrl => $composableBuilder(
    column: $table.chaptersUrl,
    builder: (column) => column,
  );

  GeneratedColumn<String> get chaptersMimeType => $composableBuilder(
    column: $table.chaptersMimeType,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get firstSeenAt => $composableBuilder(
    column: $table.firstSeenAt,
    builder: (column) => column,
  );
}

class $$EpisodesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $EpisodesTable,
          EpisodeRow,
          $$EpisodesTableFilterComposer,
          $$EpisodesTableOrderingComposer,
          $$EpisodesTableAnnotationComposer,
          $$EpisodesTableCreateCompanionBuilder,
          $$EpisodesTableUpdateCompanionBuilder,
          (
            EpisodeRow,
            BaseReferences<_$AppDatabase, $EpisodesTable, EpisodeRow>,
          ),
          EpisodeRow,
          PrefetchHooks Function()
        > {
  $$EpisodesTableTableManager(_$AppDatabase db, $EpisodesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$EpisodesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$EpisodesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$EpisodesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> feedUrl = const Value.absent(),
                Value<String> guid = const Value.absent(),
                Value<int> feedIndex = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String?> description = const Value.absent(),
                Value<String?> link = const Value.absent(),
                Value<String?> imageUrl = const Value.absent(),
                Value<String> enclosureUrl = const Value.absent(),
                Value<int?> enclosureLengthBytes = const Value.absent(),
                Value<String?> enclosureMimeType = const Value.absent(),
                Value<DateTime?> publishedAt = const Value.absent(),
                Value<int?> durationMs = const Value.absent(),
                Value<int?> season = const Value.absent(),
                Value<String?> seasonName = const Value.absent(),
                Value<double?> number = const Value.absent(),
                Value<String?> numberDisplay = const Value.absent(),
                Value<String> type = const Value.absent(),
                Value<bool?> explicit = const Value.absent(),
                Value<String> transcripts = const Value.absent(),
                Value<String?> chaptersUrl = const Value.absent(),
                Value<String?> chaptersMimeType = const Value.absent(),
                Value<DateTime?> firstSeenAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => EpisodesCompanion(
                feedUrl: feedUrl,
                guid: guid,
                feedIndex: feedIndex,
                title: title,
                description: description,
                link: link,
                imageUrl: imageUrl,
                enclosureUrl: enclosureUrl,
                enclosureLengthBytes: enclosureLengthBytes,
                enclosureMimeType: enclosureMimeType,
                publishedAt: publishedAt,
                durationMs: durationMs,
                season: season,
                seasonName: seasonName,
                number: number,
                numberDisplay: numberDisplay,
                type: type,
                explicit: explicit,
                transcripts: transcripts,
                chaptersUrl: chaptersUrl,
                chaptersMimeType: chaptersMimeType,
                firstSeenAt: firstSeenAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String feedUrl,
                required String guid,
                required int feedIndex,
                required String title,
                Value<String?> description = const Value.absent(),
                Value<String?> link = const Value.absent(),
                Value<String?> imageUrl = const Value.absent(),
                required String enclosureUrl,
                Value<int?> enclosureLengthBytes = const Value.absent(),
                Value<String?> enclosureMimeType = const Value.absent(),
                Value<DateTime?> publishedAt = const Value.absent(),
                Value<int?> durationMs = const Value.absent(),
                Value<int?> season = const Value.absent(),
                Value<String?> seasonName = const Value.absent(),
                Value<double?> number = const Value.absent(),
                Value<String?> numberDisplay = const Value.absent(),
                required String type,
                Value<bool?> explicit = const Value.absent(),
                Value<String> transcripts = const Value.absent(),
                Value<String?> chaptersUrl = const Value.absent(),
                Value<String?> chaptersMimeType = const Value.absent(),
                Value<DateTime?> firstSeenAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => EpisodesCompanion.insert(
                feedUrl: feedUrl,
                guid: guid,
                feedIndex: feedIndex,
                title: title,
                description: description,
                link: link,
                imageUrl: imageUrl,
                enclosureUrl: enclosureUrl,
                enclosureLengthBytes: enclosureLengthBytes,
                enclosureMimeType: enclosureMimeType,
                publishedAt: publishedAt,
                durationMs: durationMs,
                season: season,
                seasonName: seasonName,
                number: number,
                numberDisplay: numberDisplay,
                type: type,
                explicit: explicit,
                transcripts: transcripts,
                chaptersUrl: chaptersUrl,
                chaptersMimeType: chaptersMimeType,
                firstSeenAt: firstSeenAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$EpisodesTable, EpisodeRow>(table),
                  BaseReferences<_$AppDatabase, $EpisodesTable, EpisodeRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$EpisodesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $EpisodesTable,
      EpisodeRow,
      $$EpisodesTableFilterComposer,
      $$EpisodesTableOrderingComposer,
      $$EpisodesTableAnnotationComposer,
      $$EpisodesTableCreateCompanionBuilder,
      $$EpisodesTableUpdateCompanionBuilder,
      (EpisodeRow, BaseReferences<_$AppDatabase, $EpisodesTable, EpisodeRow>),
      EpisodeRow,
      PrefetchHooks Function()
    >;
typedef $$EpisodeStatesTableCreateCompanionBuilder =
    EpisodeStatesCompanion Function({
      required String feedUrl,
      required String guid,
      Value<int> positionMs,
      Value<bool> played,
      Value<DateTime?> playedAt,
      required DateTime updatedAt,
      required String deviceId,
      Value<int> rowid,
    });
typedef $$EpisodeStatesTableUpdateCompanionBuilder =
    EpisodeStatesCompanion Function({
      Value<String> feedUrl,
      Value<String> guid,
      Value<int> positionMs,
      Value<bool> played,
      Value<DateTime?> playedAt,
      Value<DateTime> updatedAt,
      Value<String> deviceId,
      Value<int> rowid,
    });

class $$EpisodeStatesTableFilterComposer
    extends Composer<_$AppDatabase, $EpisodeStatesTable> {
  $$EpisodeStatesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get positionMs => $composableBuilder(
    column: $table.positionMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get played => $composableBuilder(
    column: $table.played,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get playedAt => $composableBuilder(
    column: $table.playedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnFilters(column),
  );
}

class $$EpisodeStatesTableOrderingComposer
    extends Composer<_$AppDatabase, $EpisodeStatesTable> {
  $$EpisodeStatesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get positionMs => $composableBuilder(
    column: $table.positionMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get played => $composableBuilder(
    column: $table.played,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get playedAt => $composableBuilder(
    column: $table.playedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$EpisodeStatesTableAnnotationComposer
    extends Composer<_$AppDatabase, $EpisodeStatesTable> {
  $$EpisodeStatesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get feedUrl =>
      $composableBuilder(column: $table.feedUrl, builder: (column) => column);

  GeneratedColumn<String> get guid =>
      $composableBuilder(column: $table.guid, builder: (column) => column);

  GeneratedColumn<int> get positionMs => $composableBuilder(
    column: $table.positionMs,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get played =>
      $composableBuilder(column: $table.played, builder: (column) => column);

  GeneratedColumn<DateTime> get playedAt =>
      $composableBuilder(column: $table.playedAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<String> get deviceId =>
      $composableBuilder(column: $table.deviceId, builder: (column) => column);
}

class $$EpisodeStatesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $EpisodeStatesTable,
          EpisodeStateRow,
          $$EpisodeStatesTableFilterComposer,
          $$EpisodeStatesTableOrderingComposer,
          $$EpisodeStatesTableAnnotationComposer,
          $$EpisodeStatesTableCreateCompanionBuilder,
          $$EpisodeStatesTableUpdateCompanionBuilder,
          (
            EpisodeStateRow,
            BaseReferences<_$AppDatabase, $EpisodeStatesTable, EpisodeStateRow>,
          ),
          EpisodeStateRow,
          PrefetchHooks Function()
        > {
  $$EpisodeStatesTableTableManager(_$AppDatabase db, $EpisodeStatesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$EpisodeStatesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$EpisodeStatesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$EpisodeStatesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> feedUrl = const Value.absent(),
                Value<String> guid = const Value.absent(),
                Value<int> positionMs = const Value.absent(),
                Value<bool> played = const Value.absent(),
                Value<DateTime?> playedAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<String> deviceId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => EpisodeStatesCompanion(
                feedUrl: feedUrl,
                guid: guid,
                positionMs: positionMs,
                played: played,
                playedAt: playedAt,
                updatedAt: updatedAt,
                deviceId: deviceId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String feedUrl,
                required String guid,
                Value<int> positionMs = const Value.absent(),
                Value<bool> played = const Value.absent(),
                Value<DateTime?> playedAt = const Value.absent(),
                required DateTime updatedAt,
                required String deviceId,
                Value<int> rowid = const Value.absent(),
              }) => EpisodeStatesCompanion.insert(
                feedUrl: feedUrl,
                guid: guid,
                positionMs: positionMs,
                played: played,
                playedAt: playedAt,
                updatedAt: updatedAt,
                deviceId: deviceId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$EpisodeStatesTable, EpisodeStateRow>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $EpisodeStatesTable,
                    EpisodeStateRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$EpisodeStatesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $EpisodeStatesTable,
      EpisodeStateRow,
      $$EpisodeStatesTableFilterComposer,
      $$EpisodeStatesTableOrderingComposer,
      $$EpisodeStatesTableAnnotationComposer,
      $$EpisodeStatesTableCreateCompanionBuilder,
      $$EpisodeStatesTableUpdateCompanionBuilder,
      (
        EpisodeStateRow,
        BaseReferences<_$AppDatabase, $EpisodeStatesTable, EpisodeStateRow>,
      ),
      EpisodeStateRow,
      PrefetchHooks Function()
    >;
typedef $$SettingsTableCreateCompanionBuilder = SettingsCompanion Function({
  required String key,
  required String value,
  Value<int> rowid,
});
typedef $$SettingsTableUpdateCompanionBuilder = SettingsCompanion Function({
  Value<String> key,
  Value<String> value,
  Value<int> rowid,
});

class $$SettingsTableFilterComposer
    extends Composer<_$AppDatabase, $SettingsTable> {
  $$SettingsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SettingsTableOrderingComposer
    extends Composer<_$AppDatabase, $SettingsTable> {
  $$SettingsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SettingsTableAnnotationComposer
    extends Composer<_$AppDatabase, $SettingsTable> {
  $$SettingsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => column);

  GeneratedColumn<String> get value =>
      $composableBuilder(column: $table.value, builder: (column) => column);
}

class $$SettingsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $SettingsTable,
          SettingRow,
          $$SettingsTableFilterComposer,
          $$SettingsTableOrderingComposer,
          $$SettingsTableAnnotationComposer,
          $$SettingsTableCreateCompanionBuilder,
          $$SettingsTableUpdateCompanionBuilder,
          (
            SettingRow,
            BaseReferences<_$AppDatabase, $SettingsTable, SettingRow>,
          ),
          SettingRow,
          PrefetchHooks Function()
        > {
  $$SettingsTableTableManager(_$AppDatabase db, $SettingsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SettingsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SettingsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SettingsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> key = const Value.absent(),
            Value<String> value = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) => SettingsCompanion(key: key, value: value, rowid: rowid),
          createCompanionCallback: ({
            required String key,
            required String value,
            Value<int> rowid = const Value.absent(),
          }) => SettingsCompanion.insert(key: key, value: value, rowid: rowid),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$SettingsTable, SettingRow>(table),
                  BaseReferences<_$AppDatabase, $SettingsTable, SettingRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SettingsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $SettingsTable,
      SettingRow,
      $$SettingsTableFilterComposer,
      $$SettingsTableOrderingComposer,
      $$SettingsTableAnnotationComposer,
      $$SettingsTableCreateCompanionBuilder,
      $$SettingsTableUpdateCompanionBuilder,
      (SettingRow, BaseReferences<_$AppDatabase, $SettingsTable, SettingRow>),
      SettingRow,
      PrefetchHooks Function()
    >;
typedef $$QueueItemsTableCreateCompanionBuilder = QueueItemsCompanion Function({
  required String feedUrl,
  required String guid,
  required int position,
  required DateTime addedAt,
  Value<int> rowid,
});
typedef $$QueueItemsTableUpdateCompanionBuilder = QueueItemsCompanion Function({
  Value<String> feedUrl,
  Value<String> guid,
  Value<int> position,
  Value<DateTime> addedAt,
  Value<int> rowid,
});

class $$QueueItemsTableFilterComposer
    extends Composer<_$AppDatabase, $QueueItemsTable> {
  $$QueueItemsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get addedAt => $composableBuilder(
    column: $table.addedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$QueueItemsTableOrderingComposer
    extends Composer<_$AppDatabase, $QueueItemsTable> {
  $$QueueItemsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get addedAt => $composableBuilder(
    column: $table.addedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$QueueItemsTableAnnotationComposer
    extends Composer<_$AppDatabase, $QueueItemsTable> {
  $$QueueItemsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get feedUrl =>
      $composableBuilder(column: $table.feedUrl, builder: (column) => column);

  GeneratedColumn<String> get guid =>
      $composableBuilder(column: $table.guid, builder: (column) => column);

  GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);

  GeneratedColumn<DateTime> get addedAt =>
      $composableBuilder(column: $table.addedAt, builder: (column) => column);
}

class $$QueueItemsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $QueueItemsTable,
          QueueItemRow,
          $$QueueItemsTableFilterComposer,
          $$QueueItemsTableOrderingComposer,
          $$QueueItemsTableAnnotationComposer,
          $$QueueItemsTableCreateCompanionBuilder,
          $$QueueItemsTableUpdateCompanionBuilder,
          (
            QueueItemRow,
            BaseReferences<_$AppDatabase, $QueueItemsTable, QueueItemRow>,
          ),
          QueueItemRow,
          PrefetchHooks Function()
        > {
  $$QueueItemsTableTableManager(_$AppDatabase db, $QueueItemsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$QueueItemsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$QueueItemsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$QueueItemsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> feedUrl = const Value.absent(),
                Value<String> guid = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<DateTime> addedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => QueueItemsCompanion(
                feedUrl: feedUrl,
                guid: guid,
                position: position,
                addedAt: addedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String feedUrl,
                required String guid,
                required int position,
                required DateTime addedAt,
                Value<int> rowid = const Value.absent(),
              }) => QueueItemsCompanion.insert(
                feedUrl: feedUrl,
                guid: guid,
                position: position,
                addedAt: addedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$QueueItemsTable, QueueItemRow>(table),
                  BaseReferences<_$AppDatabase, $QueueItemsTable, QueueItemRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$QueueItemsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $QueueItemsTable,
      QueueItemRow,
      $$QueueItemsTableFilterComposer,
      $$QueueItemsTableOrderingComposer,
      $$QueueItemsTableAnnotationComposer,
      $$QueueItemsTableCreateCompanionBuilder,
      $$QueueItemsTableUpdateCompanionBuilder,
      (
        QueueItemRow,
        BaseReferences<_$AppDatabase, $QueueItemsTable, QueueItemRow>,
      ),
      QueueItemRow,
      PrefetchHooks Function()
    >;
typedef $$QueueMetaTableCreateCompanionBuilder = QueueMetaCompanion Function({
  Value<int> id,
  required DateTime updatedAt,
  required String deviceId,
});
typedef $$QueueMetaTableUpdateCompanionBuilder = QueueMetaCompanion Function({
  Value<int> id,
  Value<DateTime> updatedAt,
  Value<String> deviceId,
});

class $$QueueMetaTableFilterComposer
    extends Composer<_$AppDatabase, $QueueMetaTable> {
  $$QueueMetaTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnFilters(column),
  );
}

class $$QueueMetaTableOrderingComposer
    extends Composer<_$AppDatabase, $QueueMetaTable> {
  $$QueueMetaTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$QueueMetaTableAnnotationComposer
    extends Composer<_$AppDatabase, $QueueMetaTable> {
  $$QueueMetaTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<String> get deviceId =>
      $composableBuilder(column: $table.deviceId, builder: (column) => column);
}

class $$QueueMetaTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $QueueMetaTable,
          QueueMetaRow,
          $$QueueMetaTableFilterComposer,
          $$QueueMetaTableOrderingComposer,
          $$QueueMetaTableAnnotationComposer,
          $$QueueMetaTableCreateCompanionBuilder,
          $$QueueMetaTableUpdateCompanionBuilder,
          (
            QueueMetaRow,
            BaseReferences<_$AppDatabase, $QueueMetaTable, QueueMetaRow>,
          ),
          QueueMetaRow,
          PrefetchHooks Function()
        > {
  $$QueueMetaTableTableManager(_$AppDatabase db, $QueueMetaTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$QueueMetaTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$QueueMetaTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$QueueMetaTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<String> deviceId = const Value.absent(),
              }) => QueueMetaCompanion(
                id: id,
                updatedAt: updatedAt,
                deviceId: deviceId,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required DateTime updatedAt,
                required String deviceId,
              }) => QueueMetaCompanion.insert(
                id: id,
                updatedAt: updatedAt,
                deviceId: deviceId,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$QueueMetaTable, QueueMetaRow>(table),
                  BaseReferences<_$AppDatabase, $QueueMetaTable, QueueMetaRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$QueueMetaTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $QueueMetaTable,
      QueueMetaRow,
      $$QueueMetaTableFilterComposer,
      $$QueueMetaTableOrderingComposer,
      $$QueueMetaTableAnnotationComposer,
      $$QueueMetaTableCreateCompanionBuilder,
      $$QueueMetaTableUpdateCompanionBuilder,
      (
        QueueMetaRow,
        BaseReferences<_$AppDatabase, $QueueMetaTable, QueueMetaRow>,
      ),
      QueueMetaRow,
      PrefetchHooks Function()
    >;
typedef $$DownloadsTableCreateCompanionBuilder = DownloadsCompanion Function({
  required String feedUrl,
  required String guid,
  required String localPath,
  Value<int> bytes,
  Value<int?> total,
  required String state,
  Value<String?> error,
  required DateTime createdAt,
  Value<DateTime?> completedAt,
  Value<bool> auto,
  Value<int> rowid,
});
typedef $$DownloadsTableUpdateCompanionBuilder = DownloadsCompanion Function({
  Value<String> feedUrl,
  Value<String> guid,
  Value<String> localPath,
  Value<int> bytes,
  Value<int?> total,
  Value<String> state,
  Value<String?> error,
  Value<DateTime> createdAt,
  Value<DateTime?> completedAt,
  Value<bool> auto,
  Value<int> rowid,
});

class $$DownloadsTableFilterComposer
    extends Composer<_$AppDatabase, $DownloadsTable> {
  $$DownloadsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get localPath => $composableBuilder(
    column: $table.localPath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get bytes => $composableBuilder(
    column: $table.bytes,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get total => $composableBuilder(
    column: $table.total,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get error => $composableBuilder(
    column: $table.error,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get completedAt => $composableBuilder(
    column: $table.completedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get auto => $composableBuilder(
    column: $table.auto,
    builder: (column) => ColumnFilters(column),
  );
}

class $$DownloadsTableOrderingComposer
    extends Composer<_$AppDatabase, $DownloadsTable> {
  $$DownloadsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get localPath => $composableBuilder(
    column: $table.localPath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get bytes => $composableBuilder(
    column: $table.bytes,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get total => $composableBuilder(
    column: $table.total,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get error => $composableBuilder(
    column: $table.error,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get completedAt => $composableBuilder(
    column: $table.completedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get auto => $composableBuilder(
    column: $table.auto,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$DownloadsTableAnnotationComposer
    extends Composer<_$AppDatabase, $DownloadsTable> {
  $$DownloadsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get feedUrl =>
      $composableBuilder(column: $table.feedUrl, builder: (column) => column);

  GeneratedColumn<String> get guid =>
      $composableBuilder(column: $table.guid, builder: (column) => column);

  GeneratedColumn<String> get localPath =>
      $composableBuilder(column: $table.localPath, builder: (column) => column);

  GeneratedColumn<int> get bytes =>
      $composableBuilder(column: $table.bytes, builder: (column) => column);

  GeneratedColumn<int> get total =>
      $composableBuilder(column: $table.total, builder: (column) => column);

  GeneratedColumn<String> get state =>
      $composableBuilder(column: $table.state, builder: (column) => column);

  GeneratedColumn<String> get error =>
      $composableBuilder(column: $table.error, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get completedAt => $composableBuilder(
    column: $table.completedAt,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get auto =>
      $composableBuilder(column: $table.auto, builder: (column) => column);
}

class $$DownloadsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $DownloadsTable,
          DownloadRow,
          $$DownloadsTableFilterComposer,
          $$DownloadsTableOrderingComposer,
          $$DownloadsTableAnnotationComposer,
          $$DownloadsTableCreateCompanionBuilder,
          $$DownloadsTableUpdateCompanionBuilder,
          (
            DownloadRow,
            BaseReferences<_$AppDatabase, $DownloadsTable, DownloadRow>,
          ),
          DownloadRow,
          PrefetchHooks Function()
        > {
  $$DownloadsTableTableManager(_$AppDatabase db, $DownloadsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$DownloadsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$DownloadsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$DownloadsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> feedUrl = const Value.absent(),
                Value<String> guid = const Value.absent(),
                Value<String> localPath = const Value.absent(),
                Value<int> bytes = const Value.absent(),
                Value<int?> total = const Value.absent(),
                Value<String> state = const Value.absent(),
                Value<String?> error = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime?> completedAt = const Value.absent(),
                Value<bool> auto = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => DownloadsCompanion(
                feedUrl: feedUrl,
                guid: guid,
                localPath: localPath,
                bytes: bytes,
                total: total,
                state: state,
                error: error,
                createdAt: createdAt,
                completedAt: completedAt,
                auto: auto,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String feedUrl,
                required String guid,
                required String localPath,
                Value<int> bytes = const Value.absent(),
                Value<int?> total = const Value.absent(),
                required String state,
                Value<String?> error = const Value.absent(),
                required DateTime createdAt,
                Value<DateTime?> completedAt = const Value.absent(),
                Value<bool> auto = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => DownloadsCompanion.insert(
                feedUrl: feedUrl,
                guid: guid,
                localPath: localPath,
                bytes: bytes,
                total: total,
                state: state,
                error: error,
                createdAt: createdAt,
                completedAt: completedAt,
                auto: auto,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$DownloadsTable, DownloadRow>(table),
                  BaseReferences<_$AppDatabase, $DownloadsTable, DownloadRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$DownloadsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $DownloadsTable,
      DownloadRow,
      $$DownloadsTableFilterComposer,
      $$DownloadsTableOrderingComposer,
      $$DownloadsTableAnnotationComposer,
      $$DownloadsTableCreateCompanionBuilder,
      $$DownloadsTableUpdateCompanionBuilder,
      (
        DownloadRow,
        BaseReferences<_$AppDatabase, $DownloadsTable, DownloadRow>,
      ),
      DownloadRow,
      PrefetchHooks Function()
    >;
typedef $$PodcastDownloadSettingsTableCreateCompanionBuilder =
    PodcastDownloadSettingsCompanion Function({
      required String feedUrl,
      Value<bool> autoDownload,
      Value<int> keepLimit,
      Value<DateTime?> enabledAt,
      Value<int> generation,
      Value<int> rowid,
    });
typedef $$PodcastDownloadSettingsTableUpdateCompanionBuilder =
    PodcastDownloadSettingsCompanion Function({
      Value<String> feedUrl,
      Value<bool> autoDownload,
      Value<int> keepLimit,
      Value<DateTime?> enabledAt,
      Value<int> generation,
      Value<int> rowid,
    });

class $$PodcastDownloadSettingsTableFilterComposer
    extends Composer<_$AppDatabase, $PodcastDownloadSettingsTable> {
  $$PodcastDownloadSettingsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get autoDownload => $composableBuilder(
    column: $table.autoDownload,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get keepLimit => $composableBuilder(
    column: $table.keepLimit,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get enabledAt => $composableBuilder(
    column: $table.enabledAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get generation => $composableBuilder(
    column: $table.generation,
    builder: (column) => ColumnFilters(column),
  );
}

class $$PodcastDownloadSettingsTableOrderingComposer
    extends Composer<_$AppDatabase, $PodcastDownloadSettingsTable> {
  $$PodcastDownloadSettingsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get autoDownload => $composableBuilder(
    column: $table.autoDownload,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get keepLimit => $composableBuilder(
    column: $table.keepLimit,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get enabledAt => $composableBuilder(
    column: $table.enabledAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get generation => $composableBuilder(
    column: $table.generation,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$PodcastDownloadSettingsTableAnnotationComposer
    extends Composer<_$AppDatabase, $PodcastDownloadSettingsTable> {
  $$PodcastDownloadSettingsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get feedUrl =>
      $composableBuilder(column: $table.feedUrl, builder: (column) => column);

  GeneratedColumn<bool> get autoDownload => $composableBuilder(
    column: $table.autoDownload,
    builder: (column) => column,
  );

  GeneratedColumn<int> get keepLimit =>
      $composableBuilder(column: $table.keepLimit, builder: (column) => column);

  GeneratedColumn<DateTime> get enabledAt =>
      $composableBuilder(column: $table.enabledAt, builder: (column) => column);

  GeneratedColumn<int> get generation => $composableBuilder(
    column: $table.generation,
    builder: (column) => column,
  );
}

class $$PodcastDownloadSettingsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $PodcastDownloadSettingsTable,
          PodcastDownloadSettingsRow,
          $$PodcastDownloadSettingsTableFilterComposer,
          $$PodcastDownloadSettingsTableOrderingComposer,
          $$PodcastDownloadSettingsTableAnnotationComposer,
          $$PodcastDownloadSettingsTableCreateCompanionBuilder,
          $$PodcastDownloadSettingsTableUpdateCompanionBuilder,
          (
            PodcastDownloadSettingsRow,
            BaseReferences<
              _$AppDatabase,
              $PodcastDownloadSettingsTable,
              PodcastDownloadSettingsRow
            >,
          ),
          PodcastDownloadSettingsRow,
          PrefetchHooks Function()
        > {
  $$PodcastDownloadSettingsTableTableManager(
    _$AppDatabase db,
    $PodcastDownloadSettingsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PodcastDownloadSettingsTableFilterComposer(
                $db: db,
                $table: table,
              ),
          createOrderingComposer: () =>
              $$PodcastDownloadSettingsTableOrderingComposer(
                $db: db,
                $table: table,
              ),
          createComputedFieldComposer: () =>
              $$PodcastDownloadSettingsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> feedUrl = const Value.absent(),
                Value<bool> autoDownload = const Value.absent(),
                Value<int> keepLimit = const Value.absent(),
                Value<DateTime?> enabledAt = const Value.absent(),
                Value<int> generation = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PodcastDownloadSettingsCompanion(
                feedUrl: feedUrl,
                autoDownload: autoDownload,
                keepLimit: keepLimit,
                enabledAt: enabledAt,
                generation: generation,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String feedUrl,
                Value<bool> autoDownload = const Value.absent(),
                Value<int> keepLimit = const Value.absent(),
                Value<DateTime?> enabledAt = const Value.absent(),
                Value<int> generation = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PodcastDownloadSettingsCompanion.insert(
                feedUrl: feedUrl,
                autoDownload: autoDownload,
                keepLimit: keepLimit,
                enabledAt: enabledAt,
                generation: generation,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<
                    $PodcastDownloadSettingsTable,
                    PodcastDownloadSettingsRow
                  >(table),
                  BaseReferences<
                    _$AppDatabase,
                    $PodcastDownloadSettingsTable,
                    PodcastDownloadSettingsRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$PodcastDownloadSettingsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $PodcastDownloadSettingsTable,
      PodcastDownloadSettingsRow,
      $$PodcastDownloadSettingsTableFilterComposer,
      $$PodcastDownloadSettingsTableOrderingComposer,
      $$PodcastDownloadSettingsTableAnnotationComposer,
      $$PodcastDownloadSettingsTableCreateCompanionBuilder,
      $$PodcastDownloadSettingsTableUpdateCompanionBuilder,
      (
        PodcastDownloadSettingsRow,
        BaseReferences<
          _$AppDatabase,
          $PodcastDownloadSettingsTable,
          PodcastDownloadSettingsRow
        >,
      ),
      PodcastDownloadSettingsRow,
      PrefetchHooks Function()
    >;
typedef $$AutoDownloadDecisionsTableCreateCompanionBuilder =
    AutoDownloadDecisionsCompanion Function({
      required String feedUrl,
      required String guid,
      required DateTime decidedAt,
      Value<int> rowid,
    });
typedef $$AutoDownloadDecisionsTableUpdateCompanionBuilder =
    AutoDownloadDecisionsCompanion Function({
      Value<String> feedUrl,
      Value<String> guid,
      Value<DateTime> decidedAt,
      Value<int> rowid,
    });

class $$AutoDownloadDecisionsTableFilterComposer
    extends Composer<_$AppDatabase, $AutoDownloadDecisionsTable> {
  $$AutoDownloadDecisionsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get decidedAt => $composableBuilder(
    column: $table.decidedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$AutoDownloadDecisionsTableOrderingComposer
    extends Composer<_$AppDatabase, $AutoDownloadDecisionsTable> {
  $$AutoDownloadDecisionsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get decidedAt => $composableBuilder(
    column: $table.decidedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$AutoDownloadDecisionsTableAnnotationComposer
    extends Composer<_$AppDatabase, $AutoDownloadDecisionsTable> {
  $$AutoDownloadDecisionsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get feedUrl =>
      $composableBuilder(column: $table.feedUrl, builder: (column) => column);

  GeneratedColumn<String> get guid =>
      $composableBuilder(column: $table.guid, builder: (column) => column);

  GeneratedColumn<DateTime> get decidedAt =>
      $composableBuilder(column: $table.decidedAt, builder: (column) => column);
}

class $$AutoDownloadDecisionsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $AutoDownloadDecisionsTable,
          AutoDownloadDecisionRow,
          $$AutoDownloadDecisionsTableFilterComposer,
          $$AutoDownloadDecisionsTableOrderingComposer,
          $$AutoDownloadDecisionsTableAnnotationComposer,
          $$AutoDownloadDecisionsTableCreateCompanionBuilder,
          $$AutoDownloadDecisionsTableUpdateCompanionBuilder,
          (
            AutoDownloadDecisionRow,
            BaseReferences<
              _$AppDatabase,
              $AutoDownloadDecisionsTable,
              AutoDownloadDecisionRow
            >,
          ),
          AutoDownloadDecisionRow,
          PrefetchHooks Function()
        > {
  $$AutoDownloadDecisionsTableTableManager(
    _$AppDatabase db,
    $AutoDownloadDecisionsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$AutoDownloadDecisionsTableFilterComposer(
                $db: db,
                $table: table,
              ),
          createOrderingComposer: () =>
              $$AutoDownloadDecisionsTableOrderingComposer(
                $db: db,
                $table: table,
              ),
          createComputedFieldComposer: () =>
              $$AutoDownloadDecisionsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> feedUrl = const Value.absent(),
                Value<String> guid = const Value.absent(),
                Value<DateTime> decidedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AutoDownloadDecisionsCompanion(
                feedUrl: feedUrl,
                guid: guid,
                decidedAt: decidedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String feedUrl,
                required String guid,
                required DateTime decidedAt,
                Value<int> rowid = const Value.absent(),
              }) => AutoDownloadDecisionsCompanion.insert(
                feedUrl: feedUrl,
                guid: guid,
                decidedAt: decidedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<
                    $AutoDownloadDecisionsTable,
                    AutoDownloadDecisionRow
                  >(table),
                  BaseReferences<
                    _$AppDatabase,
                    $AutoDownloadDecisionsTable,
                    AutoDownloadDecisionRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$AutoDownloadDecisionsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $AutoDownloadDecisionsTable,
      AutoDownloadDecisionRow,
      $$AutoDownloadDecisionsTableFilterComposer,
      $$AutoDownloadDecisionsTableOrderingComposer,
      $$AutoDownloadDecisionsTableAnnotationComposer,
      $$AutoDownloadDecisionsTableCreateCompanionBuilder,
      $$AutoDownloadDecisionsTableUpdateCompanionBuilder,
      (
        AutoDownloadDecisionRow,
        BaseReferences<
          _$AppDatabase,
          $AutoDownloadDecisionsTable,
          AutoDownloadDecisionRow
        >,
      ),
      AutoDownloadDecisionRow,
      PrefetchHooks Function()
    >;
typedef $$SyncOutboxTableCreateCompanionBuilder = SyncOutboxCompanion Function({
  required String kind,
  required String itemKey,
  required int enqueuedAt,
  Value<int> rowid,
});
typedef $$SyncOutboxTableUpdateCompanionBuilder = SyncOutboxCompanion Function({
  Value<String> kind,
  Value<String> itemKey,
  Value<int> enqueuedAt,
  Value<int> rowid,
});

class $$SyncOutboxTableFilterComposer
    extends Composer<_$AppDatabase, $SyncOutboxTable> {
  $$SyncOutboxTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get itemKey => $composableBuilder(
    column: $table.itemKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get enqueuedAt => $composableBuilder(
    column: $table.enqueuedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SyncOutboxTableOrderingComposer
    extends Composer<_$AppDatabase, $SyncOutboxTable> {
  $$SyncOutboxTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get itemKey => $composableBuilder(
    column: $table.itemKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get enqueuedAt => $composableBuilder(
    column: $table.enqueuedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SyncOutboxTableAnnotationComposer
    extends Composer<_$AppDatabase, $SyncOutboxTable> {
  $$SyncOutboxTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<String> get itemKey =>
      $composableBuilder(column: $table.itemKey, builder: (column) => column);

  GeneratedColumn<int> get enqueuedAt => $composableBuilder(
    column: $table.enqueuedAt,
    builder: (column) => column,
  );
}

class $$SyncOutboxTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $SyncOutboxTable,
          SyncOutboxRow,
          $$SyncOutboxTableFilterComposer,
          $$SyncOutboxTableOrderingComposer,
          $$SyncOutboxTableAnnotationComposer,
          $$SyncOutboxTableCreateCompanionBuilder,
          $$SyncOutboxTableUpdateCompanionBuilder,
          (
            SyncOutboxRow,
            BaseReferences<_$AppDatabase, $SyncOutboxTable, SyncOutboxRow>,
          ),
          SyncOutboxRow,
          PrefetchHooks Function()
        > {
  $$SyncOutboxTableTableManager(_$AppDatabase db, $SyncOutboxTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SyncOutboxTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SyncOutboxTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SyncOutboxTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> kind = const Value.absent(),
                Value<String> itemKey = const Value.absent(),
                Value<int> enqueuedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SyncOutboxCompanion(
                kind: kind,
                itemKey: itemKey,
                enqueuedAt: enqueuedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String kind,
                required String itemKey,
                required int enqueuedAt,
                Value<int> rowid = const Value.absent(),
              }) => SyncOutboxCompanion.insert(
                kind: kind,
                itemKey: itemKey,
                enqueuedAt: enqueuedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$SyncOutboxTable, SyncOutboxRow>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $SyncOutboxTable,
                    SyncOutboxRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SyncOutboxTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $SyncOutboxTable,
      SyncOutboxRow,
      $$SyncOutboxTableFilterComposer,
      $$SyncOutboxTableOrderingComposer,
      $$SyncOutboxTableAnnotationComposer,
      $$SyncOutboxTableCreateCompanionBuilder,
      $$SyncOutboxTableUpdateCompanionBuilder,
      (
        SyncOutboxRow,
        BaseReferences<_$AppDatabase, $SyncOutboxTable, SyncOutboxRow>,
      ),
      SyncOutboxRow,
      PrefetchHooks Function()
    >;
typedef $$SettingStampsTableCreateCompanionBuilder =
    SettingStampsCompanion Function({
      required String key,
      required DateTime updatedAt,
      required String deviceId,
      Value<int> rowid,
    });
typedef $$SettingStampsTableUpdateCompanionBuilder =
    SettingStampsCompanion Function({
      Value<String> key,
      Value<DateTime> updatedAt,
      Value<String> deviceId,
      Value<int> rowid,
    });

class $$SettingStampsTableFilterComposer
    extends Composer<_$AppDatabase, $SettingStampsTable> {
  $$SettingStampsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SettingStampsTableOrderingComposer
    extends Composer<_$AppDatabase, $SettingStampsTable> {
  $$SettingStampsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SettingStampsTableAnnotationComposer
    extends Composer<_$AppDatabase, $SettingStampsTable> {
  $$SettingStampsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<String> get deviceId =>
      $composableBuilder(column: $table.deviceId, builder: (column) => column);
}

class $$SettingStampsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $SettingStampsTable,
          SettingStampRow,
          $$SettingStampsTableFilterComposer,
          $$SettingStampsTableOrderingComposer,
          $$SettingStampsTableAnnotationComposer,
          $$SettingStampsTableCreateCompanionBuilder,
          $$SettingStampsTableUpdateCompanionBuilder,
          (
            SettingStampRow,
            BaseReferences<_$AppDatabase, $SettingStampsTable, SettingStampRow>,
          ),
          SettingStampRow,
          PrefetchHooks Function()
        > {
  $$SettingStampsTableTableManager(_$AppDatabase db, $SettingStampsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SettingStampsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SettingStampsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SettingStampsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> key = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<String> deviceId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SettingStampsCompanion(
                key: key,
                updatedAt: updatedAt,
                deviceId: deviceId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String key,
                required DateTime updatedAt,
                required String deviceId,
                Value<int> rowid = const Value.absent(),
              }) => SettingStampsCompanion.insert(
                key: key,
                updatedAt: updatedAt,
                deviceId: deviceId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$SettingStampsTable, SettingStampRow>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $SettingStampsTable,
                    SettingStampRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SettingStampsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $SettingStampsTable,
      SettingStampRow,
      $$SettingStampsTableFilterComposer,
      $$SettingStampsTableOrderingComposer,
      $$SettingStampsTableAnnotationComposer,
      $$SettingStampsTableCreateCompanionBuilder,
      $$SettingStampsTableUpdateCompanionBuilder,
      (
        SettingStampRow,
        BaseReferences<_$AppDatabase, $SettingStampsTable, SettingStampRow>,
      ),
      SettingStampRow,
      PrefetchHooks Function()
    >;
typedef $$SyncQueueRetainedTableCreateCompanionBuilder =
    SyncQueueRetainedCompanion Function({
      required String feedUrl,
      required String guid,
      Value<int> rowid,
    });
typedef $$SyncQueueRetainedTableUpdateCompanionBuilder =
    SyncQueueRetainedCompanion Function({
      Value<String> feedUrl,
      Value<String> guid,
      Value<int> rowid,
    });

class $$SyncQueueRetainedTableFilterComposer
    extends Composer<_$AppDatabase, $SyncQueueRetainedTable> {
  $$SyncQueueRetainedTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SyncQueueRetainedTableOrderingComposer
    extends Composer<_$AppDatabase, $SyncQueueRetainedTable> {
  $$SyncQueueRetainedTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SyncQueueRetainedTableAnnotationComposer
    extends Composer<_$AppDatabase, $SyncQueueRetainedTable> {
  $$SyncQueueRetainedTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get feedUrl =>
      $composableBuilder(column: $table.feedUrl, builder: (column) => column);

  GeneratedColumn<String> get guid =>
      $composableBuilder(column: $table.guid, builder: (column) => column);
}

class $$SyncQueueRetainedTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $SyncQueueRetainedTable,
          SyncQueueRetainedRow,
          $$SyncQueueRetainedTableFilterComposer,
          $$SyncQueueRetainedTableOrderingComposer,
          $$SyncQueueRetainedTableAnnotationComposer,
          $$SyncQueueRetainedTableCreateCompanionBuilder,
          $$SyncQueueRetainedTableUpdateCompanionBuilder,
          (
            SyncQueueRetainedRow,
            BaseReferences<
              _$AppDatabase,
              $SyncQueueRetainedTable,
              SyncQueueRetainedRow
            >,
          ),
          SyncQueueRetainedRow,
          PrefetchHooks Function()
        > {
  $$SyncQueueRetainedTableTableManager(
    _$AppDatabase db,
    $SyncQueueRetainedTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SyncQueueRetainedTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SyncQueueRetainedTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SyncQueueRetainedTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> feedUrl = const Value.absent(),
                Value<String> guid = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SyncQueueRetainedCompanion(
                feedUrl: feedUrl,
                guid: guid,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String feedUrl,
                required String guid,
                Value<int> rowid = const Value.absent(),
              }) => SyncQueueRetainedCompanion.insert(
                feedUrl: feedUrl,
                guid: guid,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$SyncQueueRetainedTable, SyncQueueRetainedRow>(
                    table,
                  ),
                  BaseReferences<
                    _$AppDatabase,
                    $SyncQueueRetainedTable,
                    SyncQueueRetainedRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SyncQueueRetainedTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $SyncQueueRetainedTable,
      SyncQueueRetainedRow,
      $$SyncQueueRetainedTableFilterComposer,
      $$SyncQueueRetainedTableOrderingComposer,
      $$SyncQueueRetainedTableAnnotationComposer,
      $$SyncQueueRetainedTableCreateCompanionBuilder,
      $$SyncQueueRetainedTableUpdateCompanionBuilder,
      (
        SyncQueueRetainedRow,
        BaseReferences<
          _$AppDatabase,
          $SyncQueueRetainedTable,
          SyncQueueRetainedRow
        >,
      ),
      SyncQueueRetainedRow,
      PrefetchHooks Function()
    >;
typedef $$PodcastPlaybackSettingsTableCreateCompanionBuilder =
    PodcastPlaybackSettingsCompanion Function({
      required String feedUrl,
      Value<double?> speed,
      Value<int> skipIntroSeconds,
      Value<int> skipOutroSeconds,
      Value<String?> trimLevel,
      Value<bool?> voiceBoost,
      Value<bool?> skipSponsorChapters,
      Value<String?> autoTranscribe,
      required DateTime updatedAt,
      required String deviceId,
      Value<int> rowid,
    });
typedef $$PodcastPlaybackSettingsTableUpdateCompanionBuilder =
    PodcastPlaybackSettingsCompanion Function({
      Value<String> feedUrl,
      Value<double?> speed,
      Value<int> skipIntroSeconds,
      Value<int> skipOutroSeconds,
      Value<String?> trimLevel,
      Value<bool?> voiceBoost,
      Value<bool?> skipSponsorChapters,
      Value<String?> autoTranscribe,
      Value<DateTime> updatedAt,
      Value<String> deviceId,
      Value<int> rowid,
    });

class $$PodcastPlaybackSettingsTableFilterComposer
    extends Composer<_$AppDatabase, $PodcastPlaybackSettingsTable> {
  $$PodcastPlaybackSettingsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get speed => $composableBuilder(
    column: $table.speed,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get skipIntroSeconds => $composableBuilder(
    column: $table.skipIntroSeconds,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get skipOutroSeconds => $composableBuilder(
    column: $table.skipOutroSeconds,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get trimLevel => $composableBuilder(
    column: $table.trimLevel,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get voiceBoost => $composableBuilder(
    column: $table.voiceBoost,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get skipSponsorChapters => $composableBuilder(
    column: $table.skipSponsorChapters,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get autoTranscribe => $composableBuilder(
    column: $table.autoTranscribe,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnFilters(column),
  );
}

class $$PodcastPlaybackSettingsTableOrderingComposer
    extends Composer<_$AppDatabase, $PodcastPlaybackSettingsTable> {
  $$PodcastPlaybackSettingsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get speed => $composableBuilder(
    column: $table.speed,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get skipIntroSeconds => $composableBuilder(
    column: $table.skipIntroSeconds,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get skipOutroSeconds => $composableBuilder(
    column: $table.skipOutroSeconds,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get trimLevel => $composableBuilder(
    column: $table.trimLevel,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get voiceBoost => $composableBuilder(
    column: $table.voiceBoost,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get skipSponsorChapters => $composableBuilder(
    column: $table.skipSponsorChapters,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get autoTranscribe => $composableBuilder(
    column: $table.autoTranscribe,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$PodcastPlaybackSettingsTableAnnotationComposer
    extends Composer<_$AppDatabase, $PodcastPlaybackSettingsTable> {
  $$PodcastPlaybackSettingsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get feedUrl =>
      $composableBuilder(column: $table.feedUrl, builder: (column) => column);

  GeneratedColumn<double> get speed =>
      $composableBuilder(column: $table.speed, builder: (column) => column);

  GeneratedColumn<int> get skipIntroSeconds => $composableBuilder(
    column: $table.skipIntroSeconds,
    builder: (column) => column,
  );

  GeneratedColumn<int> get skipOutroSeconds => $composableBuilder(
    column: $table.skipOutroSeconds,
    builder: (column) => column,
  );

  GeneratedColumn<String> get trimLevel =>
      $composableBuilder(column: $table.trimLevel, builder: (column) => column);

  GeneratedColumn<bool> get voiceBoost => $composableBuilder(
    column: $table.voiceBoost,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get skipSponsorChapters => $composableBuilder(
    column: $table.skipSponsorChapters,
    builder: (column) => column,
  );

  GeneratedColumn<String> get autoTranscribe => $composableBuilder(
    column: $table.autoTranscribe,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<String> get deviceId =>
      $composableBuilder(column: $table.deviceId, builder: (column) => column);
}

class $$PodcastPlaybackSettingsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $PodcastPlaybackSettingsTable,
          PodcastPlaybackSettingsRow,
          $$PodcastPlaybackSettingsTableFilterComposer,
          $$PodcastPlaybackSettingsTableOrderingComposer,
          $$PodcastPlaybackSettingsTableAnnotationComposer,
          $$PodcastPlaybackSettingsTableCreateCompanionBuilder,
          $$PodcastPlaybackSettingsTableUpdateCompanionBuilder,
          (
            PodcastPlaybackSettingsRow,
            BaseReferences<
              _$AppDatabase,
              $PodcastPlaybackSettingsTable,
              PodcastPlaybackSettingsRow
            >,
          ),
          PodcastPlaybackSettingsRow,
          PrefetchHooks Function()
        > {
  $$PodcastPlaybackSettingsTableTableManager(
    _$AppDatabase db,
    $PodcastPlaybackSettingsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PodcastPlaybackSettingsTableFilterComposer(
                $db: db,
                $table: table,
              ),
          createOrderingComposer: () =>
              $$PodcastPlaybackSettingsTableOrderingComposer(
                $db: db,
                $table: table,
              ),
          createComputedFieldComposer: () =>
              $$PodcastPlaybackSettingsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> feedUrl = const Value.absent(),
                Value<double?> speed = const Value.absent(),
                Value<int> skipIntroSeconds = const Value.absent(),
                Value<int> skipOutroSeconds = const Value.absent(),
                Value<String?> trimLevel = const Value.absent(),
                Value<bool?> voiceBoost = const Value.absent(),
                Value<bool?> skipSponsorChapters = const Value.absent(),
                Value<String?> autoTranscribe = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<String> deviceId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PodcastPlaybackSettingsCompanion(
                feedUrl: feedUrl,
                speed: speed,
                skipIntroSeconds: skipIntroSeconds,
                skipOutroSeconds: skipOutroSeconds,
                trimLevel: trimLevel,
                voiceBoost: voiceBoost,
                skipSponsorChapters: skipSponsorChapters,
                autoTranscribe: autoTranscribe,
                updatedAt: updatedAt,
                deviceId: deviceId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String feedUrl,
                Value<double?> speed = const Value.absent(),
                Value<int> skipIntroSeconds = const Value.absent(),
                Value<int> skipOutroSeconds = const Value.absent(),
                Value<String?> trimLevel = const Value.absent(),
                Value<bool?> voiceBoost = const Value.absent(),
                Value<bool?> skipSponsorChapters = const Value.absent(),
                Value<String?> autoTranscribe = const Value.absent(),
                required DateTime updatedAt,
                required String deviceId,
                Value<int> rowid = const Value.absent(),
              }) => PodcastPlaybackSettingsCompanion.insert(
                feedUrl: feedUrl,
                speed: speed,
                skipIntroSeconds: skipIntroSeconds,
                skipOutroSeconds: skipOutroSeconds,
                trimLevel: trimLevel,
                voiceBoost: voiceBoost,
                skipSponsorChapters: skipSponsorChapters,
                autoTranscribe: autoTranscribe,
                updatedAt: updatedAt,
                deviceId: deviceId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<
                    $PodcastPlaybackSettingsTable,
                    PodcastPlaybackSettingsRow
                  >(table),
                  BaseReferences<
                    _$AppDatabase,
                    $PodcastPlaybackSettingsTable,
                    PodcastPlaybackSettingsRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$PodcastPlaybackSettingsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $PodcastPlaybackSettingsTable,
      PodcastPlaybackSettingsRow,
      $$PodcastPlaybackSettingsTableFilterComposer,
      $$PodcastPlaybackSettingsTableOrderingComposer,
      $$PodcastPlaybackSettingsTableAnnotationComposer,
      $$PodcastPlaybackSettingsTableCreateCompanionBuilder,
      $$PodcastPlaybackSettingsTableUpdateCompanionBuilder,
      (
        PodcastPlaybackSettingsRow,
        BaseReferences<
          _$AppDatabase,
          $PodcastPlaybackSettingsTable,
          PodcastPlaybackSettingsRow
        >,
      ),
      PodcastPlaybackSettingsRow,
      PrefetchHooks Function()
    >;
typedef $$ListeningHistoryTableCreateCompanionBuilder =
    ListeningHistoryCompanion Function({
      required String feedUrl,
      required String guid,
      required DateTime listenedAt,
      required String episodeTitle,
      required String podcastTitle,
      Value<String> imageUrl,
      required String enclosureUrl,
      Value<int> durationMs,
      Value<DateTime?> publishedAt,
      Value<bool> removed,
      required DateTime updatedAt,
      required String deviceId,
      Value<int> rowid,
    });
typedef $$ListeningHistoryTableUpdateCompanionBuilder =
    ListeningHistoryCompanion Function({
      Value<String> feedUrl,
      Value<String> guid,
      Value<DateTime> listenedAt,
      Value<String> episodeTitle,
      Value<String> podcastTitle,
      Value<String> imageUrl,
      Value<String> enclosureUrl,
      Value<int> durationMs,
      Value<DateTime?> publishedAt,
      Value<bool> removed,
      Value<DateTime> updatedAt,
      Value<String> deviceId,
      Value<int> rowid,
    });

class $$ListeningHistoryTableFilterComposer
    extends Composer<_$AppDatabase, $ListeningHistoryTable> {
  $$ListeningHistoryTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get listenedAt => $composableBuilder(
    column: $table.listenedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get episodeTitle => $composableBuilder(
    column: $table.episodeTitle,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get podcastTitle => $composableBuilder(
    column: $table.podcastTitle,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get imageUrl => $composableBuilder(
    column: $table.imageUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get enclosureUrl => $composableBuilder(
    column: $table.enclosureUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get publishedAt => $composableBuilder(
    column: $table.publishedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get removed => $composableBuilder(
    column: $table.removed,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ListeningHistoryTableOrderingComposer
    extends Composer<_$AppDatabase, $ListeningHistoryTable> {
  $$ListeningHistoryTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get listenedAt => $composableBuilder(
    column: $table.listenedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get episodeTitle => $composableBuilder(
    column: $table.episodeTitle,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get podcastTitle => $composableBuilder(
    column: $table.podcastTitle,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get imageUrl => $composableBuilder(
    column: $table.imageUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get enclosureUrl => $composableBuilder(
    column: $table.enclosureUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get publishedAt => $composableBuilder(
    column: $table.publishedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get removed => $composableBuilder(
    column: $table.removed,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ListeningHistoryTableAnnotationComposer
    extends Composer<_$AppDatabase, $ListeningHistoryTable> {
  $$ListeningHistoryTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get feedUrl =>
      $composableBuilder(column: $table.feedUrl, builder: (column) => column);

  GeneratedColumn<String> get guid =>
      $composableBuilder(column: $table.guid, builder: (column) => column);

  GeneratedColumn<DateTime> get listenedAt => $composableBuilder(
    column: $table.listenedAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get episodeTitle => $composableBuilder(
    column: $table.episodeTitle,
    builder: (column) => column,
  );

  GeneratedColumn<String> get podcastTitle => $composableBuilder(
    column: $table.podcastTitle,
    builder: (column) => column,
  );

  GeneratedColumn<String> get imageUrl =>
      $composableBuilder(column: $table.imageUrl, builder: (column) => column);

  GeneratedColumn<String> get enclosureUrl => $composableBuilder(
    column: $table.enclosureUrl,
    builder: (column) => column,
  );

  GeneratedColumn<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get publishedAt => $composableBuilder(
    column: $table.publishedAt,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get removed =>
      $composableBuilder(column: $table.removed, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<String> get deviceId =>
      $composableBuilder(column: $table.deviceId, builder: (column) => column);
}

class $$ListeningHistoryTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ListeningHistoryTable,
          ListeningHistoryRow,
          $$ListeningHistoryTableFilterComposer,
          $$ListeningHistoryTableOrderingComposer,
          $$ListeningHistoryTableAnnotationComposer,
          $$ListeningHistoryTableCreateCompanionBuilder,
          $$ListeningHistoryTableUpdateCompanionBuilder,
          (
            ListeningHistoryRow,
            BaseReferences<
              _$AppDatabase,
              $ListeningHistoryTable,
              ListeningHistoryRow
            >,
          ),
          ListeningHistoryRow,
          PrefetchHooks Function()
        > {
  $$ListeningHistoryTableTableManager(
    _$AppDatabase db,
    $ListeningHistoryTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ListeningHistoryTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ListeningHistoryTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ListeningHistoryTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> feedUrl = const Value.absent(),
                Value<String> guid = const Value.absent(),
                Value<DateTime> listenedAt = const Value.absent(),
                Value<String> episodeTitle = const Value.absent(),
                Value<String> podcastTitle = const Value.absent(),
                Value<String> imageUrl = const Value.absent(),
                Value<String> enclosureUrl = const Value.absent(),
                Value<int> durationMs = const Value.absent(),
                Value<DateTime?> publishedAt = const Value.absent(),
                Value<bool> removed = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<String> deviceId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ListeningHistoryCompanion(
                feedUrl: feedUrl,
                guid: guid,
                listenedAt: listenedAt,
                episodeTitle: episodeTitle,
                podcastTitle: podcastTitle,
                imageUrl: imageUrl,
                enclosureUrl: enclosureUrl,
                durationMs: durationMs,
                publishedAt: publishedAt,
                removed: removed,
                updatedAt: updatedAt,
                deviceId: deviceId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String feedUrl,
                required String guid,
                required DateTime listenedAt,
                required String episodeTitle,
                required String podcastTitle,
                Value<String> imageUrl = const Value.absent(),
                required String enclosureUrl,
                Value<int> durationMs = const Value.absent(),
                Value<DateTime?> publishedAt = const Value.absent(),
                Value<bool> removed = const Value.absent(),
                required DateTime updatedAt,
                required String deviceId,
                Value<int> rowid = const Value.absent(),
              }) => ListeningHistoryCompanion.insert(
                feedUrl: feedUrl,
                guid: guid,
                listenedAt: listenedAt,
                episodeTitle: episodeTitle,
                podcastTitle: podcastTitle,
                imageUrl: imageUrl,
                enclosureUrl: enclosureUrl,
                durationMs: durationMs,
                publishedAt: publishedAt,
                removed: removed,
                updatedAt: updatedAt,
                deviceId: deviceId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ListeningHistoryTable, ListeningHistoryRow>(
                    table,
                  ),
                  BaseReferences<
                    _$AppDatabase,
                    $ListeningHistoryTable,
                    ListeningHistoryRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ListeningHistoryTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ListeningHistoryTable,
      ListeningHistoryRow,
      $$ListeningHistoryTableFilterComposer,
      $$ListeningHistoryTableOrderingComposer,
      $$ListeningHistoryTableAnnotationComposer,
      $$ListeningHistoryTableCreateCompanionBuilder,
      $$ListeningHistoryTableUpdateCompanionBuilder,
      (
        ListeningHistoryRow,
        BaseReferences<
          _$AppDatabase,
          $ListeningHistoryTable,
          ListeningHistoryRow
        >,
      ),
      ListeningHistoryRow,
      PrefetchHooks Function()
    >;
typedef $$ListeningStatsTableCreateCompanionBuilder =
    ListeningStatsCompanion Function({
      required String day,
      required String feedUrl,
      required String deviceId,
      Value<int> listenedMs,
      Value<int> speedSavedMs,
      Value<int> skipSavedMs,
      Value<int> trimSavedMs,
      required DateTime updatedAt,
      Value<int> rowid,
    });
typedef $$ListeningStatsTableUpdateCompanionBuilder =
    ListeningStatsCompanion Function({
      Value<String> day,
      Value<String> feedUrl,
      Value<String> deviceId,
      Value<int> listenedMs,
      Value<int> speedSavedMs,
      Value<int> skipSavedMs,
      Value<int> trimSavedMs,
      Value<DateTime> updatedAt,
      Value<int> rowid,
    });

class $$ListeningStatsTableFilterComposer
    extends Composer<_$AppDatabase, $ListeningStatsTable> {
  $$ListeningStatsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get day => $composableBuilder(
    column: $table.day,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get listenedMs => $composableBuilder(
    column: $table.listenedMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get speedSavedMs => $composableBuilder(
    column: $table.speedSavedMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get skipSavedMs => $composableBuilder(
    column: $table.skipSavedMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get trimSavedMs => $composableBuilder(
    column: $table.trimSavedMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ListeningStatsTableOrderingComposer
    extends Composer<_$AppDatabase, $ListeningStatsTable> {
  $$ListeningStatsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get day => $composableBuilder(
    column: $table.day,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get listenedMs => $composableBuilder(
    column: $table.listenedMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get speedSavedMs => $composableBuilder(
    column: $table.speedSavedMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get skipSavedMs => $composableBuilder(
    column: $table.skipSavedMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get trimSavedMs => $composableBuilder(
    column: $table.trimSavedMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ListeningStatsTableAnnotationComposer
    extends Composer<_$AppDatabase, $ListeningStatsTable> {
  $$ListeningStatsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get day =>
      $composableBuilder(column: $table.day, builder: (column) => column);

  GeneratedColumn<String> get feedUrl =>
      $composableBuilder(column: $table.feedUrl, builder: (column) => column);

  GeneratedColumn<String> get deviceId =>
      $composableBuilder(column: $table.deviceId, builder: (column) => column);

  GeneratedColumn<int> get listenedMs => $composableBuilder(
    column: $table.listenedMs,
    builder: (column) => column,
  );

  GeneratedColumn<int> get speedSavedMs => $composableBuilder(
    column: $table.speedSavedMs,
    builder: (column) => column,
  );

  GeneratedColumn<int> get skipSavedMs => $composableBuilder(
    column: $table.skipSavedMs,
    builder: (column) => column,
  );

  GeneratedColumn<int> get trimSavedMs => $composableBuilder(
    column: $table.trimSavedMs,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$ListeningStatsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ListeningStatsTable,
          ListeningStatRow,
          $$ListeningStatsTableFilterComposer,
          $$ListeningStatsTableOrderingComposer,
          $$ListeningStatsTableAnnotationComposer,
          $$ListeningStatsTableCreateCompanionBuilder,
          $$ListeningStatsTableUpdateCompanionBuilder,
          (
            ListeningStatRow,
            BaseReferences<
              _$AppDatabase,
              $ListeningStatsTable,
              ListeningStatRow
            >,
          ),
          ListeningStatRow,
          PrefetchHooks Function()
        > {
  $$ListeningStatsTableTableManager(
    _$AppDatabase db,
    $ListeningStatsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ListeningStatsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ListeningStatsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ListeningStatsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> day = const Value.absent(),
                Value<String> feedUrl = const Value.absent(),
                Value<String> deviceId = const Value.absent(),
                Value<int> listenedMs = const Value.absent(),
                Value<int> speedSavedMs = const Value.absent(),
                Value<int> skipSavedMs = const Value.absent(),
                Value<int> trimSavedMs = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ListeningStatsCompanion(
                day: day,
                feedUrl: feedUrl,
                deviceId: deviceId,
                listenedMs: listenedMs,
                speedSavedMs: speedSavedMs,
                skipSavedMs: skipSavedMs,
                trimSavedMs: trimSavedMs,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String day,
                required String feedUrl,
                required String deviceId,
                Value<int> listenedMs = const Value.absent(),
                Value<int> speedSavedMs = const Value.absent(),
                Value<int> skipSavedMs = const Value.absent(),
                Value<int> trimSavedMs = const Value.absent(),
                required DateTime updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => ListeningStatsCompanion.insert(
                day: day,
                feedUrl: feedUrl,
                deviceId: deviceId,
                listenedMs: listenedMs,
                speedSavedMs: speedSavedMs,
                skipSavedMs: skipSavedMs,
                trimSavedMs: trimSavedMs,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ListeningStatsTable, ListeningStatRow>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $ListeningStatsTable,
                    ListeningStatRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ListeningStatsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ListeningStatsTable,
      ListeningStatRow,
      $$ListeningStatsTableFilterComposer,
      $$ListeningStatsTableOrderingComposer,
      $$ListeningStatsTableAnnotationComposer,
      $$ListeningStatsTableCreateCompanionBuilder,
      $$ListeningStatsTableUpdateCompanionBuilder,
      (
        ListeningStatRow,
        BaseReferences<_$AppDatabase, $ListeningStatsTable, ListeningStatRow>,
      ),
      ListeningStatRow,
      PrefetchHooks Function()
    >;
typedef $$EpisodeArchiveTableCreateCompanionBuilder =
    EpisodeArchiveCompanion Function({
      required String feedUrl,
      required String guid,
      Value<bool> archived,
      required DateTime updatedAt,
      required String deviceId,
      Value<int> rowid,
    });
typedef $$EpisodeArchiveTableUpdateCompanionBuilder =
    EpisodeArchiveCompanion Function({
      Value<String> feedUrl,
      Value<String> guid,
      Value<bool> archived,
      Value<DateTime> updatedAt,
      Value<String> deviceId,
      Value<int> rowid,
    });

class $$EpisodeArchiveTableFilterComposer
    extends Composer<_$AppDatabase, $EpisodeArchiveTable> {
  $$EpisodeArchiveTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get archived => $composableBuilder(
    column: $table.archived,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnFilters(column),
  );
}

class $$EpisodeArchiveTableOrderingComposer
    extends Composer<_$AppDatabase, $EpisodeArchiveTable> {
  $$EpisodeArchiveTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get archived => $composableBuilder(
    column: $table.archived,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$EpisodeArchiveTableAnnotationComposer
    extends Composer<_$AppDatabase, $EpisodeArchiveTable> {
  $$EpisodeArchiveTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get feedUrl =>
      $composableBuilder(column: $table.feedUrl, builder: (column) => column);

  GeneratedColumn<String> get guid =>
      $composableBuilder(column: $table.guid, builder: (column) => column);

  GeneratedColumn<bool> get archived =>
      $composableBuilder(column: $table.archived, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<String> get deviceId =>
      $composableBuilder(column: $table.deviceId, builder: (column) => column);
}

class $$EpisodeArchiveTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $EpisodeArchiveTable,
          EpisodeArchiveRow,
          $$EpisodeArchiveTableFilterComposer,
          $$EpisodeArchiveTableOrderingComposer,
          $$EpisodeArchiveTableAnnotationComposer,
          $$EpisodeArchiveTableCreateCompanionBuilder,
          $$EpisodeArchiveTableUpdateCompanionBuilder,
          (
            EpisodeArchiveRow,
            BaseReferences<
              _$AppDatabase,
              $EpisodeArchiveTable,
              EpisodeArchiveRow
            >,
          ),
          EpisodeArchiveRow,
          PrefetchHooks Function()
        > {
  $$EpisodeArchiveTableTableManager(
    _$AppDatabase db,
    $EpisodeArchiveTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$EpisodeArchiveTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$EpisodeArchiveTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$EpisodeArchiveTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> feedUrl = const Value.absent(),
                Value<String> guid = const Value.absent(),
                Value<bool> archived = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<String> deviceId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => EpisodeArchiveCompanion(
                feedUrl: feedUrl,
                guid: guid,
                archived: archived,
                updatedAt: updatedAt,
                deviceId: deviceId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String feedUrl,
                required String guid,
                Value<bool> archived = const Value.absent(),
                required DateTime updatedAt,
                required String deviceId,
                Value<int> rowid = const Value.absent(),
              }) => EpisodeArchiveCompanion.insert(
                feedUrl: feedUrl,
                guid: guid,
                archived: archived,
                updatedAt: updatedAt,
                deviceId: deviceId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$EpisodeArchiveTable, EpisodeArchiveRow>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $EpisodeArchiveTable,
                    EpisodeArchiveRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$EpisodeArchiveTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $EpisodeArchiveTable,
      EpisodeArchiveRow,
      $$EpisodeArchiveTableFilterComposer,
      $$EpisodeArchiveTableOrderingComposer,
      $$EpisodeArchiveTableAnnotationComposer,
      $$EpisodeArchiveTableCreateCompanionBuilder,
      $$EpisodeArchiveTableUpdateCompanionBuilder,
      (
        EpisodeArchiveRow,
        BaseReferences<_$AppDatabase, $EpisodeArchiveTable, EpisodeArchiveRow>,
      ),
      EpisodeArchiveRow,
      PrefetchHooks Function()
    >;
typedef $$SmartListsTableCreateCompanionBuilder = SmartListsCompanion Function({
  required String id,
  required String name,
  required String colour,
  required String definitionJson,
  Value<bool> removed,
  required DateTime updatedAt,
  required String deviceId,
  Value<int> rowid,
});
typedef $$SmartListsTableUpdateCompanionBuilder = SmartListsCompanion Function({
  Value<String> id,
  Value<String> name,
  Value<String> colour,
  Value<String> definitionJson,
  Value<bool> removed,
  Value<DateTime> updatedAt,
  Value<String> deviceId,
  Value<int> rowid,
});

class $$SmartListsTableFilterComposer
    extends Composer<_$AppDatabase, $SmartListsTable> {
  $$SmartListsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get colour => $composableBuilder(
    column: $table.colour,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get definitionJson => $composableBuilder(
    column: $table.definitionJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get removed => $composableBuilder(
    column: $table.removed,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SmartListsTableOrderingComposer
    extends Composer<_$AppDatabase, $SmartListsTable> {
  $$SmartListsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get colour => $composableBuilder(
    column: $table.colour,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get definitionJson => $composableBuilder(
    column: $table.definitionJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get removed => $composableBuilder(
    column: $table.removed,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SmartListsTableAnnotationComposer
    extends Composer<_$AppDatabase, $SmartListsTable> {
  $$SmartListsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get colour =>
      $composableBuilder(column: $table.colour, builder: (column) => column);

  GeneratedColumn<String> get definitionJson => $composableBuilder(
    column: $table.definitionJson,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get removed =>
      $composableBuilder(column: $table.removed, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<String> get deviceId =>
      $composableBuilder(column: $table.deviceId, builder: (column) => column);
}

class $$SmartListsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $SmartListsTable,
          SmartListRow,
          $$SmartListsTableFilterComposer,
          $$SmartListsTableOrderingComposer,
          $$SmartListsTableAnnotationComposer,
          $$SmartListsTableCreateCompanionBuilder,
          $$SmartListsTableUpdateCompanionBuilder,
          (
            SmartListRow,
            BaseReferences<_$AppDatabase, $SmartListsTable, SmartListRow>,
          ),
          SmartListRow,
          PrefetchHooks Function()
        > {
  $$SmartListsTableTableManager(_$AppDatabase db, $SmartListsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SmartListsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SmartListsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SmartListsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> colour = const Value.absent(),
                Value<String> definitionJson = const Value.absent(),
                Value<bool> removed = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<String> deviceId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SmartListsCompanion(
                id: id,
                name: name,
                colour: colour,
                definitionJson: definitionJson,
                removed: removed,
                updatedAt: updatedAt,
                deviceId: deviceId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String name,
                required String colour,
                required String definitionJson,
                Value<bool> removed = const Value.absent(),
                required DateTime updatedAt,
                required String deviceId,
                Value<int> rowid = const Value.absent(),
              }) => SmartListsCompanion.insert(
                id: id,
                name: name,
                colour: colour,
                definitionJson: definitionJson,
                removed: removed,
                updatedAt: updatedAt,
                deviceId: deviceId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$SmartListsTable, SmartListRow>(table),
                  BaseReferences<_$AppDatabase, $SmartListsTable, SmartListRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SmartListsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $SmartListsTable,
      SmartListRow,
      $$SmartListsTableFilterComposer,
      $$SmartListsTableOrderingComposer,
      $$SmartListsTableAnnotationComposer,
      $$SmartListsTableCreateCompanionBuilder,
      $$SmartListsTableUpdateCompanionBuilder,
      (
        SmartListRow,
        BaseReferences<_$AppDatabase, $SmartListsTable, SmartListRow>,
      ),
      SmartListRow,
      PrefetchHooks Function()
    >;
typedef $$BookmarksTableCreateCompanionBuilder = BookmarksCompanion Function({
  required String id,
  required String feedUrl,
  required String guid,
  required int positionMs,
  Value<String> note,
  required DateTime createdAt,
  Value<bool> removed,
  required DateTime updatedAt,
  required String deviceId,
  Value<int> rowid,
});
typedef $$BookmarksTableUpdateCompanionBuilder = BookmarksCompanion Function({
  Value<String> id,
  Value<String> feedUrl,
  Value<String> guid,
  Value<int> positionMs,
  Value<String> note,
  Value<DateTime> createdAt,
  Value<bool> removed,
  Value<DateTime> updatedAt,
  Value<String> deviceId,
  Value<int> rowid,
});

class $$BookmarksTableFilterComposer
    extends Composer<_$AppDatabase, $BookmarksTable> {
  $$BookmarksTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get positionMs => $composableBuilder(
    column: $table.positionMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get removed => $composableBuilder(
    column: $table.removed,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnFilters(column),
  );
}

class $$BookmarksTableOrderingComposer
    extends Composer<_$AppDatabase, $BookmarksTable> {
  $$BookmarksTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get positionMs => $composableBuilder(
    column: $table.positionMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get removed => $composableBuilder(
    column: $table.removed,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$BookmarksTableAnnotationComposer
    extends Composer<_$AppDatabase, $BookmarksTable> {
  $$BookmarksTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get feedUrl =>
      $composableBuilder(column: $table.feedUrl, builder: (column) => column);

  GeneratedColumn<String> get guid =>
      $composableBuilder(column: $table.guid, builder: (column) => column);

  GeneratedColumn<int> get positionMs => $composableBuilder(
    column: $table.positionMs,
    builder: (column) => column,
  );

  GeneratedColumn<String> get note =>
      $composableBuilder(column: $table.note, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<bool> get removed =>
      $composableBuilder(column: $table.removed, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<String> get deviceId =>
      $composableBuilder(column: $table.deviceId, builder: (column) => column);
}

class $$BookmarksTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $BookmarksTable,
          BookmarkRow,
          $$BookmarksTableFilterComposer,
          $$BookmarksTableOrderingComposer,
          $$BookmarksTableAnnotationComposer,
          $$BookmarksTableCreateCompanionBuilder,
          $$BookmarksTableUpdateCompanionBuilder,
          (
            BookmarkRow,
            BaseReferences<_$AppDatabase, $BookmarksTable, BookmarkRow>,
          ),
          BookmarkRow,
          PrefetchHooks Function()
        > {
  $$BookmarksTableTableManager(_$AppDatabase db, $BookmarksTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$BookmarksTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$BookmarksTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$BookmarksTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> feedUrl = const Value.absent(),
                Value<String> guid = const Value.absent(),
                Value<int> positionMs = const Value.absent(),
                Value<String> note = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<bool> removed = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<String> deviceId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => BookmarksCompanion(
                id: id,
                feedUrl: feedUrl,
                guid: guid,
                positionMs: positionMs,
                note: note,
                createdAt: createdAt,
                removed: removed,
                updatedAt: updatedAt,
                deviceId: deviceId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String feedUrl,
                required String guid,
                required int positionMs,
                Value<String> note = const Value.absent(),
                required DateTime createdAt,
                Value<bool> removed = const Value.absent(),
                required DateTime updatedAt,
                required String deviceId,
                Value<int> rowid = const Value.absent(),
              }) => BookmarksCompanion.insert(
                id: id,
                feedUrl: feedUrl,
                guid: guid,
                positionMs: positionMs,
                note: note,
                createdAt: createdAt,
                removed: removed,
                updatedAt: updatedAt,
                deviceId: deviceId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$BookmarksTable, BookmarkRow>(table),
                  BaseReferences<_$AppDatabase, $BookmarksTable, BookmarkRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$BookmarksTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $BookmarksTable,
      BookmarkRow,
      $$BookmarksTableFilterComposer,
      $$BookmarksTableOrderingComposer,
      $$BookmarksTableAnnotationComposer,
      $$BookmarksTableCreateCompanionBuilder,
      $$BookmarksTableUpdateCompanionBuilder,
      (
        BookmarkRow,
        BaseReferences<_$AppDatabase, $BookmarksTable, BookmarkRow>,
      ),
      BookmarkRow,
      PrefetchHooks Function()
    >;
typedef $$FoldersTableCreateCompanionBuilder = FoldersCompanion Function({
  required String id,
  required String name,
  required String colour,
  required String icon,
  required int position,
  Value<bool> removed,
  required DateTime updatedAt,
  required String deviceId,
  Value<int> rowid,
});
typedef $$FoldersTableUpdateCompanionBuilder = FoldersCompanion Function({
  Value<String> id,
  Value<String> name,
  Value<String> colour,
  Value<String> icon,
  Value<int> position,
  Value<bool> removed,
  Value<DateTime> updatedAt,
  Value<String> deviceId,
  Value<int> rowid,
});

class $$FoldersTableFilterComposer
    extends Composer<_$AppDatabase, $FoldersTable> {
  $$FoldersTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get colour => $composableBuilder(
    column: $table.colour,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get icon => $composableBuilder(
    column: $table.icon,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get removed => $composableBuilder(
    column: $table.removed,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnFilters(column),
  );
}

class $$FoldersTableOrderingComposer
    extends Composer<_$AppDatabase, $FoldersTable> {
  $$FoldersTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get colour => $composableBuilder(
    column: $table.colour,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get icon => $composableBuilder(
    column: $table.icon,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get removed => $composableBuilder(
    column: $table.removed,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$FoldersTableAnnotationComposer
    extends Composer<_$AppDatabase, $FoldersTable> {
  $$FoldersTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get colour =>
      $composableBuilder(column: $table.colour, builder: (column) => column);

  GeneratedColumn<String> get icon =>
      $composableBuilder(column: $table.icon, builder: (column) => column);

  GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);

  GeneratedColumn<bool> get removed =>
      $composableBuilder(column: $table.removed, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<String> get deviceId =>
      $composableBuilder(column: $table.deviceId, builder: (column) => column);
}

class $$FoldersTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $FoldersTable,
          FolderRow,
          $$FoldersTableFilterComposer,
          $$FoldersTableOrderingComposer,
          $$FoldersTableAnnotationComposer,
          $$FoldersTableCreateCompanionBuilder,
          $$FoldersTableUpdateCompanionBuilder,
          (FolderRow, BaseReferences<_$AppDatabase, $FoldersTable, FolderRow>),
          FolderRow,
          PrefetchHooks Function()
        > {
  $$FoldersTableTableManager(_$AppDatabase db, $FoldersTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$FoldersTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$FoldersTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$FoldersTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> colour = const Value.absent(),
                Value<String> icon = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<bool> removed = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<String> deviceId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => FoldersCompanion(
                id: id,
                name: name,
                colour: colour,
                icon: icon,
                position: position,
                removed: removed,
                updatedAt: updatedAt,
                deviceId: deviceId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String name,
                required String colour,
                required String icon,
                required int position,
                Value<bool> removed = const Value.absent(),
                required DateTime updatedAt,
                required String deviceId,
                Value<int> rowid = const Value.absent(),
              }) => FoldersCompanion.insert(
                id: id,
                name: name,
                colour: colour,
                icon: icon,
                position: position,
                removed: removed,
                updatedAt: updatedAt,
                deviceId: deviceId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$FoldersTable, FolderRow>(table),
                  BaseReferences<_$AppDatabase, $FoldersTable, FolderRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$FoldersTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $FoldersTable,
      FolderRow,
      $$FoldersTableFilterComposer,
      $$FoldersTableOrderingComposer,
      $$FoldersTableAnnotationComposer,
      $$FoldersTableCreateCompanionBuilder,
      $$FoldersTableUpdateCompanionBuilder,
      (FolderRow, BaseReferences<_$AppDatabase, $FoldersTable, FolderRow>),
      FolderRow,
      PrefetchHooks Function()
    >;
typedef $$PodcastFoldersTableCreateCompanionBuilder =
    PodcastFoldersCompanion Function({
      required String feedUrl,
      Value<String?> folderId,
      required DateTime updatedAt,
      required String deviceId,
      Value<int> rowid,
    });
typedef $$PodcastFoldersTableUpdateCompanionBuilder =
    PodcastFoldersCompanion Function({
      Value<String> feedUrl,
      Value<String?> folderId,
      Value<DateTime> updatedAt,
      Value<String> deviceId,
      Value<int> rowid,
    });

class $$PodcastFoldersTableFilterComposer
    extends Composer<_$AppDatabase, $PodcastFoldersTable> {
  $$PodcastFoldersTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get folderId => $composableBuilder(
    column: $table.folderId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnFilters(column),
  );
}

class $$PodcastFoldersTableOrderingComposer
    extends Composer<_$AppDatabase, $PodcastFoldersTable> {
  $$PodcastFoldersTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get folderId => $composableBuilder(
    column: $table.folderId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$PodcastFoldersTableAnnotationComposer
    extends Composer<_$AppDatabase, $PodcastFoldersTable> {
  $$PodcastFoldersTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get feedUrl =>
      $composableBuilder(column: $table.feedUrl, builder: (column) => column);

  GeneratedColumn<String> get folderId =>
      $composableBuilder(column: $table.folderId, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<String> get deviceId =>
      $composableBuilder(column: $table.deviceId, builder: (column) => column);
}

class $$PodcastFoldersTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $PodcastFoldersTable,
          PodcastFolderRow,
          $$PodcastFoldersTableFilterComposer,
          $$PodcastFoldersTableOrderingComposer,
          $$PodcastFoldersTableAnnotationComposer,
          $$PodcastFoldersTableCreateCompanionBuilder,
          $$PodcastFoldersTableUpdateCompanionBuilder,
          (
            PodcastFolderRow,
            BaseReferences<
              _$AppDatabase,
              $PodcastFoldersTable,
              PodcastFolderRow
            >,
          ),
          PodcastFolderRow,
          PrefetchHooks Function()
        > {
  $$PodcastFoldersTableTableManager(
    _$AppDatabase db,
    $PodcastFoldersTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PodcastFoldersTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$PodcastFoldersTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$PodcastFoldersTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> feedUrl = const Value.absent(),
                Value<String?> folderId = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<String> deviceId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PodcastFoldersCompanion(
                feedUrl: feedUrl,
                folderId: folderId,
                updatedAt: updatedAt,
                deviceId: deviceId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String feedUrl,
                Value<String?> folderId = const Value.absent(),
                required DateTime updatedAt,
                required String deviceId,
                Value<int> rowid = const Value.absent(),
              }) => PodcastFoldersCompanion.insert(
                feedUrl: feedUrl,
                folderId: folderId,
                updatedAt: updatedAt,
                deviceId: deviceId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$PodcastFoldersTable, PodcastFolderRow>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $PodcastFoldersTable,
                    PodcastFolderRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$PodcastFoldersTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $PodcastFoldersTable,
      PodcastFolderRow,
      $$PodcastFoldersTableFilterComposer,
      $$PodcastFoldersTableOrderingComposer,
      $$PodcastFoldersTableAnnotationComposer,
      $$PodcastFoldersTableCreateCompanionBuilder,
      $$PodcastFoldersTableUpdateCompanionBuilder,
      (
        PodcastFolderRow,
        BaseReferences<_$AppDatabase, $PodcastFoldersTable, PodcastFolderRow>,
      ),
      PodcastFolderRow,
      PrefetchHooks Function()
    >;
typedef $$PodcastEpisodeSortsTableCreateCompanionBuilder =
    PodcastEpisodeSortsCompanion Function({
      required String feedUrl,
      Value<String?> sort,
      required DateTime updatedAt,
      required String deviceId,
      Value<int> rowid,
    });
typedef $$PodcastEpisodeSortsTableUpdateCompanionBuilder =
    PodcastEpisodeSortsCompanion Function({
      Value<String> feedUrl,
      Value<String?> sort,
      Value<DateTime> updatedAt,
      Value<String> deviceId,
      Value<int> rowid,
    });

class $$PodcastEpisodeSortsTableFilterComposer
    extends Composer<_$AppDatabase, $PodcastEpisodeSortsTable> {
  $$PodcastEpisodeSortsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sort => $composableBuilder(
    column: $table.sort,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnFilters(column),
  );
}

class $$PodcastEpisodeSortsTableOrderingComposer
    extends Composer<_$AppDatabase, $PodcastEpisodeSortsTable> {
  $$PodcastEpisodeSortsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sort => $composableBuilder(
    column: $table.sort,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$PodcastEpisodeSortsTableAnnotationComposer
    extends Composer<_$AppDatabase, $PodcastEpisodeSortsTable> {
  $$PodcastEpisodeSortsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get feedUrl =>
      $composableBuilder(column: $table.feedUrl, builder: (column) => column);

  GeneratedColumn<String> get sort =>
      $composableBuilder(column: $table.sort, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<String> get deviceId =>
      $composableBuilder(column: $table.deviceId, builder: (column) => column);
}

class $$PodcastEpisodeSortsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $PodcastEpisodeSortsTable,
          PodcastEpisodeSortRow,
          $$PodcastEpisodeSortsTableFilterComposer,
          $$PodcastEpisodeSortsTableOrderingComposer,
          $$PodcastEpisodeSortsTableAnnotationComposer,
          $$PodcastEpisodeSortsTableCreateCompanionBuilder,
          $$PodcastEpisodeSortsTableUpdateCompanionBuilder,
          (
            PodcastEpisodeSortRow,
            BaseReferences<
              _$AppDatabase,
              $PodcastEpisodeSortsTable,
              PodcastEpisodeSortRow
            >,
          ),
          PodcastEpisodeSortRow,
          PrefetchHooks Function()
        > {
  $$PodcastEpisodeSortsTableTableManager(
    _$AppDatabase db,
    $PodcastEpisodeSortsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PodcastEpisodeSortsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$PodcastEpisodeSortsTableOrderingComposer(
                $db: db,
                $table: table,
              ),
          createComputedFieldComposer: () =>
              $$PodcastEpisodeSortsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> feedUrl = const Value.absent(),
                Value<String?> sort = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<String> deviceId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PodcastEpisodeSortsCompanion(
                feedUrl: feedUrl,
                sort: sort,
                updatedAt: updatedAt,
                deviceId: deviceId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String feedUrl,
                Value<String?> sort = const Value.absent(),
                required DateTime updatedAt,
                required String deviceId,
                Value<int> rowid = const Value.absent(),
              }) => PodcastEpisodeSortsCompanion.insert(
                feedUrl: feedUrl,
                sort: sort,
                updatedAt: updatedAt,
                deviceId: deviceId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$PodcastEpisodeSortsTable, PodcastEpisodeSortRow>(
                    table,
                  ),
                  BaseReferences<
                    _$AppDatabase,
                    $PodcastEpisodeSortsTable,
                    PodcastEpisodeSortRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$PodcastEpisodeSortsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $PodcastEpisodeSortsTable,
      PodcastEpisodeSortRow,
      $$PodcastEpisodeSortsTableFilterComposer,
      $$PodcastEpisodeSortsTableOrderingComposer,
      $$PodcastEpisodeSortsTableAnnotationComposer,
      $$PodcastEpisodeSortsTableCreateCompanionBuilder,
      $$PodcastEpisodeSortsTableUpdateCompanionBuilder,
      (
        PodcastEpisodeSortRow,
        BaseReferences<
          _$AppDatabase,
          $PodcastEpisodeSortsTable,
          PodcastEpisodeSortRow
        >,
      ),
      PodcastEpisodeSortRow,
      PrefetchHooks Function()
    >;
typedef $$RadioFavouritesTableCreateCompanionBuilder =
    RadioFavouritesCompanion Function({
      required String stationId,
      required String name,
      required String streamUrl,
      Value<String?> favicon,
      Value<String?> countryCode,
      Value<String> languages,
      Value<bool> hls,
      required int position,
      Value<bool> removed,
      required DateTime updatedAt,
      required String deviceId,
      Value<int> rowid,
    });
typedef $$RadioFavouritesTableUpdateCompanionBuilder =
    RadioFavouritesCompanion Function({
      Value<String> stationId,
      Value<String> name,
      Value<String> streamUrl,
      Value<String?> favicon,
      Value<String?> countryCode,
      Value<String> languages,
      Value<bool> hls,
      Value<int> position,
      Value<bool> removed,
      Value<DateTime> updatedAt,
      Value<String> deviceId,
      Value<int> rowid,
    });

class $$RadioFavouritesTableFilterComposer
    extends Composer<_$AppDatabase, $RadioFavouritesTable> {
  $$RadioFavouritesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get stationId => $composableBuilder(
    column: $table.stationId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get streamUrl => $composableBuilder(
    column: $table.streamUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get favicon => $composableBuilder(
    column: $table.favicon,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get countryCode => $composableBuilder(
    column: $table.countryCode,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get languages => $composableBuilder(
    column: $table.languages,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get hls => $composableBuilder(
    column: $table.hls,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get removed => $composableBuilder(
    column: $table.removed,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnFilters(column),
  );
}

class $$RadioFavouritesTableOrderingComposer
    extends Composer<_$AppDatabase, $RadioFavouritesTable> {
  $$RadioFavouritesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get stationId => $composableBuilder(
    column: $table.stationId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get streamUrl => $composableBuilder(
    column: $table.streamUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get favicon => $composableBuilder(
    column: $table.favicon,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get countryCode => $composableBuilder(
    column: $table.countryCode,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get languages => $composableBuilder(
    column: $table.languages,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get hls => $composableBuilder(
    column: $table.hls,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get removed => $composableBuilder(
    column: $table.removed,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$RadioFavouritesTableAnnotationComposer
    extends Composer<_$AppDatabase, $RadioFavouritesTable> {
  $$RadioFavouritesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get stationId =>
      $composableBuilder(column: $table.stationId, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get streamUrl =>
      $composableBuilder(column: $table.streamUrl, builder: (column) => column);

  GeneratedColumn<String> get favicon =>
      $composableBuilder(column: $table.favicon, builder: (column) => column);

  GeneratedColumn<String> get countryCode => $composableBuilder(
    column: $table.countryCode,
    builder: (column) => column,
  );

  GeneratedColumn<String> get languages =>
      $composableBuilder(column: $table.languages, builder: (column) => column);

  GeneratedColumn<bool> get hls =>
      $composableBuilder(column: $table.hls, builder: (column) => column);

  GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);

  GeneratedColumn<bool> get removed =>
      $composableBuilder(column: $table.removed, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<String> get deviceId =>
      $composableBuilder(column: $table.deviceId, builder: (column) => column);
}

class $$RadioFavouritesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $RadioFavouritesTable,
          RadioFavouriteRow,
          $$RadioFavouritesTableFilterComposer,
          $$RadioFavouritesTableOrderingComposer,
          $$RadioFavouritesTableAnnotationComposer,
          $$RadioFavouritesTableCreateCompanionBuilder,
          $$RadioFavouritesTableUpdateCompanionBuilder,
          (
            RadioFavouriteRow,
            BaseReferences<
              _$AppDatabase,
              $RadioFavouritesTable,
              RadioFavouriteRow
            >,
          ),
          RadioFavouriteRow,
          PrefetchHooks Function()
        > {
  $$RadioFavouritesTableTableManager(
    _$AppDatabase db,
    $RadioFavouritesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$RadioFavouritesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$RadioFavouritesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$RadioFavouritesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> stationId = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> streamUrl = const Value.absent(),
                Value<String?> favicon = const Value.absent(),
                Value<String?> countryCode = const Value.absent(),
                Value<String> languages = const Value.absent(),
                Value<bool> hls = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<bool> removed = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<String> deviceId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RadioFavouritesCompanion(
                stationId: stationId,
                name: name,
                streamUrl: streamUrl,
                favicon: favicon,
                countryCode: countryCode,
                languages: languages,
                hls: hls,
                position: position,
                removed: removed,
                updatedAt: updatedAt,
                deviceId: deviceId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String stationId,
                required String name,
                required String streamUrl,
                Value<String?> favicon = const Value.absent(),
                Value<String?> countryCode = const Value.absent(),
                Value<String> languages = const Value.absent(),
                Value<bool> hls = const Value.absent(),
                required int position,
                Value<bool> removed = const Value.absent(),
                required DateTime updatedAt,
                required String deviceId,
                Value<int> rowid = const Value.absent(),
              }) => RadioFavouritesCompanion.insert(
                stationId: stationId,
                name: name,
                streamUrl: streamUrl,
                favicon: favicon,
                countryCode: countryCode,
                languages: languages,
                hls: hls,
                position: position,
                removed: removed,
                updatedAt: updatedAt,
                deviceId: deviceId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$RadioFavouritesTable, RadioFavouriteRow>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $RadioFavouritesTable,
                    RadioFavouriteRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$RadioFavouritesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $RadioFavouritesTable,
      RadioFavouriteRow,
      $$RadioFavouritesTableFilterComposer,
      $$RadioFavouritesTableOrderingComposer,
      $$RadioFavouritesTableAnnotationComposer,
      $$RadioFavouritesTableCreateCompanionBuilder,
      $$RadioFavouritesTableUpdateCompanionBuilder,
      (
        RadioFavouriteRow,
        BaseReferences<_$AppDatabase, $RadioFavouritesTable, RadioFavouriteRow>,
      ),
      RadioFavouriteRow,
      PrefetchHooks Function()
    >;
typedef $$LocalFilesTableCreateCompanionBuilder = LocalFilesCompanion Function({
  required String id,
  required String title,
  Value<String?> artist,
  Value<String?> album,
  Value<int?> durationMs,
  required String fileName,
  Value<String?> coverFileName,
  required String originalName,
  required int sizeBytes,
  required String mimeType,
  required DateTime addedAt,
  Value<String?> renamedTitle,
  Value<bool> titleFromTags,
  Value<int> rowid,
});
typedef $$LocalFilesTableUpdateCompanionBuilder = LocalFilesCompanion Function({
  Value<String> id,
  Value<String> title,
  Value<String?> artist,
  Value<String?> album,
  Value<int?> durationMs,
  Value<String> fileName,
  Value<String?> coverFileName,
  Value<String> originalName,
  Value<int> sizeBytes,
  Value<String> mimeType,
  Value<DateTime> addedAt,
  Value<String?> renamedTitle,
  Value<bool> titleFromTags,
  Value<int> rowid,
});

class $$LocalFilesTableFilterComposer
    extends Composer<_$AppDatabase, $LocalFilesTable> {
  $$LocalFilesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get artist => $composableBuilder(
    column: $table.artist,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get album => $composableBuilder(
    column: $table.album,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get fileName => $composableBuilder(
    column: $table.fileName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get coverFileName => $composableBuilder(
    column: $table.coverFileName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get originalName => $composableBuilder(
    column: $table.originalName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get sizeBytes => $composableBuilder(
    column: $table.sizeBytes,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get mimeType => $composableBuilder(
    column: $table.mimeType,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get addedAt => $composableBuilder(
    column: $table.addedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get renamedTitle => $composableBuilder(
    column: $table.renamedTitle,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get titleFromTags => $composableBuilder(
    column: $table.titleFromTags,
    builder: (column) => ColumnFilters(column),
  );
}

class $$LocalFilesTableOrderingComposer
    extends Composer<_$AppDatabase, $LocalFilesTable> {
  $$LocalFilesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get artist => $composableBuilder(
    column: $table.artist,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get album => $composableBuilder(
    column: $table.album,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get fileName => $composableBuilder(
    column: $table.fileName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get coverFileName => $composableBuilder(
    column: $table.coverFileName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get originalName => $composableBuilder(
    column: $table.originalName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get sizeBytes => $composableBuilder(
    column: $table.sizeBytes,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get mimeType => $composableBuilder(
    column: $table.mimeType,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get addedAt => $composableBuilder(
    column: $table.addedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get renamedTitle => $composableBuilder(
    column: $table.renamedTitle,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get titleFromTags => $composableBuilder(
    column: $table.titleFromTags,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$LocalFilesTableAnnotationComposer
    extends Composer<_$AppDatabase, $LocalFilesTable> {
  $$LocalFilesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get artist =>
      $composableBuilder(column: $table.artist, builder: (column) => column);

  GeneratedColumn<String> get album =>
      $composableBuilder(column: $table.album, builder: (column) => column);

  GeneratedColumn<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => column,
  );

  GeneratedColumn<String> get fileName =>
      $composableBuilder(column: $table.fileName, builder: (column) => column);

  GeneratedColumn<String> get coverFileName => $composableBuilder(
    column: $table.coverFileName,
    builder: (column) => column,
  );

  GeneratedColumn<String> get originalName => $composableBuilder(
    column: $table.originalName,
    builder: (column) => column,
  );

  GeneratedColumn<int> get sizeBytes =>
      $composableBuilder(column: $table.sizeBytes, builder: (column) => column);

  GeneratedColumn<String> get mimeType =>
      $composableBuilder(column: $table.mimeType, builder: (column) => column);

  GeneratedColumn<DateTime> get addedAt =>
      $composableBuilder(column: $table.addedAt, builder: (column) => column);

  GeneratedColumn<String> get renamedTitle => $composableBuilder(
    column: $table.renamedTitle,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get titleFromTags => $composableBuilder(
    column: $table.titleFromTags,
    builder: (column) => column,
  );
}

class $$LocalFilesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $LocalFilesTable,
          LocalFileRow,
          $$LocalFilesTableFilterComposer,
          $$LocalFilesTableOrderingComposer,
          $$LocalFilesTableAnnotationComposer,
          $$LocalFilesTableCreateCompanionBuilder,
          $$LocalFilesTableUpdateCompanionBuilder,
          (
            LocalFileRow,
            BaseReferences<_$AppDatabase, $LocalFilesTable, LocalFileRow>,
          ),
          LocalFileRow,
          PrefetchHooks Function()
        > {
  $$LocalFilesTableTableManager(_$AppDatabase db, $LocalFilesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$LocalFilesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$LocalFilesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$LocalFilesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String?> artist = const Value.absent(),
                Value<String?> album = const Value.absent(),
                Value<int?> durationMs = const Value.absent(),
                Value<String> fileName = const Value.absent(),
                Value<String?> coverFileName = const Value.absent(),
                Value<String> originalName = const Value.absent(),
                Value<int> sizeBytes = const Value.absent(),
                Value<String> mimeType = const Value.absent(),
                Value<DateTime> addedAt = const Value.absent(),
                Value<String?> renamedTitle = const Value.absent(),
                Value<bool> titleFromTags = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LocalFilesCompanion(
                id: id,
                title: title,
                artist: artist,
                album: album,
                durationMs: durationMs,
                fileName: fileName,
                coverFileName: coverFileName,
                originalName: originalName,
                sizeBytes: sizeBytes,
                mimeType: mimeType,
                addedAt: addedAt,
                renamedTitle: renamedTitle,
                titleFromTags: titleFromTags,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String title,
                Value<String?> artist = const Value.absent(),
                Value<String?> album = const Value.absent(),
                Value<int?> durationMs = const Value.absent(),
                required String fileName,
                Value<String?> coverFileName = const Value.absent(),
                required String originalName,
                required int sizeBytes,
                required String mimeType,
                required DateTime addedAt,
                Value<String?> renamedTitle = const Value.absent(),
                Value<bool> titleFromTags = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LocalFilesCompanion.insert(
                id: id,
                title: title,
                artist: artist,
                album: album,
                durationMs: durationMs,
                fileName: fileName,
                coverFileName: coverFileName,
                originalName: originalName,
                sizeBytes: sizeBytes,
                mimeType: mimeType,
                addedAt: addedAt,
                renamedTitle: renamedTitle,
                titleFromTags: titleFromTags,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$LocalFilesTable, LocalFileRow>(table),
                  BaseReferences<_$AppDatabase, $LocalFilesTable, LocalFileRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$LocalFilesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $LocalFilesTable,
      LocalFileRow,
      $$LocalFilesTableFilterComposer,
      $$LocalFilesTableOrderingComposer,
      $$LocalFilesTableAnnotationComposer,
      $$LocalFilesTableCreateCompanionBuilder,
      $$LocalFilesTableUpdateCompanionBuilder,
      (
        LocalFileRow,
        BaseReferences<_$AppDatabase, $LocalFilesTable, LocalFileRow>,
      ),
      LocalFileRow,
      PrefetchHooks Function()
    >;
typedef $$GeneratedTranscriptsTableCreateCompanionBuilder =
    GeneratedTranscriptsCompanion Function({
      required String id,
      required String feedUrl,
      required String guid,
      Value<String> language,
      Value<String> model,
      required int size,
      required String sha256,
      required DateTime createdAt,
      Value<bool> removed,
      required DateTime updatedAt,
      required String deviceId,
      Value<String> originDeviceId,
      Value<bool> downloaded,
      Value<String?> originPlatform,
      Value<int> rowid,
    });
typedef $$GeneratedTranscriptsTableUpdateCompanionBuilder =
    GeneratedTranscriptsCompanion Function({
      Value<String> id,
      Value<String> feedUrl,
      Value<String> guid,
      Value<String> language,
      Value<String> model,
      Value<int> size,
      Value<String> sha256,
      Value<DateTime> createdAt,
      Value<bool> removed,
      Value<DateTime> updatedAt,
      Value<String> deviceId,
      Value<String> originDeviceId,
      Value<bool> downloaded,
      Value<String?> originPlatform,
      Value<int> rowid,
    });

class $$GeneratedTranscriptsTableFilterComposer
    extends Composer<_$AppDatabase, $GeneratedTranscriptsTable> {
  $$GeneratedTranscriptsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get language => $composableBuilder(
    column: $table.language,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get model => $composableBuilder(
    column: $table.model,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get size => $composableBuilder(
    column: $table.size,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sha256 => $composableBuilder(
    column: $table.sha256,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get removed => $composableBuilder(
    column: $table.removed,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get originDeviceId => $composableBuilder(
    column: $table.originDeviceId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get downloaded => $composableBuilder(
    column: $table.downloaded,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get originPlatform => $composableBuilder(
    column: $table.originPlatform,
    builder: (column) => ColumnFilters(column),
  );
}

class $$GeneratedTranscriptsTableOrderingComposer
    extends Composer<_$AppDatabase, $GeneratedTranscriptsTable> {
  $$GeneratedTranscriptsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get language => $composableBuilder(
    column: $table.language,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get model => $composableBuilder(
    column: $table.model,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get size => $composableBuilder(
    column: $table.size,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sha256 => $composableBuilder(
    column: $table.sha256,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get removed => $composableBuilder(
    column: $table.removed,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get originDeviceId => $composableBuilder(
    column: $table.originDeviceId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get downloaded => $composableBuilder(
    column: $table.downloaded,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get originPlatform => $composableBuilder(
    column: $table.originPlatform,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$GeneratedTranscriptsTableAnnotationComposer
    extends Composer<_$AppDatabase, $GeneratedTranscriptsTable> {
  $$GeneratedTranscriptsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get feedUrl =>
      $composableBuilder(column: $table.feedUrl, builder: (column) => column);

  GeneratedColumn<String> get guid =>
      $composableBuilder(column: $table.guid, builder: (column) => column);

  GeneratedColumn<String> get language =>
      $composableBuilder(column: $table.language, builder: (column) => column);

  GeneratedColumn<String> get model =>
      $composableBuilder(column: $table.model, builder: (column) => column);

  GeneratedColumn<int> get size =>
      $composableBuilder(column: $table.size, builder: (column) => column);

  GeneratedColumn<String> get sha256 =>
      $composableBuilder(column: $table.sha256, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<bool> get removed =>
      $composableBuilder(column: $table.removed, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<String> get deviceId =>
      $composableBuilder(column: $table.deviceId, builder: (column) => column);

  GeneratedColumn<String> get originDeviceId => $composableBuilder(
    column: $table.originDeviceId,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get downloaded => $composableBuilder(
    column: $table.downloaded,
    builder: (column) => column,
  );

  GeneratedColumn<String> get originPlatform => $composableBuilder(
    column: $table.originPlatform,
    builder: (column) => column,
  );
}

class $$GeneratedTranscriptsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $GeneratedTranscriptsTable,
          GeneratedTranscriptRow,
          $$GeneratedTranscriptsTableFilterComposer,
          $$GeneratedTranscriptsTableOrderingComposer,
          $$GeneratedTranscriptsTableAnnotationComposer,
          $$GeneratedTranscriptsTableCreateCompanionBuilder,
          $$GeneratedTranscriptsTableUpdateCompanionBuilder,
          (
            GeneratedTranscriptRow,
            BaseReferences<
              _$AppDatabase,
              $GeneratedTranscriptsTable,
              GeneratedTranscriptRow
            >,
          ),
          GeneratedTranscriptRow,
          PrefetchHooks Function()
        > {
  $$GeneratedTranscriptsTableTableManager(
    _$AppDatabase db,
    $GeneratedTranscriptsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$GeneratedTranscriptsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$GeneratedTranscriptsTableOrderingComposer(
                $db: db,
                $table: table,
              ),
          createComputedFieldComposer: () =>
              $$GeneratedTranscriptsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> feedUrl = const Value.absent(),
                Value<String> guid = const Value.absent(),
                Value<String> language = const Value.absent(),
                Value<String> model = const Value.absent(),
                Value<int> size = const Value.absent(),
                Value<String> sha256 = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<bool> removed = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<String> deviceId = const Value.absent(),
                Value<String> originDeviceId = const Value.absent(),
                Value<bool> downloaded = const Value.absent(),
                Value<String?> originPlatform = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => GeneratedTranscriptsCompanion(
                id: id,
                feedUrl: feedUrl,
                guid: guid,
                language: language,
                model: model,
                size: size,
                sha256: sha256,
                createdAt: createdAt,
                removed: removed,
                updatedAt: updatedAt,
                deviceId: deviceId,
                originDeviceId: originDeviceId,
                downloaded: downloaded,
                originPlatform: originPlatform,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String feedUrl,
                required String guid,
                Value<String> language = const Value.absent(),
                Value<String> model = const Value.absent(),
                required int size,
                required String sha256,
                required DateTime createdAt,
                Value<bool> removed = const Value.absent(),
                required DateTime updatedAt,
                required String deviceId,
                Value<String> originDeviceId = const Value.absent(),
                Value<bool> downloaded = const Value.absent(),
                Value<String?> originPlatform = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => GeneratedTranscriptsCompanion.insert(
                id: id,
                feedUrl: feedUrl,
                guid: guid,
                language: language,
                model: model,
                size: size,
                sha256: sha256,
                createdAt: createdAt,
                removed: removed,
                updatedAt: updatedAt,
                deviceId: deviceId,
                originDeviceId: originDeviceId,
                downloaded: downloaded,
                originPlatform: originPlatform,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<
                    $GeneratedTranscriptsTable,
                    GeneratedTranscriptRow
                  >(table),
                  BaseReferences<
                    _$AppDatabase,
                    $GeneratedTranscriptsTable,
                    GeneratedTranscriptRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$GeneratedTranscriptsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $GeneratedTranscriptsTable,
      GeneratedTranscriptRow,
      $$GeneratedTranscriptsTableFilterComposer,
      $$GeneratedTranscriptsTableOrderingComposer,
      $$GeneratedTranscriptsTableAnnotationComposer,
      $$GeneratedTranscriptsTableCreateCompanionBuilder,
      $$GeneratedTranscriptsTableUpdateCompanionBuilder,
      (
        GeneratedTranscriptRow,
        BaseReferences<
          _$AppDatabase,
          $GeneratedTranscriptsTable,
          GeneratedTranscriptRow
        >,
      ),
      GeneratedTranscriptRow,
      PrefetchHooks Function()
    >;
typedef $$PodcastPodrollTableCreateCompanionBuilder =
    PodcastPodrollCompanion Function({
      required String feedUrl,
      required int position,
      Value<String?> feedGuid,
      Value<String?> remoteFeedUrl,
      Value<String?> title,
      Value<String?> medium,
      Value<int> rowid,
    });
typedef $$PodcastPodrollTableUpdateCompanionBuilder =
    PodcastPodrollCompanion Function({
      Value<String> feedUrl,
      Value<int> position,
      Value<String?> feedGuid,
      Value<String?> remoteFeedUrl,
      Value<String?> title,
      Value<String?> medium,
      Value<int> rowid,
    });

class $$PodcastPodrollTableFilterComposer
    extends Composer<_$AppDatabase, $PodcastPodrollTable> {
  $$PodcastPodrollTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get feedGuid => $composableBuilder(
    column: $table.feedGuid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get remoteFeedUrl => $composableBuilder(
    column: $table.remoteFeedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get medium => $composableBuilder(
    column: $table.medium,
    builder: (column) => ColumnFilters(column),
  );
}

class $$PodcastPodrollTableOrderingComposer
    extends Composer<_$AppDatabase, $PodcastPodrollTable> {
  $$PodcastPodrollTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get feedGuid => $composableBuilder(
    column: $table.feedGuid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get remoteFeedUrl => $composableBuilder(
    column: $table.remoteFeedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get medium => $composableBuilder(
    column: $table.medium,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$PodcastPodrollTableAnnotationComposer
    extends Composer<_$AppDatabase, $PodcastPodrollTable> {
  $$PodcastPodrollTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get feedUrl =>
      $composableBuilder(column: $table.feedUrl, builder: (column) => column);

  GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);

  GeneratedColumn<String> get feedGuid =>
      $composableBuilder(column: $table.feedGuid, builder: (column) => column);

  GeneratedColumn<String> get remoteFeedUrl => $composableBuilder(
    column: $table.remoteFeedUrl,
    builder: (column) => column,
  );

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get medium =>
      $composableBuilder(column: $table.medium, builder: (column) => column);
}

class $$PodcastPodrollTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $PodcastPodrollTable,
          PodrollItemRow,
          $$PodcastPodrollTableFilterComposer,
          $$PodcastPodrollTableOrderingComposer,
          $$PodcastPodrollTableAnnotationComposer,
          $$PodcastPodrollTableCreateCompanionBuilder,
          $$PodcastPodrollTableUpdateCompanionBuilder,
          (
            PodrollItemRow,
            BaseReferences<_$AppDatabase, $PodcastPodrollTable, PodrollItemRow>,
          ),
          PodrollItemRow,
          PrefetchHooks Function()
        > {
  $$PodcastPodrollTableTableManager(
    _$AppDatabase db,
    $PodcastPodrollTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PodcastPodrollTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$PodcastPodrollTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$PodcastPodrollTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> feedUrl = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<String?> feedGuid = const Value.absent(),
                Value<String?> remoteFeedUrl = const Value.absent(),
                Value<String?> title = const Value.absent(),
                Value<String?> medium = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PodcastPodrollCompanion(
                feedUrl: feedUrl,
                position: position,
                feedGuid: feedGuid,
                remoteFeedUrl: remoteFeedUrl,
                title: title,
                medium: medium,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String feedUrl,
                required int position,
                Value<String?> feedGuid = const Value.absent(),
                Value<String?> remoteFeedUrl = const Value.absent(),
                Value<String?> title = const Value.absent(),
                Value<String?> medium = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PodcastPodrollCompanion.insert(
                feedUrl: feedUrl,
                position: position,
                feedGuid: feedGuid,
                remoteFeedUrl: remoteFeedUrl,
                title: title,
                medium: medium,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$PodcastPodrollTable, PodrollItemRow>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $PodcastPodrollTable,
                    PodrollItemRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$PodcastPodrollTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $PodcastPodrollTable,
      PodrollItemRow,
      $$PodcastPodrollTableFilterComposer,
      $$PodcastPodrollTableOrderingComposer,
      $$PodcastPodrollTableAnnotationComposer,
      $$PodcastPodrollTableCreateCompanionBuilder,
      $$PodcastPodrollTableUpdateCompanionBuilder,
      (
        PodrollItemRow,
        BaseReferences<_$AppDatabase, $PodcastPodrollTable, PodrollItemRow>,
      ),
      PodrollItemRow,
      PrefetchHooks Function()
    >;
typedef $$PodcastPeopleTableCreateCompanionBuilder =
    PodcastPeopleCompanion Function({
      required String feedUrl,
      Value<String> guid,
      required int position,
      required String name,
      required String nameKey,
      required String role,
      required String personGroup,
      Value<String?> imageUrl,
      Value<String?> href,
      Value<int> rowid,
    });
typedef $$PodcastPeopleTableUpdateCompanionBuilder =
    PodcastPeopleCompanion Function({
      Value<String> feedUrl,
      Value<String> guid,
      Value<int> position,
      Value<String> name,
      Value<String> nameKey,
      Value<String> role,
      Value<String> personGroup,
      Value<String?> imageUrl,
      Value<String?> href,
      Value<int> rowid,
    });

class $$PodcastPeopleTableFilterComposer
    extends Composer<_$AppDatabase, $PodcastPeopleTable> {
  $$PodcastPeopleTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get nameKey => $composableBuilder(
    column: $table.nameKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get role => $composableBuilder(
    column: $table.role,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get personGroup => $composableBuilder(
    column: $table.personGroup,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get imageUrl => $composableBuilder(
    column: $table.imageUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get href => $composableBuilder(
    column: $table.href,
    builder: (column) => ColumnFilters(column),
  );
}

class $$PodcastPeopleTableOrderingComposer
    extends Composer<_$AppDatabase, $PodcastPeopleTable> {
  $$PodcastPeopleTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get nameKey => $composableBuilder(
    column: $table.nameKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get role => $composableBuilder(
    column: $table.role,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get personGroup => $composableBuilder(
    column: $table.personGroup,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get imageUrl => $composableBuilder(
    column: $table.imageUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get href => $composableBuilder(
    column: $table.href,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$PodcastPeopleTableAnnotationComposer
    extends Composer<_$AppDatabase, $PodcastPeopleTable> {
  $$PodcastPeopleTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get feedUrl =>
      $composableBuilder(column: $table.feedUrl, builder: (column) => column);

  GeneratedColumn<String> get guid =>
      $composableBuilder(column: $table.guid, builder: (column) => column);

  GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get nameKey =>
      $composableBuilder(column: $table.nameKey, builder: (column) => column);

  GeneratedColumn<String> get role =>
      $composableBuilder(column: $table.role, builder: (column) => column);

  GeneratedColumn<String> get personGroup => $composableBuilder(
    column: $table.personGroup,
    builder: (column) => column,
  );

  GeneratedColumn<String> get imageUrl =>
      $composableBuilder(column: $table.imageUrl, builder: (column) => column);

  GeneratedColumn<String> get href =>
      $composableBuilder(column: $table.href, builder: (column) => column);
}

class $$PodcastPeopleTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $PodcastPeopleTable,
          PersonRow,
          $$PodcastPeopleTableFilterComposer,
          $$PodcastPeopleTableOrderingComposer,
          $$PodcastPeopleTableAnnotationComposer,
          $$PodcastPeopleTableCreateCompanionBuilder,
          $$PodcastPeopleTableUpdateCompanionBuilder,
          (
            PersonRow,
            BaseReferences<_$AppDatabase, $PodcastPeopleTable, PersonRow>,
          ),
          PersonRow,
          PrefetchHooks Function()
        > {
  $$PodcastPeopleTableTableManager(_$AppDatabase db, $PodcastPeopleTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PodcastPeopleTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$PodcastPeopleTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$PodcastPeopleTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> feedUrl = const Value.absent(),
                Value<String> guid = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> nameKey = const Value.absent(),
                Value<String> role = const Value.absent(),
                Value<String> personGroup = const Value.absent(),
                Value<String?> imageUrl = const Value.absent(),
                Value<String?> href = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PodcastPeopleCompanion(
                feedUrl: feedUrl,
                guid: guid,
                position: position,
                name: name,
                nameKey: nameKey,
                role: role,
                personGroup: personGroup,
                imageUrl: imageUrl,
                href: href,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String feedUrl,
                Value<String> guid = const Value.absent(),
                required int position,
                required String name,
                required String nameKey,
                required String role,
                required String personGroup,
                Value<String?> imageUrl = const Value.absent(),
                Value<String?> href = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PodcastPeopleCompanion.insert(
                feedUrl: feedUrl,
                guid: guid,
                position: position,
                name: name,
                nameKey: nameKey,
                role: role,
                personGroup: personGroup,
                imageUrl: imageUrl,
                href: href,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$PodcastPeopleTable, PersonRow>(table),
                  BaseReferences<_$AppDatabase, $PodcastPeopleTable, PersonRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$PodcastPeopleTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $PodcastPeopleTable,
      PersonRow,
      $$PodcastPeopleTableFilterComposer,
      $$PodcastPeopleTableOrderingComposer,
      $$PodcastPeopleTableAnnotationComposer,
      $$PodcastPeopleTableCreateCompanionBuilder,
      $$PodcastPeopleTableUpdateCompanionBuilder,
      (
        PersonRow,
        BaseReferences<_$AppDatabase, $PodcastPeopleTable, PersonRow>,
      ),
      PersonRow,
      PrefetchHooks Function()
    >;
typedef $$EpisodeSoundbitesTableCreateCompanionBuilder =
    EpisodeSoundbitesCompanion Function({
      required String feedUrl,
      required String guid,
      required int position,
      required int startMs,
      required int durationMs,
      Value<String?> title,
      Value<int> rowid,
    });
typedef $$EpisodeSoundbitesTableUpdateCompanionBuilder =
    EpisodeSoundbitesCompanion Function({
      Value<String> feedUrl,
      Value<String> guid,
      Value<int> position,
      Value<int> startMs,
      Value<int> durationMs,
      Value<String?> title,
      Value<int> rowid,
    });

class $$EpisodeSoundbitesTableFilterComposer
    extends Composer<_$AppDatabase, $EpisodeSoundbitesTable> {
  $$EpisodeSoundbitesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get startMs => $composableBuilder(
    column: $table.startMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );
}

class $$EpisodeSoundbitesTableOrderingComposer
    extends Composer<_$AppDatabase, $EpisodeSoundbitesTable> {
  $$EpisodeSoundbitesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get guid => $composableBuilder(
    column: $table.guid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get startMs => $composableBuilder(
    column: $table.startMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$EpisodeSoundbitesTableAnnotationComposer
    extends Composer<_$AppDatabase, $EpisodeSoundbitesTable> {
  $$EpisodeSoundbitesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get feedUrl =>
      $composableBuilder(column: $table.feedUrl, builder: (column) => column);

  GeneratedColumn<String> get guid =>
      $composableBuilder(column: $table.guid, builder: (column) => column);

  GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);

  GeneratedColumn<int> get startMs =>
      $composableBuilder(column: $table.startMs, builder: (column) => column);

  GeneratedColumn<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => column,
  );

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);
}

class $$EpisodeSoundbitesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $EpisodeSoundbitesTable,
          SoundbiteRow,
          $$EpisodeSoundbitesTableFilterComposer,
          $$EpisodeSoundbitesTableOrderingComposer,
          $$EpisodeSoundbitesTableAnnotationComposer,
          $$EpisodeSoundbitesTableCreateCompanionBuilder,
          $$EpisodeSoundbitesTableUpdateCompanionBuilder,
          (
            SoundbiteRow,
            BaseReferences<
              _$AppDatabase,
              $EpisodeSoundbitesTable,
              SoundbiteRow
            >,
          ),
          SoundbiteRow,
          PrefetchHooks Function()
        > {
  $$EpisodeSoundbitesTableTableManager(
    _$AppDatabase db,
    $EpisodeSoundbitesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$EpisodeSoundbitesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$EpisodeSoundbitesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$EpisodeSoundbitesTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> feedUrl = const Value.absent(),
                Value<String> guid = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<int> startMs = const Value.absent(),
                Value<int> durationMs = const Value.absent(),
                Value<String?> title = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => EpisodeSoundbitesCompanion(
                feedUrl: feedUrl,
                guid: guid,
                position: position,
                startMs: startMs,
                durationMs: durationMs,
                title: title,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String feedUrl,
                required String guid,
                required int position,
                required int startMs,
                required int durationMs,
                Value<String?> title = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => EpisodeSoundbitesCompanion.insert(
                feedUrl: feedUrl,
                guid: guid,
                position: position,
                startMs: startMs,
                durationMs: durationMs,
                title: title,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$EpisodeSoundbitesTable, SoundbiteRow>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $EpisodeSoundbitesTable,
                    SoundbiteRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$EpisodeSoundbitesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $EpisodeSoundbitesTable,
      SoundbiteRow,
      $$EpisodeSoundbitesTableFilterComposer,
      $$EpisodeSoundbitesTableOrderingComposer,
      $$EpisodeSoundbitesTableAnnotationComposer,
      $$EpisodeSoundbitesTableCreateCompanionBuilder,
      $$EpisodeSoundbitesTableUpdateCompanionBuilder,
      (
        SoundbiteRow,
        BaseReferences<_$AppDatabase, $EpisodeSoundbitesTable, SoundbiteRow>,
      ),
      SoundbiteRow,
      PrefetchHooks Function()
    >;
typedef $$PodcastCategoriesTableCreateCompanionBuilder =
    PodcastCategoriesCompanion Function({
      required String feedUrl,
      required int position,
      required String name,
      Value<int> rowid,
    });
typedef $$PodcastCategoriesTableUpdateCompanionBuilder =
    PodcastCategoriesCompanion Function({
      Value<String> feedUrl,
      Value<int> position,
      Value<String> name,
      Value<int> rowid,
    });

class $$PodcastCategoriesTableFilterComposer
    extends Composer<_$AppDatabase, $PodcastCategoriesTable> {
  $$PodcastCategoriesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );
}

class $$PodcastCategoriesTableOrderingComposer
    extends Composer<_$AppDatabase, $PodcastCategoriesTable> {
  $$PodcastCategoriesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get feedUrl => $composableBuilder(
    column: $table.feedUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$PodcastCategoriesTableAnnotationComposer
    extends Composer<_$AppDatabase, $PodcastCategoriesTable> {
  $$PodcastCategoriesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get feedUrl =>
      $composableBuilder(column: $table.feedUrl, builder: (column) => column);

  GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);
}

class $$PodcastCategoriesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $PodcastCategoriesTable,
          FeedCategoryRow,
          $$PodcastCategoriesTableFilterComposer,
          $$PodcastCategoriesTableOrderingComposer,
          $$PodcastCategoriesTableAnnotationComposer,
          $$PodcastCategoriesTableCreateCompanionBuilder,
          $$PodcastCategoriesTableUpdateCompanionBuilder,
          (
            FeedCategoryRow,
            BaseReferences<
              _$AppDatabase,
              $PodcastCategoriesTable,
              FeedCategoryRow
            >,
          ),
          FeedCategoryRow,
          PrefetchHooks Function()
        > {
  $$PodcastCategoriesTableTableManager(
    _$AppDatabase db,
    $PodcastCategoriesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PodcastCategoriesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$PodcastCategoriesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$PodcastCategoriesTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> feedUrl = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PodcastCategoriesCompanion(
                feedUrl: feedUrl,
                position: position,
                name: name,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String feedUrl,
                required int position,
                required String name,
                Value<int> rowid = const Value.absent(),
              }) => PodcastCategoriesCompanion.insert(
                feedUrl: feedUrl,
                position: position,
                name: name,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$PodcastCategoriesTable, FeedCategoryRow>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $PodcastCategoriesTable,
                    FeedCategoryRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$PodcastCategoriesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $PodcastCategoriesTable,
      FeedCategoryRow,
      $$PodcastCategoriesTableFilterComposer,
      $$PodcastCategoriesTableOrderingComposer,
      $$PodcastCategoriesTableAnnotationComposer,
      $$PodcastCategoriesTableCreateCompanionBuilder,
      $$PodcastCategoriesTableUpdateCompanionBuilder,
      (
        FeedCategoryRow,
        BaseReferences<_$AppDatabase, $PodcastCategoriesTable, FeedCategoryRow>,
      ),
      FeedCategoryRow,
      PrefetchHooks Function()
    >;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $TranscriptLinesTableManager get transcriptLines =>
      $TranscriptLinesTableManager(_db, _db.transcriptLines);
  $TranscriptSearchTableManager get transcriptSearch =>
      $TranscriptSearchTableManager(_db, _db.transcriptSearch);
  $TranscriptIndexedTableManager get transcriptIndexed =>
      $TranscriptIndexedTableManager(_db, _db.transcriptIndexed);
  $EpisodeSearchTableManager get episodeSearch =>
      $EpisodeSearchTableManager(_db, _db.episodeSearch);
  $$PodcastsTableTableManager get podcasts =>
      $$PodcastsTableTableManager(_db, _db.podcasts);
  $$EpisodesTableTableManager get episodes =>
      $$EpisodesTableTableManager(_db, _db.episodes);
  $$EpisodeStatesTableTableManager get episodeStates =>
      $$EpisodeStatesTableTableManager(_db, _db.episodeStates);
  $$SettingsTableTableManager get settings =>
      $$SettingsTableTableManager(_db, _db.settings);
  $$QueueItemsTableTableManager get queueItems =>
      $$QueueItemsTableTableManager(_db, _db.queueItems);
  $$QueueMetaTableTableManager get queueMeta =>
      $$QueueMetaTableTableManager(_db, _db.queueMeta);
  $$DownloadsTableTableManager get downloads =>
      $$DownloadsTableTableManager(_db, _db.downloads);
  $$PodcastDownloadSettingsTableTableManager get podcastDownloadSettings =>
      $$PodcastDownloadSettingsTableTableManager(
        _db,
        _db.podcastDownloadSettings,
      );
  $$AutoDownloadDecisionsTableTableManager get autoDownloadDecisions =>
      $$AutoDownloadDecisionsTableTableManager(_db, _db.autoDownloadDecisions);
  $$SyncOutboxTableTableManager get syncOutbox =>
      $$SyncOutboxTableTableManager(_db, _db.syncOutbox);
  $$SettingStampsTableTableManager get settingStamps =>
      $$SettingStampsTableTableManager(_db, _db.settingStamps);
  $$SyncQueueRetainedTableTableManager get syncQueueRetained =>
      $$SyncQueueRetainedTableTableManager(_db, _db.syncQueueRetained);
  $$PodcastPlaybackSettingsTableTableManager get podcastPlaybackSettings =>
      $$PodcastPlaybackSettingsTableTableManager(
        _db,
        _db.podcastPlaybackSettings,
      );
  $$ListeningHistoryTableTableManager get listeningHistory =>
      $$ListeningHistoryTableTableManager(_db, _db.listeningHistory);
  $$ListeningStatsTableTableManager get listeningStats =>
      $$ListeningStatsTableTableManager(_db, _db.listeningStats);
  $$EpisodeArchiveTableTableManager get episodeArchive =>
      $$EpisodeArchiveTableTableManager(_db, _db.episodeArchive);
  $$SmartListsTableTableManager get smartLists =>
      $$SmartListsTableTableManager(_db, _db.smartLists);
  $$BookmarksTableTableManager get bookmarks =>
      $$BookmarksTableTableManager(_db, _db.bookmarks);
  $$FoldersTableTableManager get folders =>
      $$FoldersTableTableManager(_db, _db.folders);
  $$PodcastFoldersTableTableManager get podcastFolders =>
      $$PodcastFoldersTableTableManager(_db, _db.podcastFolders);
  $$PodcastEpisodeSortsTableTableManager get podcastEpisodeSorts =>
      $$PodcastEpisodeSortsTableTableManager(_db, _db.podcastEpisodeSorts);
  $$RadioFavouritesTableTableManager get radioFavourites =>
      $$RadioFavouritesTableTableManager(_db, _db.radioFavourites);
  $$LocalFilesTableTableManager get localFiles =>
      $$LocalFilesTableTableManager(_db, _db.localFiles);
  $$GeneratedTranscriptsTableTableManager get generatedTranscripts =>
      $$GeneratedTranscriptsTableTableManager(_db, _db.generatedTranscripts);
  $$PodcastPodrollTableTableManager get podcastPodroll =>
      $$PodcastPodrollTableTableManager(_db, _db.podcastPodroll);
  $$PodcastPeopleTableTableManager get podcastPeople =>
      $$PodcastPeopleTableTableManager(_db, _db.podcastPeople);
  $$EpisodeSoundbitesTableTableManager get episodeSoundbites =>
      $$EpisodeSoundbitesTableTableManager(_db, _db.episodeSoundbites);
  $$PodcastCategoriesTableTableManager get podcastCategories =>
      $$PodcastCategoriesTableTableManager(_db, _db.podcastCategories);
}
