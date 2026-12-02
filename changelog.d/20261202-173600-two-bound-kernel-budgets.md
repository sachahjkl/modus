type: Changed

**Two-bound kernel budgets and live parent adjustment.** Kernel budgets now separate guaranteed `reserved` pages from an elastic `limit` ceiling in `Budget_Create` and expose two-bound page accounting through `Budget_Read`. Parents holding `Control` on a child budget handle can adjust `(reserved, limit)` in place through `Budget_Update`, while started processes receive `CONTEXT_BUDGET` without `Control`.
