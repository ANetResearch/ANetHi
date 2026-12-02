# Requests to and from WP-UI

Format: `- [open|done] <date> <what> — <why> (<file>)`. Append-only.

## From WP-UI (part 2)

1. WP0 / owner of `scripts/gen_icons.py`: the generator also writes `Assets/Icons.xcassets/lucide-*.imageset`; those were deleted (raster rule, spec 10.3.7). Remove the `--out-xcassets` output (or leave the flag off) so they do not come back. `lint-icons.sh` checks the Swift catalogue against `ICONS`, not the imagesets.
2. Share extension owner: `Extensions/Share/ShareSlip.swift` still uses `HiLiveSlipView` (v3 slip chrome, in HiDesign `Note/`). It, `HiSlipChrome`, `HiStamp` and `App/Sources/Note/NoteSupport.swift` (`StampKind.hi`) cannot be deleted until the extension moves to Sh components.
3. `THIRD-PARTY-NOTICES.md` lists only the Feather-derived icons; it has no per-icon list for the ISC icons although it says "only icons actually used". `lint-icons.sh` warns about unused catalogue icons (about 30); trimming them is a `gen_icons.py` run.
4. `App/Sources/Command/CommandKit.swift` (no owner in 8.x) was edited by WP-UI for the icon sizes and the task-step pair list.
