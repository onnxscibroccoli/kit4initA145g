from pathlib import Path
p=Path.home()/"DirtyInit-source/native/dirtyinit.c"
s=p.read_text()
old='''        dispatch_line(&sock, combined);
        shutdown(sock, SHUT_RDWR);
        close(sock);
        return 0;
    }

    case MODE_RAW: {'''
new='''        int dispatch_rc;
        if (strcmp(argv_main[cmd_start], "dexec") == 0 ||
            strcmp(argv_main[cmd_start], "exec") == 0) {
            /* Preserve argv boundaries for domain execution.  The previous
             * join-and-reparse path split arguments containing spaces. */
            dispatch_rc = cmd_dexec(sock, argc_main - cmd_start,
                                    &argv_main[cmd_start]);
        } else if (argv_main[cmd_start][0] == '/') {
            /* Absolute-path shorthand is dexec <binary> [args...]. */
            int n = argc_main - cmd_start;
            if (n + 1 > MAX_ARGS) {
                fprintf(stderr, "dexec: too many command arguments (%d)\\n", n);
                dispatch_rc = 1;
            } else {
                char *dargv[MAX_ARGS];
                dargv[0] = (char *)"dexec";
                for (int i = 0; i < n; i++)
                    dargv[i + 1] = argv_main[cmd_start + i];
                dispatch_rc = cmd_dexec(sock, n + 1, dargv);
            }
        } else {
            dispatch_rc = dispatch_line(&sock, combined);
        }
        shutdown(sock, SHUT_RDWR);
        close(sock);
        if (dispatch_rc == DISPATCH_EXIT) return 0;
        return dispatch_rc < 0 ? 1 : dispatch_rc;
    }

    case MODE_RAW: {'''
if old not in s: raise SystemExit("MODE_COMMAND block not found")
s=s.replace(old,new,1)
old='''        dispatch_line(&sock, combined);
        shutdown(sock, SHUT_RDWR);
        close(sock);
        return 0;
    }

    case MODE_FILE: {'''
new='''        int dispatch_rc = dispatch_line(&sock, combined);
        shutdown(sock, SHUT_RDWR);
        close(sock);
        if (dispatch_rc == DISPATCH_EXIT) return 0;
        return dispatch_rc < 0 ? 1 : dispatch_rc;
    }

    case MODE_FILE: {'''
if old not in s: raise SystemExit("MODE_RAW block not found")
s=s.replace(old,new,1)
old='''        char line[INPUT_BUF_SIZE];
        while (fgets(line, sizeof(line), fp)) {
            char *t = trim(line);
            if (*t == '\\0' || *t == '#') continue;
            printf(">> %s\\n", t);
            int rc = dispatch_line(&sock, t);
            if (rc == DISPATCH_EXIT) break;
        }
        fclose(fp);
        shutdown(sock, SHUT_RDWR);
        close(sock);
        return 0;'''
new='''        char line[INPUT_BUF_SIZE];
        int file_rc = 0;
        while (fgets(line, sizeof(line), fp)) {
            char *t = trim(line);
            if (*t == '\\0' || *t == '#') continue;
            printf(">> %s\\n", t);
            int rc = dispatch_line(&sock, t);
            if (rc == DISPATCH_EXIT) break;
            if (rc != 0) file_rc = rc < 0 ? 1 : rc;
        }
        fclose(fp);
        shutdown(sock, SHUT_RDWR);
        close(sock);
        return file_rc;'''
if old not in s: raise SystemExit("MODE_FILE block not found")
s=s.replace(old,new,1)
p.write_text(s)
print("PATCHED main dispatch status + argv preservation")