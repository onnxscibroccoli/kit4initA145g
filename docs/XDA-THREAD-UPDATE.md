# XDA thread update — copy/paste draft

**Merry Christmas!** I've been working on the Galaxy A14 5G SM-A146U side of the DirtyInit workflow and have put together a self-service guide so other device owners can reproduce the setup without downloading somebody else's patched firmware.

The project is **kit4initA145g**:
https://github.com/onnxscibroccoli/kit4initA145g

I added a human-readable quickstart covering:
- Termux, Shizuku, SamsungRootKit and DirtyInit prerequisites.
- Where the Termux files and project scripts belong.
- The current manual SamsungRootKit → DirtyInit → `~/init` sequence.
- Optional Kali NetHunter Rootless installation and the project-specific PRoot/DISU paths.
- What is and is not persistent after reboot.
- Device/kernel compatibility checks and the logs needed for a useful report.

There is also a separate machine-readable setup contract for coding agents. It defines the required inputs, repository-side validation workflow, path layout, evidence labels, and actions agents must not take without the device owner's approval.

**Start here:** [Human-readable self-service guide](https://github.com/onnxscibroccoli/kit4initA145g/blob/docs/xda-self-service-guide/docs/XDA-QUICKSTART.md)  
**For agents:** [Machine-readable setup contract](https://github.com/onnxscibroccoli/kit4initA145g/blob/docs/xda-self-service-guide/docs/AGENT-SETUP.md)

The reference device is SM-A146U / Android 15 / A146USQUKEZJ3 / kernel 6.6.127. KernelSU LKM compatibility is device/kernel-specific; this is not a universal A14 binary or a claim that other variants are supported. Current baseline initialization is manual. Automatic post-reboot DirtyInit/KernelSU restoration is not claimed.

If you test another model, please post the exact model, build, baseband, `uname -r`, KMI, relevant checksums, and sanitized logs. Please distinguish a successful DirtyInit relay from a successful KernelSU root shell, services startup, DISU authorization, and Kali host-root command.

Thanks to the DirtyInit, SamsungRootKit, KernelSU, Shizuku and NetHunter maintainers for the upstream work this project builds on. Please tag the relevant original developers using their **actual XDA usernames** when replying; GitHub handles are not assumed to be identical to XDA handles.
