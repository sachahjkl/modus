let script_fonts_planner = {
    name = "script_fonts_planner",
    about = "The planner of the machine tests of a script font set that the plan of principal 0 names (src/md/features/script_fonts.md, \"The chosen form\")",
    form = .Process,
    boot_image = "plan_and_audit",
    defines = {},
  } in
[
  // One source for both planners of the script font set: the define picks
  // the set that the plan names, the whole font outlines or the cut ones.
  script_fonts_planner,
  script_fonts_planner with {
    name = "script_fonts_cut_planner",
    defines = { SCRIPT_FONTS_PLANNER_NAMES_A_CUT_SET = true },
  },
]
