#!/usr/bin/env python3
import sys
import os
import json
import subprocess
import re
import getpass
import time
import shutil
import signal
import threading
import ctypes

REQUIRED_TOOLS = ["fprintd-list", "fprintd-enroll", "fprintd-delete"]

PACKAGE_MANAGERS = [
    # executable, id, display label, package name, install arguments
    ("pacman", "pacman", "pacman", "fprintd", ["-S", "--needed", "--noconfirm", "fprintd"]),
    ("apt-get", "apt", "apt", "fprintd", ["install", "-y", "fprintd"]),
    ("dnf", "dnf", "dnf", "fprintd", ["install", "-y", "fprintd"]),
    ("zypper", "zypper", "zypper", "fprintd", ["--non-interactive", "install", "fprintd"]),
    ("xbps-install", "xbps", "xbps-install", "fprintd", ["-Sy", "fprintd"]),
    ("apk", "apk", "apk", "fprintd", ["add", "fprintd"]),
    ("emerge", "emerge", "emerge", "sys-auth/fprintd", ["--ask=n", "sys-auth/fprintd"]),
]

TRUSTED_BIN_DIRS = ("/usr/bin", "/usr/sbin", "/bin", "/sbin", "/usr/local/bin", "/usr/local/sbin")

def find_trusted_binary(name):
    if not name:
        return ""
    for directory in TRUSTED_BIN_DIRS:
        candidate = os.path.join(directory, name)
        if os.path.isfile(candidate) and os.access(candidate, os.X_OK):
            return candidate
    return ""

def missing_tools():
    return [name for name in REQUIRED_TOOLS if shutil.which(name) is None]

def detect_package_manager():
    if os.path.exists("/etc/NIXOS"):
        return {"id": "nix", "label": "NixOS", "command": "", "args": [], "package": "fprintd", "supported": False}
    for exe, pm_id, label, package, args in PACKAGE_MANAGERS:
        if find_trusted_binary(exe):
            return {"id": pm_id, "label": label, "command": exe, "args": args, "package": package, "supported": True}
    return {"id": "unknown", "label": "", "command": "", "args": [], "package": "fprintd", "supported": False}

VALID_FINGERS = [
    "right-thumb",
    "right-index-finger",
    "right-middle-finger",
    "right-ring-finger",
    "right-little-finger",
    "left-thumb",
    "left-index-finger",
    "left-middle-finger",
    "left-ring-finger",
    "left-little-finger"
]

def get_current_user():
    return os.environ.get("USER") or getpass.getuser()

def get_dbus_property(obj_path, prop):
    try:
        res = subprocess.run(
            ["busctl", "get-property", "net.reactivated.Fprint", obj_path, "net.reactivated.Fprint.Device", prop],
            capture_output=True,
            text=True,
            timeout=2,
            env=dict(os.environ, LC_ALL="C")
        )
        if res.returncode == 0:
            val = res.stdout.strip()
            # Format like 's "Synaptics Sensors"' or 'i 9'
            parts = val.split(" ", 1)
            if len(parts) == 2:
                sig, v = parts
                if sig == "s":
                    return v.strip('"')
                elif sig == "i" or sig == "u":
                    return int(v)
                elif sig == "b":
                    return v.lower() == "true"
            return val
    except Exception:
        pass
    return None

