import 'package:uuid/uuid.dart';

export '../../core/id_generator.dart' show IdGenerator;

const _uuid = Uuid();

/// UUIDv7: random, but with a millisecond timestamp in the high bits.
///
/// Time-sortable ids keep index locality on inserts and make a row's rough age
/// readable without a join, while staying collision-free across devices that
/// generate ids offline.
String uuidV7() => _uuid.v7();
