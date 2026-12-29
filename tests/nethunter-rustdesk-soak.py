#!/data/data/com.termux/files/usr/bin/python3
"""Five-minute live XFCE/RustDesk host soak using guest-visible process names."""
import math, os, socket, subprocess, time
from datetime import datetime
from pathlib import Path

H = Path(os.environ["HOME"])
PREFIX = os.environ["PREFIX"]
ROOTFS = Path("/data/local/tmp/kali/rootfs")
OUT = H / ("rustdesk-xfce-soak-" + datetime.now().strftime("%Y%m%d-%H%M%S") + ".log")
DURATION = 300
INTERVAL = 10
SAMPLES = math.ceil(DURATION / INTERVAL)

def run(argv, timeout=10):
    return subprocess.run(argv, text=True, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, timeout=timeout)

def guest(command, timeout=10):
    return run(["su", "-M", "-c", "chroot " + str(ROOTFS) + " " + command], timeout)

def port_ok(port):
    s = socket.socket()
    s.settimeout(1)
    try:
        return s.connect_ex(("127.0.0.1", port)) == 0
    finally:
        s.close()

def process_ids():
    p = guest("/usr/bin/ps -A -o pid,stat,comm,args")
    if p.returncode:
        raise RuntimeError("guest ps failed: " + p.stdout[-500:])
    found = {k: None for k in ("server", "tray", "vnc", "xfce", "wm", "panel", "desktop", "settings", "thunar", "dbus")}
    for line in p.stdout.splitlines():
        a = line.split(None, 3)
        if len(a) < 4:
            continue
        pid, stat, comm, args = a
        if "Z" in stat:
            continue
        c = comm.lower()
        if c == "rustdesk" and "--server" in args:
            found["server"] = pid
        elif c == "rustdesk" and "--tray" in args:
            found["tray"] = pid
        elif c in ("xtigervnc", "xvnc") and ":1" in args:
            found["vnc"] = pid
        elif c == "xfce4-session":
            found["xfce"] = pid
        elif c == "xfwm4":
            found["wm"] = pid
        elif c == "xfce4-panel":
            found["panel"] = pid
        elif c in ("xfdesktop", "xfdesktop4"):
            found["desktop"] = pid
        elif c == "xfsettingsd":
            found["settings"] = pid
        elif c == "thunar":
            found["thunar"] = pid
        elif c in ("dbus-run-sessio", "dbus-run-session"):
            found["dbus"] = pid
    return found

def vnc_proot_count():
    p = run(["su", "-M", "-c", "ps -A -o pid,comm,args"])
    return sum(1 for line in p.stdout.splitlines()
               if len(line.split(None, 2)) >= 3
               and line.split(None, 2)[1] == "proot"
               and "vncserver :1" in line)

def x11_ready():
    p = guest("/usr/bin/env -i HOME=/root PATH=/usr/bin:/bin DISPLAY=:1 XAUTHORITY=/root/.Xauthority /usr/bin/xwininfo -root")
    return p.returncode == 0 and "Width: 1280" in p.stdout and "Height: 720" in p.stdout

def framebuffer_ready():
    capture = guest("/usr/bin/env -i HOME=/root PATH=/usr/bin:/bin DISPLAY=:1 XAUTHORITY=/root/.Xauthority /usr/bin/xwd -root -silent -out /tmp/xfce-soak.xwd", timeout=20)
    if capture.returncode != 0:
        return False, 0, capture.stdout[-400:]
    stat = guest("/usr/bin/stat -c %s /tmp/xfce-soak.xwd")
    try:
        size = int(stat.stdout.strip().splitlines()[-1])
    except Exception:
        size = 0
    guest("/usr/bin/rm -f /tmp/xfce-soak.xwd")
    return stat.returncode == 0 and size > 1000000, size, stat.stdout[-400:]

def window_tree_ok():
    cmd = "/usr/bin/env -i HOME=/root PATH=/usr/bin:/bin DISPLAY=:1 XAUTHORITY=/root/.Xauthority /usr/bin/xwininfo -root -tree"
    p = guest(cmd)
    required = ("xfce4-panel", "xfdesktop", "xfwm4", "Thunar")
    good = p.returncode == 0 and all(x in p.stdout for x in required)
    no_dialog = "Plugin loading failure" not in p.stdout
    no_twm = "twm" not in p.stdout and "xterm" not in p.stdout
    return good and no_dialog and no_twm, p.stdout[-600:]