def get_device_info():
    user = get_current_user()
    missing = missing_tools()
    if missing:
        return {"installed": False, "missing": missing, "available": False, "device": "", "scan_type": "", "stages": 0, "fingers": [], "error": ""}
    try:
        res = subprocess.run(
            ["fprintd-list", user],
            capture_output=True,
            text=True,
            timeout=4,
            env=dict(os.environ, LC_ALL="C")
        )
        out = (res.stdout or "") + (res.stderr or "")
        dev_match = re.search(r"Device at (/net/reactivated/Fprint/Device/\d+)", out)
        if not dev_match:
            if "found 0 devices" in out or "No devices available" in out or "No such device" in out:
                return {"installed": True, "missing": [], "available": False, "device": "", "scan_type": "", "stages": 0, "fingers": [], "error": ""}
            lines = [ln.strip() for ln in out.splitlines() if ln.strip()]
            err = lines[-1] if lines else f"fprintd-list failed with code {res.returncode}"
            return {"installed": True, "missing": [], "available": False, "device": "", "scan_type": "", "stages": 0, "fingers": [], "error": err}

        dev_path = dev_match.group(1)
        name = get_dbus_property(dev_path, "name") or "Fingerprint Reader"
        scan_type = get_dbus_property(dev_path, "scan-type") or "press"
        stages = get_dbus_property(dev_path, "num-enroll-stages") or 10

        # Parse fingers
        fingers = []
        for line in out.splitlines():
            line = line.strip()
            # Match '- #0: right-index-finger' or '#0: right-index-finger'
            fm = re.search(r"#\d+:\s*([a-zA-Z0-9_\-]+)", line)
            if fm:
                f_name = fm.group(1)
                if f_name in VALID_FINGERS:
                    fingers.append(f_name)

        return {
            "installed": True,
            "missing": [],
            "available": True,
            "device": name,
            "dev_path": dev_path,
            "scan_type": scan_type,
            "stages": stages,
            "fingers": fingers,
            "error": ""
        }
    except FileNotFoundError:
        return {"installed": False, "missing": missing_tools() or ["fprintd"], "available": False, "device": "", "scan_type": "", "stages": 0, "fingers": [], "error": ""}
    except Exception as e:
        return {"installed": True, "missing": [], "available": False, "device": "", "scan_type": "", "stages": 0, "fingers": [], "error": str(e)}

def cmd_status():
    info = get_device_info()
    pm = detect_package_manager()
    print(json.dumps({
        "installed": info.get("installed", False),
        "available": info["available"],
        "device": info["device"],
        "scan_type": info["scan_type"],
        "stages": info["stages"],
        "missing": info.get("missing", []),
        "error": info.get("error", ""),
        "package_manager": pm["id"],
        "package_manager_label": pm["label"],
        "package_name": pm["package"],
        "install_supported": bool(pm["supported"])
    }))

def cmd_list():
    info = get_device_info()
    print(json.dumps({
        "installed": info.get("installed", False),
        "available": info["available"],
        "device": info["device"],
        "error": info.get("error", ""),
        "fingers": info["fingers"]
    }))

def cmd_install(run_dir, open_terminal_script, terminal_prefix, close_prompt):
    pm = detect_package_manager()
    if not pm["supported"]:
        print(json.dumps({"type": "finished", "success": False, "error": "unsupported"}), flush=True)
        return 1
    if not os.path.isfile(open_terminal_script):
        print(json.dumps({"type": "finished", "success": False, "error": "terminal launcher is missing"}), flush=True)
        return 1

    os.makedirs(run_dir, exist_ok=True)
    log_path = os.path.join(run_dir, "fprintd-install.log")
    try:
        os.remove(log_path)
    except FileNotFoundError:
        pass

    pm_bin = find_trusted_binary(pm["command"])
    pkexec_bin = find_trusted_binary("pkexec")
    if not pm_bin or not pkexec_bin:
        print(json.dumps({"type": "finished", "success": False, "error": "package manager or pkexec was not found"}), flush=True)
        return 1
    command = [pkexec_bin, pm_bin, *pm["args"]]
    print(json.dumps({"type": "auth"}), flush=True)

    try:
        log_file = open(log_path, "w", encoding="utf-8", errors="replace")
    except Exception as e:
        print(json.dumps({"type": "finished", "success": False, "error": str(e)}), flush=True)
        return 1

    try:
        # pkexec is given only the package manager and its fixed arguments.
        # The helper itself runs as the user and only writes the log file.
        proc = subprocess.Popen(
            command,
            stdin=subprocess.DEVNULL,
            stdout=log_file,
            stderr=subprocess.STDOUT
        )
    except Exception as e:
        log_file.close()
        print(json.dumps({"type": "finished", "success": False, "error": str(e)}), flush=True)
        return 1

    bash_path = shutil.which("bash") or "/bin/bash"
    terminal_opened = False
    auth_seen = False

    def spawn_terminal():
        nonlocal terminal_opened
        if terminal_opened:
            return
        manager_pid = str(os.getpid())
        tail_script = (
            'tail -n +1 -f "$2" 2>/dev/null & tp=$!; '
            'while kill -0 "$1" 2>/dev/null; do sleep 0.2; done; '
            'sleep 0.2; kill $tp 2>/dev/null; wait $tp 2>/dev/null'
        )
        terminal_cmd = [
            "bash", open_terminal_script, terminal_prefix, close_prompt,
            bash_path, "-c", tail_script, "_", manager_pid, log_path
        ]
        try:
            subprocess.Popen(
                terminal_cmd,
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True
            )
            terminal_opened = True
            print(json.dumps({"type": "installing"}), flush=True)
        except Exception:
            terminal_opened = False

    while proc.poll() is None:
        if not auth_seen:
            # pkexec replaces itself with the package manager after polkit
            # authentication succeeds; until then its comm is still "pkexec".
            try:
                comm = open(f"/proc/{proc.pid}/comm", "r").read().strip()
            except Exception:
                comm = ""
            if comm and comm != "pkexec":
                auth_seen = True
                spawn_terminal()
        time.sleep(0.05)

    rc = proc.returncode
    try:
        log_file.flush()
        log_file.close()
    except Exception:
        pass

    if not terminal_opened and not auth_seen and rc not in (126, 127):
        try:
            content = open(log_path, "r", encoding="utf-8", errors="replace").read()
        except Exception:
            content = ""
        if content.strip() and "Error executing command as another user" not in content and "Request dismissed" not in content and "Not authorized" not in content:
            auth_seen = True
            spawn_terminal()

    if rc == 0:
        print(json.dumps({"type": "finished", "success": True}), flush=True)
        return 0
    if not terminal_opened:
        print(json.dumps({"type": "finished", "success": False, "error": "cancelled"}), flush=True)
    else:
        print(json.dumps({"type": "finished", "success": False, "error": "install_failed"}), flush=True)
    return 1

