# SM-A146U Confirmed Working Notes

From XDA post by onnxscibroccoli (2026).

## Firmware
- Model: SM-A146U (a14xmsq / a14xm)
- Build: A146USQUKEZJ3
- Android 15, kernel 6.6.127-android15-8-abA146USQUKEZJ3-4k
- MediaTek mt6833, ~3.5 GB RAM + zram

## Session Result
- Reused existing relay (PID 27801)
- 163 commands available
- uid=0(root) context=u:r:init:s0 Permissive

## libbase.so
- Path: `/system/lib64/libbase.so`
- Size: 202544
- MD5: 4661de35b96e072bf0266913ccd1faff
- SHA-256: 3d246de9bc608a5aba14af2a32dff5615feb54a291dda4a9121f87c753518f3b
- Note: `ls -l` segfaults under relay; use wc/md5sum/sha256sum

## Next Steps
- OverlayFS / scratch.img tests
- Hooking module testing (PACM bypass example format available in XDA)
- Longer dmesg / stability monitoring
