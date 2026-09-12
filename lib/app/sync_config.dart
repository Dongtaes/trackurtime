/// Where sync points, supplied at build time:
///
/// ```
/// flutter build linux --dart-define=SUPABASE_URL=... \
///                     --dart-define=SUPABASE_PUBLISHABLE_KEY=...
/// ```
///
/// The publishable (anon) key is public by design and ships in the binary; RLS is what
/// keeps one account's rows out of another's. The service key must never
/// appear in this repository or in a build.
const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const supabasePublishableKey = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');

/// False in a build made without the defines. Supabase is then never
/// initialised, and the settings screen says so rather than throwing on
/// `Supabase.instance` — an app without sync is the app as it shipped in v1.
const syncIsConfigured = supabaseUrl != '' && supabasePublishableKey != '';
