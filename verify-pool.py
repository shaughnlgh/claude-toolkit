#!/usr/bin/env python3
"""Runs verify.sh suites in a bounded pool, one process group and one TMPDIR per job, and writes each job's output, seconds and exit code to files.

Usage: python3 -I verify-pool.py <dir> <jobs> <bound-seconds> <shell>
<dir>/jobs holds one line per job, key<TAB>cwd<TAB>command, in start order. <jobs> 0 means one job per performance core, else per CPU.
Per job it writes <key>.out, then <key>.secs, then <key>.rc, which holds the exit code, 128 + n for a death by signal n, or cut after the bound.
"""
import concurrent.futures
import os
import re
import shutil
import signal
import subprocess
import sys
import threading
import time

KEY_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
TERM_GRACE_S = 5
LEFTOVER_GRACE_S = 1
POLL_S = 0.05
RUNNING = {}
STOPPING = []
# Held around each launch and its registration, so a stop sees every started job.
LAUNCH = threading.Lock()


def default_jobs():
    try:
        out = subprocess.run(["sysctl", "-n", "hw.perflevel0.logicalcpu"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=2, check=True, universal_newlines=True).stdout.strip()
        if out.isdigit() and int(out) > 0:
            return int(out)
    except (OSError, subprocess.SubprocessError):
        pass
    return os.cpu_count() or 1


def usage(msg):
    sys.stderr.write("verify-pool.py: %s\nusage: python3 -I verify-pool.py <dir> <jobs> <bound-seconds> <shell>\n" % msg)
    sys.exit(2)


def write_atomic(path, text):
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        f.write(text)
    os.replace(tmp, path)


def signal_group(pid, sig):
    try:
        os.killpg(pid, sig)
    except (ProcessLookupError, PermissionError):
        pass


def read_jobs(path):
    jobs, seen = [], set()
    with open(path) as f:
        for n, line in enumerate(f, 1):
            line = line.rstrip("\n")
            if not line.strip():
                continue
            parts = line.split("\t", 2)
            if len(parts) != 3 or not KEY_RE.match(parts[0]) or parts[0] in seen or not parts[2].strip():
                usage("%s line %d is not key<TAB>cwd<TAB>command with a new key" % (path, n))
            seen.add(parts[0])
            jobs.append(tuple(parts))
    return jobs


def run_job(base, shell, bound, key, cwd, command):
    if STOPPING:
        return
    tmpdir = os.path.join(base, "t", key)
    shutil.rmtree(tmpdir, ignore_errors=True)
    os.makedirs(tmpdir)
    env = dict(os.environ, TMPDIR=tmpdir)
    start = time.monotonic()
    with open(os.path.join(base, key + ".out"), "w") as out:
        with LAUNCH:
            if STOPPING:
                return
            try:
                proc = subprocess.Popen([shell, "-c", command], cwd=cwd, stdin=subprocess.DEVNULL, stdout=out, stderr=subprocess.STDOUT, start_new_session=True, env=env)
            except OSError as e:
                out.write("verify-pool.py: could not start %s: %s\n" % (key, e))
                proc = None
            if proc is not None:
                RUNNING[key] = proc
        if proc is None:
            rc = "127"
        else:
            try:
                proc.wait(timeout=bound)
                rc = str(proc.returncode if proc.returncode >= 0 else 128 - proc.returncode)
            except subprocess.TimeoutExpired:
                signal_group(proc.pid, signal.SIGTERM)
                try:
                    proc.wait(timeout=TERM_GRACE_S)
                except subprocess.TimeoutExpired:
                    pass
                signal_group(proc.pid, signal.SIGKILL)
                proc.wait()
                rc = "cut"
            signal_group(proc.pid, signal.SIGTERM)
            deadline = time.monotonic() + LEFTOVER_GRACE_S
            while group_alive(proc.pid) and time.monotonic() < deadline:
                time.sleep(POLL_S)
            if group_alive(proc.pid):
                signal_group(proc.pid, signal.SIGKILL)
            RUNNING.pop(key, None)
    write_atomic(os.path.join(base, key + ".secs"), "%.1f\n" % (time.monotonic() - start))
    write_atomic(os.path.join(base, key + ".rc"), rc + "\n")


def group_alive(pid):
    try:
        os.killpg(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        pass
    return True


def stop(signum, frame):
    if STOPPING:
        return
    STOPPING.append(signum)
    LAUNCH.acquire()
    procs = list(RUNNING.values())
    for proc in procs:
        signal_group(proc.pid, signal.SIGTERM)
    deadline = time.monotonic() + TERM_GRACE_S
    while time.monotonic() < deadline and any(group_alive(proc.pid) for proc in procs):
        time.sleep(0.1)
    for proc in procs + list(RUNNING.values()):
        signal_group(proc.pid, signal.SIGKILL)
    os._exit(143)


def main(argv):
    if len(argv) != 5:
        usage("takes four arguments")
    base, jobs_arg, bound_arg, shell = argv[1:]
    if not jobs_arg.isdigit():
        usage("<jobs> must be a whole number, got %r" % jobs_arg)
    try:
        bound = float(bound_arg)
    except ValueError:
        bound = 0
    if not bound > 0:
        usage("<bound-seconds> must be a number above 0, got %r" % bound_arg)
    jobs = read_jobs(os.path.join(base, "jobs"))
    workers = int(jobs_arg) or default_jobs()
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    write_atomic(os.path.join(base, "jobs-used"), "%d\n" % workers)
    with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as pool:
        futures = [pool.submit(run_job, base, shell, bound, *job) for job in jobs]
        for future in futures:
            future.result()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
