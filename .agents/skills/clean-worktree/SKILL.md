---
name: clean-worktree
description: Clean a specified Git worktree and its attributable macOS or iOS build artifacts while preserving shared build pools and other worktrees.
---

# Clean a worktree and its build artifacts

Identify the requested worktree and the cleanup scope before deleting anything. If the user specifies a worktree, do not clean other worktrees. Cleaning a worktree does not by itself authorize removing the checkout, deleting its branch, resetting tracked changes, or deleting untracked user files. If the user explicitly asks to remove a worktree, use `git worktree remove` after checking its state; preserve uncommitted work unless the user explicitly authorizes its removal.

1. Inspect the worktree with `git status --short --branch` and `git worktree list --porcelain`. Check for nested or linked worktrees, symlinks, and running builds or tests before removing directories. Preserve other worktrees even if they sit inside an ignored build directory.
2. Identify build outputs attributable to this worktree from its build configuration, commands, logs, and paths. For macOS and iOS projects, consider worktree-local SwiftPM `.build`, Xcode DerivedData/build directories, and worktree-specific simulator test results or archives. A project name or timestamp alone does not prove ownership of a global DerivedData directory. Resolve paths and symlinks and verify attribution before deleting external directories; if attribution is uncertain, leave them in place and report them.
3. Detect shared caches and pools first. A configured `-derivedDataPath`, `XCODEBUILD_POOL_DIR`, wrapper, project instructions, or common cache path may point at data used by multiple worktrees. Never remove shared pool slots, locks, package caches, simulator runtimes, devices, or globally shared artifacts as part of a worktree-only cleanup. If a build falls back outside a pool, only remove its separate artifacts when their ownership is established. Do not change pool configuration or start a build merely to clean up.
4. Remove identifiable, regenerable artifacts within the authorized scope. Inspect mixed directories before deleting them: preserve nested worktrees, source repositories with uncommitted changes, credentials, certificates, user-created files, backups, and release packages unless their removal was explicitly requested. Do not remove active build outputs or terminate unrelated processes. If a whole directory cannot safely be removed, clean only confirmed generated subdirectories.
5. Recheck worktree status and report what was removed, what was retained, and approximate space reclaimed when practical. If cleanup is blocked by ambiguity or unsaved work, explain the exact blocker rather than treating unrelated data as disposable.
