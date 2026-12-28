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

def missing_tools():
    return [name for name in REQUIRED_TOOLS if shutil.which(name) is None]

def detect_package_manager():
    if os.path.exists("/etc/NIXOS"):
        return {"id": "nix", "label": "NixOS", "command": "", "args": [], "package": "fprintd", "supported": False}
    for exe, pm_id, label, package, args in PACKAGE_MANAGERS:
        if shutil.which(exe):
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
        return {"installed": False, "missing": missing, "available": False, "device": "", "scan_type": "", "stages": 0, "fingers": [], "error": "fprintd is not installed"}
    try:
        res = subprocess.run(
            ["fprintd-list", user],
            capture_output=True,
            text=True,
            timeout=4,
            env=dict(os.environ, LC_ALL="C")
        )
        out = res.stdout + res.stderr
        if not out.strip() or "found 0 devices" in out or "No devices available" in out or ("failed to claim" in out and "Device not found" in out):
            return {"installed": True, "missing": [], "available": False, "device": "", "scan_type": "", "stages": 0, "fingers": []}

        # Try to find device path
        dev_path = "/net/reactivated/Fprint/Device/0"
        m = re.search(r"Device at (/net/reactivated/Fprint/Device/\d+)", out)
        if m:
            dev_path = m.group(1)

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
            "fingers": fingers
        }
    except FileNotFoundError:
        return {"installed": False, "missing": missing_tools() or ["fprintd"], "available": False, "device": "", "scan_type": "", "stages": 0, "fingers": [], "error": "fprintd is not installed"}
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
        "fingers": info["fingers"]
    }))

