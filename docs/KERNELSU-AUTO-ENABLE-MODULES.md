# KernelSU automatic activation policy

The device's KernelSU build uses the standard module state markers:

- \`/data/adb/modules/<id>/disable\` means disabled.
- New installs are staged under \`/data/adb/modules_update/<id>\`.
- KernelSU's \`on_post_fs_data()\` runs common \`/data/adb/post-fs-data.d\` scripts **before** \`handle_updated_modules()\`.
- During update rotation, KernelSU preserves an existing module's user-disabled state by copying its old \`disable\` marker into the new directory.

The source for this device branch (\`diabl0w/KernelSU@samsung-v2.2\`) confirms that a fresh install is enabled by default unless a disable marker is present, and that update rotation preserves the old module's disabled state.

## Broccoli policy

\`scripts/ksu-auto-enable-modules.sh\` is installed as:

\`/data/adb/post-fs-data.d/00-broccoli-auto-enable-modules.sh\`

Before KernelSU rotates staged updates, it removes a staged \`disable\` marker only when the currently installed module was not already disabled. This means:

- New modules are enabled automatically at the next boot, even if their staged payload contains a disable marker.
- Updates to currently enabled modules are not left disabled by a staged marker.
- A module that the user had already disabled remains disabled; KernelSU recreates the old marker during update rotation.
- Pending removals are untouched.
- Active module directories are never edited by this script.
- It does not enable/disable the Zygisk framework, alter module contents, or request a reboot.

To intentionally disable a module, use KernelSU Manager or \`ksud module disable <id>\` after installation. That creates the authoritative marker in \`/data/adb/modules/<id>/disable\`, which this policy preserves.

## Install / verify

The repository script is tested with isolated fixtures:

\`\`\`bash
bash -n scripts/ksu-auto-enable-modules.sh
bash tests/ksu-auto-enable-modules.test.sh
\`\`\`

On-device installation is performed only after tests pass:

\`\`\`bash
su -M -c 'mkdir -p /data/adb/post-fs-data.d'
su -M -c 'cp "$HOME/kit4initA145g/scripts/ksu-auto-enable-modules.sh" /data/adb/post-fs-data.d/00-broccoli-auto-enable-modules.sh'
su -M -c 'chmod 0755 /data/adb/post-fs-data.d/00-broccoli-auto-enable-modules.sh'
su -M -c 'restorecon /data/adb/post-fs-data.d /data/adb/post-fs-data.d/00-broccoli-auto-enable-modules.sh 2>/dev/null || true'
\`\`\`

A live post-fs-data execution is proven only after the next boot. No reboot is initiated by this installer or policy.


## Current implementation status — 2026-12-24

- Host/Termux regression tests pass on the SM-A146U for new installs, active updates, preserved user-disabled modules, pending removals, invalid IDs, and idempotency.
- The script and CI test are committed to feat/kernelsu-lkm-a146u.
- The live hook is installed at /data/adb/post-fs-data.d/00-broccoli-auto-enable-modules.sh with mode 0755 and SELinux label u:object_r:adb_data_file:s0. Its SHA-256 matches the repository script, and the production-mode dry run returned 0. The live post-fs-data execution remains NOT_PROVEN until the next boot.
- No reboot has been performed. Live post-fs-data execution remains NOT_PROVEN until the hook is installed and a separately approved future boot reaches that stage.


Safety: KernelSU's own post-fs-data implementation skips all common post-fs-data.d scripts in safe mode and disables modules for that boot. Therefore this auto-enable policy is not executed during KernelSU safe mode; it does not defeat the recovery path.


Validation evidence:
- On-device: all four regression suites passed on 2026-12-24 (ksuinit, KernelSU preflight, DirtyInit watcher, and auto-enable marker policy).
- GitHub Actions Run #84 completed successfully with all four jobs green: https://github.com/onnxscibroccoli/kit4initA145g/actions/runs/51673057537.
- The live hook was copied and hash-compared against the repository version; its production dry run returned 0.
- The first actual post-fs-data execution remains pending the next approved boot.
