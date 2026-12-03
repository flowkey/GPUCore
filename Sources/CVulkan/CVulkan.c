// SwiftPM needs one source file per C target, and CVulkan is otherwise header-only.
//
// This file doesn't include the headers. `counted_by` on parameters needs -fexperimental-bounds-safety-attributes in
// C, which Swift's importer has and a remote package can't set.
