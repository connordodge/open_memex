// The phone map host (WI #372, Spec #349 R39, R43, R61, D14), Key
// `mind-map-view`.

/// Test-only work counter: how many times the phone map laid out
/// (`layoutMindMap`). A plain top-level int, never read by production code
/// (TD9: pan and zoom never lay out).
int debugMobileMapLayoutRuns = 0;
