// Shipped default plan values encoded into the signed `default_plan_values`
// boot-image resource (src/md/features/module_budget_request.md).
//
// All user programs and non-sensitive system services default to elastic
// budgets. Only explicitly marked secret-handling services set
// `budget_strict = 1` (`limit == reserved`, zero shared pool).
// To replace a machine module's Network endpoint, add both fields to
// its owner row: network_host = "source.example", network_port = 443.
owners = [
  // Post-ready elastic ceilings for shipped modules.
  { owner = "browser",       budget_pages = 24576 },
  { owner = "clock",         budget_pages = 10240 },
  { owner = "debugger",      budget_pages = 5632 },
  { owner = "doom",          budget_pages = 16384 },
  { owner = "kino",          budget_pages = 16384 },
  { owner = "guest_builder", budget_pages = 92160 },
  { owner = "linux",         budget_share_parts = 256 },
  { owner = "paint",         budget_pages = 16384 },
  { owner = "recipes",       budget_share_parts = 256 },

  // Strict secret-handling services (zero shared pool, zero side-channel).
  { owner = "entropy",       budget_strict = 1 },
  { owner = "tpm",           budget_strict = 1 },
  { owner = "unlock",        budget_strict = 1 },
]
