from pathlib import Path
p=Path.home()/"DirtyInit-source/native/dirtyinit.c"
s=p.read_text()
backup=p.with_suffix(".c.pre-stable-20261217")
if not backup.exists():
    backup.write_text(s)

old='''static int setexeccon_relay(int sock, const char *context) {
    int64_t fd = relay_openat(sock, "/proc/self/attr/exec",
                              MY_O_WRONLY, 0);
    if (fd < 0) {
        fprintf(stderr, "dexec: cannot open /proc/self/attr/exec: %s\\n",
                errno_str((int)-fd));
        return -1;
    }
    size_t len = strlen(context);
    int64_t wr;
    if (len > 0) {
        wr = relay_write(sock, fd, context, len + 1);
    } else {
        wr = relay_write(sock, fd, "\\n", 1);
    }
    relay_close(sock, fd);

    if (wr < 0) {
        fprintf(stderr, "dexec: setexeccon write failed: %s\\n",
                errno_str((int)-wr));
        return -1;
    }

    /* Verify: read back what was actually set */
    if (len > 0) {
        int64_t rfd = relay_openat(sock, "/proc/self/attr/exec", MY_O_RDONLY, 0);
        if (rfd >= 0) {
            char readback[256];
            memset(readback, 0, sizeof(readback));
            int64_t rn = relay_read(sock, rfd, readback, sizeof(readback) - 1);
            relay_close(sock, rfd);
            if (rn > 0) {
                readback[rn] = '\\0';
                /* Strip trailing newline */
                while (rn > 0 && (readback[rn-1] == '\\n' || readback[rn-1] == '\\0'))
                    readback[--rn] = '\\0';
                if (strcmp(readback, context) != 0)
                    fprintf(stderr, "dexec: WARNING: setexeccon mismatch!\\n"
                            "  wanted: '%s'\\n  actual: '%s'\\n", context, readback);
            } else {
                fprintf(stderr, "dexec: WARNING: /proc/self/attr/exec is empty after write\\n");
            }
        }
    }
    return 0;
}'''
new='''static int setexeccon_relay(int sock, const char *context) {
    int64_t fd = relay_openat(sock, "/proc/self/attr/exec",
                              MY_O_WRONLY, 0);
    if (fd < 0) {
        fprintf(stderr, "dexec: cannot open /proc/self/attr/exec: %s\\n",
                errno_str((int)-fd));
        return -1;
    }

    size_t len = strlen(context);
    int64_t wr = (len > 0)
        ? relay_write(sock, fd, context, len + 1)
        : relay_write(sock, fd, "\\n", 1);
    relay_close(sock, fd);

    if (wr < 0) {
        fprintf(stderr, "dexec: setexeccon write failed: %s\\n",
                errno_str((int)-wr));
        return -1;
    }

    /* A non-empty requested context must read back exactly.  Continuing
     * after a mismatch can launch a child in the wrong SELinux domain. */
    if (len == 0)
        return 0;

    int64_t rfd = relay_openat(sock, "/proc/self/attr/exec", MY_O_RDONLY, 0);
    if (rfd < 0) {
        fprintf(stderr, "dexec: cannot verify exec context: %s\\n",
                errno_str((int)-rfd));
        return -1;
    }

    char readback[256];
    memset(readback, 0, sizeof(readback));
    int64_t rn = relay_read(sock, rfd, readback, sizeof(readback) - 1);
    relay_close(sock, rfd);
    if (rn <= 0) {
        fprintf(stderr, "dexec: exec context readback failed: %s\\n",
                rn < 0 ? errno_str((int)-rn) : "empty");
        return -1;
    }

    readback[rn] = '\\0';
    while (rn > 0 && (readback[rn - 1] == '\\n' || readback[rn - 1] == '\\0'))
        readback[--rn] = '\\0';

    if (strcmp(readback, context) != 0) {
        fprintf(stderr, "dexec: FATAL: exec context mismatch\\n"
                        "  wanted: '%s'\\n  actual: '%s'\\n",
                context, readback);
        return -1;
    }
    return 0;
}'''
if old not in s:
    raise SystemExit("setexeccon function block not found")
s=s.replace(old,new,1)

old='''    setexeccon_relay(sock, "");

    /* ── Phase 0: Parse -d/--domain flag'''
new='''    if (setexeccon_relay(sock, "") < 0) {
        fprintf(stderr, "dexec: cannot clear stale exec context; refusing execution\\n");
        return 1;
    }

    /* ── Phase 0: Parse -d/--domain flag'''
if old not in s: raise SystemExit("entry clear block not found")
s=s.replace(old,new,1)

