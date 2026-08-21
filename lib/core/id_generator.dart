/// Supplies ids for new rows.
///
/// Injected rather than called directly so tests get predictable ids and the
/// domain layer stays free of a uuid dependency.
typedef IdGenerator = String Function();