def memory():
    values = {}
    for line in Path("/proc/meminfo").read_text().splitlines():
        if line.startswith(("MemAvailable:", "SwapFree:")):
            key, value = line.split(":", 1)
            values[key] = int(value.split()[0])
    return values

def stamp():
    return datetime.now().astimezone().isoformat(timespec="seconds")

failures = []
previous = None
with OUT.open("w", encoding="utf-8") as f:
    f.write(f"RUSTDESK_XFCE_SOAK_START={stamp()} duration_s={DURATION} interval_s={INTERVAL}\n")
    f.flush()
    # Confirm the repaired SVG loader before the timed loop.
    svg = guest("/usr/bin/gdk-pixbuf-thumbnailer -s 48 /usr/share/icons/Tango/scalable/status/image-missing.svg /tmp/xfce-svg-soak.png")
    svg_stat = guest("/usr/bin/stat -c %s /tmp/xfce-svg-soak.png") if svg.returncode == 0 else None
    guest("/usr/bin/rm -f /tmp/xfce-svg-soak.png")
    if svg.returncode != 0 or svg_stat is None or svg_stat.returncode != 0:
        failures.append("SVG_ICON_LOAD_FAIL " + svg.stdout[-400:])
    for i in range(SAMPLES):
        try:
            pids = process_ids()
            ports = {port: port_ok(port) for port in (5901, 21116, 21117)}
            service = run(["sv", "status", PREFIX + "/var/service/rustdesk-desktop"], timeout=5).stdout.strip()
            x11 = x11_ready()
            tree_ok, tree_detail = window_tree_ok()
            proot_count = vnc_proot_count()
            required = ("server", "tray", "vnc", "xfce", "wm", "panel", "desktop", "settings", "thunar", "dbus")
            healthy = (
                all(pids[k] for k in required)
                and all(ports.values())
                and service.startswith("run:")
                and x11 and tree_ok and proot_count == 1
            )
            changed = []
            if previous:
                for key in required:
                    if pids[key] != previous[key]:
                        changed.append(key)
            if changed:
                failures.append(f"sample={i} PID_CHANGE={','.join(changed)}")
            if proot_count != 1:
                failures.append(f"sample={i} VNC_PROOT_COUNT={proot_count}")
            if not healthy:
                failures.append(f"sample={i} HEALTH_FAIL pids={pids} ports={ports} x11={x11} tree={tree_ok} service={service} detail={tree_detail}")
            frame = "not-sampled"
            if i % 6 == 0 or i == SAMPLES - 1:
                ok, size, detail = framebuffer_ready()
                frame = f"{int(ok)}:{size}"
                if not ok:
                    failures.append(f"sample={i} FRAMEBUFFER_FAIL size={size} detail={detail}")
            m = memory()
            line = (
                f"{stamp()} sample={i+1}/{SAMPLES} healthy={int(healthy)} "
                f"pids={pids} ports={ports} proot_count={proot_count} "
                f"x11={int(x11)} tree={int(tree_ok)} framebuffer={frame} "
                f"mem_kb={m.get('MemAvailable')} swap_kb={m.get('SwapFree')} service={service}"
            )
            f.write(line + "\n")
            f.flush()
            previous = pids
        except Exception as e:
            failures.append(f"sample={i} EXCEPTION={type(e).__name__}:{e}")
            f.write(f"{stamp()} sample={i+1}/{SAMPLES} EXCEPTION={type(e).__name__}:{e}\n")
            f.flush()
        if i + 1 < SAMPLES:
            time.sleep(INTERVAL)
    f.write(f"RUSTDESK_XFCE_SOAK_SAMPLES={SAMPLES}\n")
    f.write(f"RUSTDESK_XFCE_SOAK_FAILURES={len(failures)}\n")
    for item in failures:
        f.write("FAILURE " + item + "\n")
    f.write("RUSTDESK_XFCE_SOAK_RESULT=" + ("PASS" if not failures else "FAIL") + "\n")
    f.write("RUSTDESK_XFCE_SOAK_END=" + stamp() + "\n")

print("SOAK_LOG=" + str(OUT))
print("RUSTDESK_XFCE_SOAK_RESULT=" + ("PASS" if not failures else "FAIL"))
print("RUSTDESK_XFCE_SOAK_FAILURES=" + str(len(failures)))