old='''        send_full(sock, page, PAGE_SIZE);
        uint8_t resp[PAGE_SIZE];
        recv_full(sock, resp, PAGE_SIZE);
        int64_t exec_ret = unpack_i64(resp);'''
new='''        if (send_full(sock, page, PAGE_SIZE) < 0) {
            fprintf(stderr, "dexec: failed to send execve request to relay\\n");
            goto child_abort;
        }
        uint8_t resp[PAGE_SIZE];
        if (recv_full(sock, resp, PAGE_SIZE) < 0) {
            fprintf(stderr, "dexec: failed to receive execve result from relay\\n");
            goto child_abort;
        }
        int64_t exec_ret = unpack_i64(resp);'''
if old not in s: raise SystemExit("execve send/recv block not found")
s=s.replace(old,new,1)

start=s.index('''    /* Wait for child with WNOHANG, then poll with increasing delays up to 75s.''')
end=s.index('''    /* Write end marker */''',start)
newwait='''    /* Wait for child with WNOHANG and bounded backoff (75s maximum).
     * Return the real child exit status to the caller; the previous code
     * always returned zero even when the child failed or was killed. */
    {
        uint8_t wbuf[4] = {0};
        int timed_out = 0;
        int64_t wr = send_syscall(sock, SYS_wait4,
            (uint64_t)child_pid, 0, MY_WNOHANG, 0, 0, 0,
            FLAG_X1_DATA, NULL, 0, wbuf, 4);

        if (wr == 0) {
            int waited = 0;
            const int intervals[] = {1, 2, 5, 10, 15, 20, 22};
            const int nintervals = (int)(sizeof(intervals) / sizeof(intervals[0]));
            for (int iv = 0; iv < nintervals && wr == 0; iv++) {
                sleep((unsigned)intervals[iv]);
                waited += intervals[iv];
                wr = send_syscall(sock, SYS_wait4,
                    (uint64_t)child_pid, 0, MY_WNOHANG, 0, 0, 0,
                    FLAG_X1_DATA, NULL, 0, wbuf, 4);
            }
            if (wr == 0) {
                timed_out = 1;
                fprintf(stderr, "dexec: child %lld timed out after %ds; sending SIGKILL\\n",
                        (long long)child_pid, waited);
                relay_kill(sock, (int)child_pid, 9);
                wr = send_syscall(sock, SYS_wait4,
                    (uint64_t)child_pid, 0, 0, 0, 0, 0,
                    FLAG_X1_DATA, NULL, 0, wbuf, 4);
            }
        }

        if (wr > 0) {
            uint32_t wstat = unpack_u32(wbuf);
            if (timed_out) {
                printf("[%lld] timed out; killed\\n", (long long)child_pid);
                ret = 124;
            } else if (WIFEXITED((int)wstat)) {
                int child_rc = WEXITSTATUS((int)wstat);
                printf("[%lld] exited %d\\n", (long long)child_pid, child_rc);
                ret = child_rc;
            } else if (WIFSIGNALED((int)wstat)) {
                int sig = WTERMSIG((int)wstat);
                printf("[%lld] killed by signal %d\\n", (long long)child_pid, sig);
                ret = 128 + sig;
            } else {
                fprintf(stderr, "dexec: child %lld returned unrecognized wait status 0x%x\\n",
                        (long long)child_pid, wstat);
                ret = 125;
            }
        } else if (wr < 0) {
            fprintf(stderr, "dexec: wait4 failed: %s\\n", errno_str((int)-wr));
            /* Best-effort cleanup if relay communication is still available. */
            relay_kill(sock, (int)child_pid, 9);
            ret = 125;
        } else {
            fprintf(stderr, "dexec: child %lld remained unreaped after timeout kill\\n",
                    (long long)child_pid);
            ret = 124;
        }
    }

'''
s=s[:start]+newwait+s[end:]

old='''    ret = 0;
    goto cleanup;'''
new='''    goto cleanup;'''
if old not in s: raise SystemExit("unconditional success return not found")
s=s.replace(old,new,1)

old='''    setexeccon_relay(sock, "");
    (void)execcon_set;  /* suppress unused-variable warning */'''
new='''    if (setexeccon_relay(sock, "") < 0) {
        fprintf(stderr, "dexec: WARNING: failed to clear exec context during cleanup\\n");
        if (ret == 0) ret = 125;
    }
    (void)execcon_set;  /* suppress unused-variable warning */'''
if old not in s: raise SystemExit("cleanup clear block not found")
s=s.replace(old,new,1)

p.write_text(s)
print("PATCHED",p)
print("BACKUP",backup)