def cmd_delete(finger):
    user = get_current_user()
    try:
        if finger == "all":
            cmd = ["fprintd-delete", user]
        else:
            if finger not in VALID_FINGERS:
                print(json.dumps({"success": False, "error": f"Invalid finger '{finger}'"}))
                return 1
            cmd = ["fprintd-delete", user, "-f", finger]

        res = subprocess.run(cmd, capture_output=True, text=True, env=dict(os.environ, LC_ALL="C"))
        if res.returncode == 0:
            print(json.dumps({"success": True}))
            return 0
        raw_err = (res.stderr or res.stdout or "").strip()
        err_lines = [line.strip() for line in raw_err.splitlines() if line.strip()]
        err = ""
        for line in reversed(err_lines):
            if any(tok in line for tok in ("Error", "Failed", "PermissionDenied", "Not Authorized", "failed", "error")):
                err = line
                break
        if err == "":
            err = err_lines[-1] if err_lines else f"fprintd-delete failed with code {res.returncode}"
        print(json.dumps({"success": False, "error": err}))
        return 1
    except Exception as e:
        print(json.dumps({"success": False, "error": str(e)}))
        return 1

def cmd_enroll(finger):
    if finger not in VALID_FINGERS:
        print(json.dumps({"type": "failed", "status": "invalid_finger", "message": f"Invalid finger '{finger}'"}), flush=True)
        return 1

    user = get_current_user()
    info = get_device_info()
    if not info["available"]:
        print(json.dumps({"type": "failed", "status": "no_device", "message": "No fingerprint device found"}), flush=True)
        return 1

    total_stages = int(info.get("stages") or 10)
    current_stage = 0
    start_time = time.time()
    calibration_skipped = False
    dev_path = info.get("dev_path", "/net/reactivated/Fprint/Device/0")
    failure_status = None

    def emit(obj):
        print(json.dumps(obj), flush=True)

    def emit_failed(status, message):
        nonlocal failure_status
        if failure_status is not None:
            return
        failure_status = status
        emit({"type": "failed", "status": status, "message": message})

    emit({
        "type": "started",
        "stage": 0,
        "total": total_stages,
        "percent": 0,
        "finger": finger,
        "scan_type": info["scan_type"],
        "status": "starting",
        "message": "Starting scanner..."
    })

    proc = None

    def stop_child():
        if proc is not None and proc.poll() is None:
            try:
                os.killpg(proc.pid, signal.SIGTERM)
            except Exception:
                try:
                    proc.terminate()
                except Exception:
                    pass

    def handle_stop(signum, frame):
        stop_child()
        sys.exit(0)

    for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        try:
            signal.signal(sig, handle_stop)
        except Exception:
            pass

    # fprintd-enroll prints "Enrolling <finger> finger." only after polkit
    # authorization has succeeded and just before EnrollStart.  Some drivers
    # (Synaptics) never set the D-Bus finger-needed property during enroll, so
    # use that line as the readiness anchor and the optional property probe as
    # an earlier signal when the driver supports it.  Either way the timestamp
    # lets us suppress the driver's instant baseline calibration scan without
    # mistaking a delayed real finger press for it.
    needed_state = {"needed_at": None}
    enrolling_state = {"at": None}
    stop_probe = threading.Event()
    ready_announced = threading.Event()

    def announce_ready():
        if ready_announced.is_set():
            return
        ready_announced.set()
        emit({
            "type": "ready",
            "stage": 0,
            "total": total_stages,
            "percent": 0,
            "status": "ready",
            "message": "Place your finger on the sensor"
        })

    def probe_finger_needed():
        while not stop_probe.is_set():
            if ready_announced.is_set() and needed_state["needed_at"] is None:
                return
            value = get_dbus_property(dev_path, "finger-needed")
            if value is True:
                needed_state["needed_at"] = time.time()
                announce_ready()
                return
            stop_probe.wait(0.1)

    needed_thread = threading.Thread(target=probe_finger_needed, daemon=True)

    try:
        parent_pid = os.getpid()

        def child_setup():
            try:
                libc = ctypes.CDLL("libc.so.6", use_errno=True)
                libc.prctl(1, int(signal.SIGTERM), 0, 0, 0)
            except Exception:
                pass
            if os.getppid() != parent_pid:
                os._exit(1)

        enroll_cmd = ["fprintd-enroll", user, "-f", finger]
        # fprintd-enroll uses GLib's g_print(), which fully buffers stdout when
        # it is a pipe.  Line-buffer it through stdbuf so calibration, stage
        # progress and completion arrive while enrollment is still running.
        stdbuf_bin = shutil.which("stdbuf")
        if stdbuf_bin:
            enroll_cmd = [stdbuf_bin, "-oL", "-eL", *enroll_cmd]

        proc = subprocess.Popen(
            enroll_cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            bufsize=1,
            env=dict(os.environ, LC_ALL="C"),
            preexec_fn=child_setup,
            start_new_session=True
        )
        needed_thread.start()

        completed = False
        for raw_line in proc.stdout:
            line = raw_line.strip()
            if not line:
                continue

            if line.startswith("Enrolling ") and line.endswith(" finger."):
                enrolling_state["at"] = time.time()
                announce_ready()
            elif "Enroll result:" in line:
                result = line.split("Enroll result:", 1)[1].strip()
                if result == "enroll-stage-passed":
                    # Suppress the Synaptics driver's baseline calibration result:
                    # it arrives right after EnrollStart, before a finger is placed.
                    ready_at = needed_state["needed_at"] or enrolling_state["at"] or start_time
                    now = time.time()
                    elapsed = now - ready_at
                    if not calibration_skipped and elapsed < 0.6:
                        calibration_skipped = True
                        announce_ready()
                        continue

                    current_stage += 1
                    percent = min(100, int((current_stage / total_stages) * 100))
                    emit({
                        "type": "progress",
                        "stage": current_stage,
                        "total": total_stages,
                        "percent": percent,
                        "status": "stage_passed",
                        "message": "Stage passed. Lift finger and press it again."
                    })
                elif result == "enroll-retry-scan":
                    percent = min(100, int((current_stage / total_stages) * 100))
                    emit({
                        "type": "progress",
                        "stage": current_stage,
                        "total": total_stages,
                        "percent": percent,
                        "status": "retry_scan",
                        "message": "Finger not recognized. Try again."
                    })
                elif result == "enroll-swipe-too-short":
                    percent = min(100, int((current_stage / total_stages) * 100))
                    emit({
                        "type": "progress",
                        "stage": current_stage,
                        "total": total_stages,
                        "percent": percent,
                        "status": "swipe_too_short",
                        "message": "Swipe too short. Try again."
                    })
                elif result == "enroll-finger-not-centered":
                    percent = min(100, int((current_stage / total_stages) * 100))
                    emit({
                        "type": "progress",
                        "stage": current_stage,
                        "total": total_stages,
                        "percent": percent,
                        "status": "not_centered",
                        "message": "Center your finger on the sensor."
                    })
                elif result == "enroll-remove-and-retry":
                    percent = min(100, int((current_stage / total_stages) * 100))
                    emit({
                        "type": "progress",
                        "stage": current_stage,
                        "total": total_stages,
                        "percent": percent,
                        "status": "remove_retry",
                        "message": "Remove finger and place it again."
                    })
                elif result == "enroll-too-fast":
                    percent = min(100, int((current_stage / total_stages) * 100))
                    emit({
                        "type": "progress",
                        "stage": current_stage,
                        "total": total_stages,
                        "percent": percent,
                        "status": "too_fast",
                        "message": "Too fast. Try again slower."
                    })
                elif result == "enroll-completed":
                    completed = True
                    emit({
                        "type": "completed",
                        "stage": total_stages,
                        "total": total_stages,
                        "percent": 100,
                        "status": "completed",
                        "message": "Fingerprint enrolled successfully!"
                    })
                elif result == "enroll-failed":
                    emit_failed("failed", "Enrollment failed.")
                elif result == "enroll-duplicate":
                    emit_failed("duplicate", "Fingerprint is already enrolled.")
                elif result == "enroll-data-full":
                    emit_failed("data_full", "Fingerprint storage is full.")
                elif result == "enroll-disconnected":
                    emit_failed("disconnected", "Fingerprint reader was disconnected.")
                elif result == "enroll-unknown-error":
                    emit_failed("unknown_error", "Enrollment failed due to an unknown error.")
                else:
                    emit_failed("unknown_result", f"Enrollment failed: {result}")
            elif "PermissionDenied" in line or "Not Authorized" in line or ("failed to claim device" in line and "No such device" not in line and "No devices available" not in line):
                emit_failed("permission_denied", "Authentication was cancelled or permission was denied")
            elif "No such device" in line or "No devices available" in line:
                emit_failed("no_device", "No fingerprint device found")
            elif "Impossible to enroll:" in line:
                reason = line.split("Impossible to enroll:", 1)[1].strip()
                low = reason.lower()
                if "already" in low or "duplicate" in low or "exist" in low:
                    emit_failed("duplicate", reason)
                else:
                    emit_failed("impossible", reason)
            elif "EnrollStart failed:" in line:
                emit_failed("start_failed", line.split("EnrollStart failed:", 1)[1].strip())
            elif "Enrollment failed" in line:
                emit_failed("failed", line)

        proc.wait()
        success = completed and failure_status is None and proc.returncode == 0
        if not success and failure_status is None and not completed:
            emit_failed("failed", f"fprintd-enroll exited with code {proc.returncode}")
        emit({
            "type": "finished",
            "success": success,
            "code": proc.returncode
        })

    except Exception as e:
        emit_failed("exception", str(e))
    finally:
        stop_probe.set()
        stop_child()