def cmd_install(run_dir, open_terminal_script, terminal_prefix, close_prompt):
    pm = detect_package_manager()
    if not pm["supported"]:
        print(json.dumps({"type": "finished", "success": False, "error": "unsupported"}), flush=True)
        return 1

    scripts_dir = os.path.dirname(os.path.abspath(__file__))
    root_script = os.path.join(scripts_dir, "install_fprintd_root.sh")
    watch_script = os.path.join(scripts_dir, "install_fprintd_watch.sh")
    if not os.path.isfile(root_script) or not os.path.isfile(watch_script):
        print(json.dumps({"type": "finished", "success": False, "error": "helper scripts are missing"}), flush=True)
        return 1
    if not os.path.isfile(open_terminal_script):
        print(json.dumps({"type": "finished", "success": False, "error": "terminal launcher is missing"}), flush=True)
        return 1

    os.makedirs(run_dir, exist_ok=True)
    log_path = os.path.join(run_dir, "fprintd-install.log")
    started_path = os.path.join(run_dir, "fprintd-install.started")
    done_path = os.path.join(run_dir, "fprintd-install.done")
    for path in (log_path, started_path, done_path):
        try:
            os.remove(path)
        except FileNotFoundError:
            pass

    bash_path = shutil.which("bash") or "/bin/bash"
    command = ["pkexec", bash_path, root_script, log_path, started_path, done_path, pm["command"], *pm["args"]]

    print(json.dumps({"type": "auth"}), flush=True)
    try:
        proc = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except Exception as e:
        print(json.dumps({"type": "finished", "success": False, "error": str(e)}), flush=True)
        return 1

    terminal_opened = False
    while proc.poll() is None:
        if not terminal_opened and os.path.exists(started_path):
            terminal_cmd = ["bash", open_terminal_script, terminal_prefix, close_prompt, bash_path, watch_script, log_path, done_path]
            try:
                subprocess.Popen(terminal_cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
            except Exception:
                pass
            terminal_opened = True
            print(json.dumps({"type": "installing"}), flush=True)
        time.sleep(0.1)

    rc = proc.returncode
    if not terminal_opened and os.path.exists(started_path):
        terminal_cmd = ["bash", open_terminal_script, terminal_prefix, close_prompt, bash_path, watch_script, log_path, done_path]
        try:
            subprocess.Popen(terminal_cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        except Exception:
            pass
        terminal_opened = True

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
                return
            cmd = ["fprintd-delete", user, "-f", finger]

        res = subprocess.run(cmd, capture_output=True, text=True, timeout=10, env=dict(os.environ, LC_ALL="C"))
        if res.returncode == 0:
            print(json.dumps({"success": True}))
        else:
            err = (res.stderr or res.stdout).strip()
            print(json.dumps({"success": False, "error": err}))
    except Exception as e:
        print(json.dumps({"success": False, "error": str(e)}))

def cmd_enroll(finger):
    if finger not in VALID_FINGERS:
        print(json.dumps({"type": "failed", "status": "invalid_finger", "message": f"Invalid finger '{finger}'"}), flush=True)
        return

    user = get_current_user()
    info = get_device_info()
    if not info["available"]:
        print(json.dumps({"type": "failed", "status": "no_device", "message": "No fingerprint device found"}), flush=True)
        return

    total_stages = int(info.get("stages") or 10)
    current_stage = 0
    start_time = time.time()
    calibration_skipped = False
    dev_path = info.get("dev_path", "/net/reactivated/Fprint/Device/0")

    print(json.dumps({
        "type": "started",
        "stage": 0,
        "total": total_stages,
        "percent": 0,
        "finger": finger,
        "scan_type": info["scan_type"],
        "status": "ready",
        "message": "Place your finger on the sensor"
    }), flush=True)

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

    # fprintd reports the device as waiting for a finger only after polkit
    # authorization has succeeded.  Use that moment to distinguish the driver's
    # instant calibration scan from a real finger press, even when the polkit
    # password dialog delayed enrollment by several seconds.
    needed_state = {"needed_at": None, "supported": False}
    stop_probe = threading.Event()

    def probe_finger_needed():
        while not stop_probe.is_set():
            value = get_dbus_property(dev_path, "finger-needed")
            if value is not None:
                needed_state["supported"] = True
            if value is True:
                needed_state["needed_at"] = time.time()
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

        proc = subprocess.Popen(
            ["fprintd-enroll", user, "-f", finger],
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
        failure_status = None
        for raw_line in proc.stdout:
            line = raw_line.strip()
            if not line:
                continue

            if ("failed to claim device" in line or "PermissionDenied" in line or "Not Authorized" in line) and "No such device" not in line and "No devices available" not in line and failure_status is None:
                failure_status = "permission_denied"
                print(json.dumps({
                    "type": "failed",
                    "status": "permission_denied",
                    "message": "Authentication was cancelled or permission was denied"
                }), flush=True)
            elif "No such device" in line or "No devices available" in line:
                if failure_status is None:
                    failure_status = "no_device"
                    print(json.dumps({
                        "type": "failed",
                        "status": "no_device",
                        "message": "No fingerprint device found"
                    }), flush=True)
            elif "enroll-stage-passed" in line:
                # Suppress the Synaptics driver's baseline calibration result:
                # it arrives right after the device starts waiting for a finger,
                # often before the 50ms property probe has observed finger-needed.
                ready_at = needed_state["needed_at"]
                now = time.time()
                if ready_at is not None:
                    elapsed = now - ready_at
                elif needed_state["supported"]:
                    elapsed = 0.0
                else:
                    elapsed = now - start_time
                if not calibration_skipped and elapsed < 0.6:
                    calibration_skipped = True
                    print(json.dumps({
                        "type": "ready",
                        "stage": 0,
                        "total": total_stages,
                        "percent": 0,
                        "status": "ready",
                        "message": "Place your finger on the sensor"
                    }), flush=True)
                    continue

                current_stage += 1
                percent = min(100, int((current_stage / total_stages) * 100))
                print(json.dumps({
                    "type": "progress",
                    "stage": current_stage,
                    "total": total_stages,
                    "percent": percent,
                    "status": "stage_passed",
                    "message": "Stage passed. Lift finger and press again."
                }), flush=True)
            elif "enroll-retry-scan" in line:
                percent = min(100, int((current_stage / total_stages) * 100))
                print(json.dumps({
                    "type": "progress",
                    "stage": current_stage,
                    "total": total_stages,
                    "percent": percent,
                    "status": "retry_scan",
                    "message": "Finger not recognized. Try again."
                }), flush=True)
            elif "enroll-swipe-too-short" in line:
                percent = min(100, int((current_stage / total_stages) * 100))
                print(json.dumps({
                    "type": "progress",
                    "stage": current_stage,
                    "total": total_stages,
                    "percent": percent,
                    "status": "swipe_too_short",
                    "message": "Swipe too short. Try again."
                }), flush=True)
            elif "enroll-finger-not-centered" in line:
                percent = min(100, int((current_stage / total_stages) * 100))
                print(json.dumps({
                    "type": "progress",
                    "stage": current_stage,
                    "total": total_stages,
                    "percent": percent,
                    "status": "not_centered",
                    "message": "Center your finger on the sensor."
                }), flush=True)
            elif "enroll-remove-and-retry" in line:
                percent = min(100, int((current_stage / total_stages) * 100))
                print(json.dumps({
                    "type": "progress",
                    "stage": current_stage,
                    "total": total_stages,
                    "percent": percent,
                    "status": "remove_retry",
                    "message": "Remove finger and place it again."
                }), flush=True)
            elif "enroll-completed" in line:
                completed = True
                print(json.dumps({
                    "type": "completed",
                    "stage": total_stages,
                    "total": total_stages,
                    "percent": 100,
                    "status": "completed",
                    "message": "Fingerprint enrolled successfully!"
                }), flush=True)
            elif "enroll-failed" in line or "Enrollment failed" in line:
                print(json.dumps({
                    "type": "failed",
                    "stage": current_stage,
                    "total": total_stages,
                    "percent": min(100, int((current_stage / total_stages) * 100)),
                    "status": "failed",
                    "message": "Enrollment failed."
                }), flush=True)
            elif "enroll-disconnected" in line:
                print(json.dumps({
                    "type": "failed",
                    "status": "disconnected",
                    "message": "Fingerprint reader disconnected."
                }), flush=True)

        proc.wait()
        success = completed and failure_status is None and proc.returncode == 0
        print(json.dumps({
            "type": "finished",
            "success": success,
            "code": proc.returncode
        }), flush=True)

    except Exception as e:
        print(json.dumps({
            "type": "failed",
            "status": "exception",
            "message": str(e)
        }), flush=True)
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
        cmd_delete(finger)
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

