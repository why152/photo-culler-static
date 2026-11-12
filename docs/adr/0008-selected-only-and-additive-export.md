# Selected-only output and additions

Accepted 2026-11-13 for the personal review workflow.

New exports default to Keepers, including companion files. Existing sessions
start with this default unless the user explicitly selected full output under
the new interface. An interrupted older plan resumes with its original layout.

An explicit addition can reuse the last completed Keepers output of the same
source session. The app compares selected paths and hashes to the destination
before confirmation. Missing members are copied and read back. Existing equal
files are skipped and conflicting contents stop the operation. Deselected files
remain where they were. The initial manifest stays intact and each addition
stores its resumable report under Reports/Addition_<uuid>. A fresh export still
creates an independent output directory.