def main():
    if len(sys.argv) < 2:
        print("Usage: fingerprint_manager.py [status|list|install|delete <finger|all>|enroll <finger>]")
        sys.exit(1)

    cmd = sys.argv[1]
    if cmd == "status":
        cmd_status()
    elif cmd == "list":
        cmd_list()
    elif cmd == "install":
        run_dir = sys.argv[2] if len(sys.argv) > 2 else "/tmp"
        open_terminal_script = sys.argv[3] if len(sys.argv) > 3 else ""
        terminal_prefix = sys.argv[4] if len(sys.argv) > 4 else "kitty -e"
        close_prompt = sys.argv[5] if len(sys.argv) > 5 else "Press Enter to close this window."
        sys.exit(cmd_install(run_dir, open_terminal_script, terminal_prefix, close_prompt))
    elif cmd == "delete":
        finger = sys.argv[2] if len(sys.argv) > 2 else "all"
        sys.exit(cmd_delete(finger))
    elif cmd == "enroll":
        if len(sys.argv) < 3:
            print(json.dumps({"type": "failed", "status": "missing_arg", "message": "Specify finger to enroll"}))
            sys.exit(1)
        cmd_enroll(sys.argv[2])
    else:
        print(f"Unknown command: {cmd}")
        sys.exit(1)

if __name__ == "__main__":
    main()

