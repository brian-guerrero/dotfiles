#!/usr/bin/env python3
"""Find AI client sessions and jump to them.

  sessions.py clients             which supported clients are installed
  sessions.py list <client>...    their sessions, running ones first
  sessions.py jump <client> <id>  focus a running session, or resume it

Reads the clients' own session files and never writes to them. Prints JSON.
"""
import glob
import json
import os
import re
import shutil
import sqlite3
import subprocess
import sys
import time

HOME = os.path.expanduser("~")
LIMIT = 60           # sessions per client
CHUNK = 256 * 1024   # read from each end of a transcript, which can be huge
CLIENTS = {"claude": "Claude Code", "codex": "Codex", "opencode": "OpenCode", "pi": "Pi"}
RESUME = {
    "claude": ["claude", "--resume"],
    "codex": ["codex", "resume"],
    "opencode": ["opencode", "--session"],
    "pi": ["pi", "--session"],
}


# --- helpers ---------------------------------------------------------------

def clean(value, limit=160):
    """One bounded line of printable text."""
    text = value if isinstance(value, str) else ""
    text = "".join(c if c.isprintable() else " " for c in text[:limit * 8])
    return " ".join(text.split())[:limit]


def valid_id(value):
    # Never starts with a dash, so it can't be read as an option.
    return isinstance(value, str) and re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}", value) is not None


def which(name):
    return shutil.which(name) or shutil.which(name, path=os.path.join(HOME, ".local/bin"))


def run(*argv):
    try:
        done = subprocess.run(argv, capture_output=True, text=True, timeout=5)
        return done.stdout if done.returncode == 0 else None
    except (OSError, subprocess.SubprocessError, UnicodeError):
        return None


def run_json(*argv):
    try:
        return json.loads(run(*argv) or "null")
    except ValueError:
        return None


def client_home(client):
    """The config home of the active account."""
    default = os.path.join(HOME, "." + client)
    if which("omarchy-agent-account-home"):
        return (run("omarchy-agent-account-home", client) or "").strip() or default
    return default


def newest(paths):
    found = []
    for path in paths:
        try:
            found.append((os.path.getmtime(path), path))
        except OSError:
            pass
    return sorted(found, reverse=True)


def records(path):
    """JSON lines from the start of a file, then those from its end."""
    with open(path, "rb") as file:
        head = file.read(CHUNK)
        size = os.fstat(file.fileno()).st_size
        lines = head.split(b"\n")
        if size > CHUNK:
            lines.pop()  # cut off mid-line
            start = max(CHUNK, size - CHUNK)
            file.seek(start)
            tail = file.read(CHUNK).split(b"\n")
            lines += tail[1:]
    for line in lines:
        try:
            record = json.loads(line)
        except ValueError:
            continue
        if isinstance(record, dict):
            yield record


def message_text(content):
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        for part in content:
            if isinstance(part, dict) and part.get("type") == "text":
                return part.get("text") or ""
    return ""


def session(client, sid, title, cwd, updated):
    return {"client": client, "id": sid, "title": clean(title), "cwd": cwd if isinstance(cwd, str) else "",
            "updated": int(updated), "live": False, "status": "", "pid": 0}


# --- processes -------------------------------------------------------------

def proc_stat(pid):
    """(parent pid, tty, start in clock ticks), or None."""
    try:
        with open(f"/proc/{pid}/stat") as file:
            fields = file.read().rsplit(")", 1)[1].split()
        return int(fields[1]), int(fields[4]), int(fields[19])
    except (OSError, IndexError, ValueError):
        return None


def ancestors(pid):
    chain = []
    while pid > 1 and pid not in chain:
        chain.append(pid)
        stat = proc_stat(pid)
        if not stat:
            break
        pid = stat[0]
    return chain


def comm(pid):
    try:
        with open(f"/proc/{pid}/comm") as file:
            return file.read().strip()
    except OSError:
        return ""


def client_processes(client):
    """Interactive processes of a client: the ones on a terminal."""
    with open("/proc/stat") as file:
        boot = next(int(line.split()[1]) for line in file if line.startswith("btime"))
    ticks = os.sysconf("SC_CLK_TCK")
    found = {}
    for entry in os.listdir("/proc"):
        if not entry.isdigit():
            continue
        pid = int(entry)
        try:
            with open(f"/proc/{pid}/cmdline", "rb") as file:
                args = file.read().decode(errors="replace").split("\0")
            names = {os.path.basename(arg).lstrip(".") for arg in args[:2]}
            if client not in names:
                continue
            stat = proc_stat(pid)
            if not stat or stat[1] == 0:
                continue
            found[pid] = {"pid": pid, "ppid": stat[0], "args": args, "cwd": os.readlink(f"/proc/{pid}/cwd"),
                          "started": (boot + stat[2] / ticks) * 1000}
        except OSError:
            continue
    # A launcher script and the program it starts are one client.
    parents = {process["ppid"] for process in found.values()}
    return [process for pid, process in found.items() if pid not in parents]


def mark_running(client, sessions):
    """Clients other than Claude don't say which process has which session, so
    go by the id on the command line, else the session last touched in the
    process's folder since it started, when only one process is there."""
    processes = client_processes(client)
    by_id = {item["id"]: item for item in sessions}
    unnamed = []
    for process in processes:
        named = next((by_id[arg] for arg in process["args"] if arg in by_id), None)
        if named:
            named.update(live=True, pid=process["pid"])
        else:
            unnamed.append(process)
    for process in unnamed:
        if sum(other["cwd"] == process["cwd"] for other in unnamed) > 1:
            continue
        recent = [item for item in sessions if not item["live"] and item["cwd"] == process["cwd"]
                  and item["updated"] >= process["started"]]
        if recent:
            max(recent, key=lambda item: item["updated"]).update(live=True, pid=process["pid"])


# --- clients ---------------------------------------------------------------

def claude_running(home):
    running = {}
    for path in glob.glob(os.path.join(home, "sessions", "*.json")):
        try:
            with open(path) as file:
                entry = json.load(file)
            pid = int(entry["pid"])
            sid = entry["sessionId"]
        except (OSError, ValueError, KeyError, TypeError):
            continue
        stat = proc_stat(pid)
        # The start time tells the session's process from a later one that
        # was given the same pid.
        if stat and valid_id(sid) and entry.get("procStart") in (None, str(stat[2])) \
                and entry.get("kind", "interactive") == "interactive":
            running[sid] = entry
    return running


def claude_sessions():
    home = client_home("claude")
    running = claude_running(home)
    found = {}
    for mtime, path in newest(glob.glob(os.path.join(home, "projects", "*", "*.jsonl"))):
        if len(found) >= LIMIT:
            break
        sid = os.path.basename(path)[:-6]
        if not valid_id(sid) or sid in found:
            continue
        named = generated = prompt = cwd = ""
        try:
            for record in records(path):
                kind = record.get("type")
                cwd = cwd or record.get("cwd") or ""
                if kind == "custom-title":
                    named = record.get("customTitle") or named
                elif kind == "ai-title":
                    generated = record.get("aiTitle") or generated
                elif kind == "user" and not prompt and not record.get("isMeta"):
                    message = record.get("message")
                    text = message_text(message.get("content")) if isinstance(message, dict) else ""
                    # Tagged text is Claude Code's own: command echoes, reminders.
                    if not text.lstrip().startswith("<"):
                        prompt = text
        except OSError:
            continue
        if named or generated or prompt or sid in running:
            found[sid] = session("claude", sid, named or generated or prompt, cwd, mtime * 1000)
    for sid, entry in running.items():
        item = found.get(sid)
        if not item:
            item = found[sid] = session("claude", sid, entry.get("name"), entry.get("cwd"),
                                        entry.get("startedAt") or time.time() * 1000)
        item.update(live=True, pid=int(entry["pid"]), status=clean(entry.get("status"), 20))
        item["title"] = item["title"] or clean(entry.get("name"))
    return list(found.values())


def codex_sessions():
    home = client_home("codex")
    names = {}
    try:
        for record in records(os.path.join(home, "session_index.jsonl")):
            names[record.get("id")] = record.get("thread_name")
    except OSError:
        pass
    found = {}
    for mtime, path in newest(glob.glob(os.path.join(home, "sessions", "*", "*", "*", "rollout-*.jsonl"))):
        if len(found) >= LIMIT:
            break
        sid = cwd = prompt = ""
        try:
            for record in records(path):
                payload = record.get("payload")
                if not isinstance(payload, dict):
                    continue
                if record.get("type") == "session_meta" and not sid:
                    if isinstance(payload.get("source"), dict):
                        break  # a subagent's
                    sid, cwd = payload.get("id"), payload.get("cwd")
                elif payload.get("type") == "user_message":
                    prompt = payload.get("message") or ""
                    break
        except OSError:
            continue
        if valid_id(sid) and sid not in found:
            found[sid] = session("codex", sid, names.get(sid) or prompt, cwd, mtime * 1000)
    sessions = list(found.values())
    mark_running("codex", sessions)
    return sessions


def opencode_sessions():
    data = os.environ.get("XDG_DATA_HOME") or os.path.join(HOME, ".local/share")
    path = os.path.join(data, "opencode", "opencode.db")
    if not os.path.exists(path):
        return []
    database = sqlite3.connect(f"file:{path}?mode=ro", uri=True, timeout=2)
    try:
        tables = {row[0] for row in database.execute("select name from sqlite_master where type = 'table'")}
        table = next((name for name in ("session_v2", "session") if name in tables), None)
        if not table:
            return []
        rows = database.execute(
            f"select id, title, directory, time_updated from {table} "
            "where parent_id is null and time_archived is null order by time_updated desc limit ?", (LIMIT,))
        sessions = [session("opencode", *row) for row in rows if valid_id(row[0])]
    finally:
        database.close()
    mark_running("opencode", sessions)
    return sessions


def pi_sessions():
    root = os.environ.get("PI_CODING_AGENT_SESSION_DIR") or os.path.join(HOME, ".pi/agent/sessions")
    paths = glob.glob(os.path.join(root, "*", "*.jsonl")) + glob.glob(os.path.join(root, "*.jsonl"))
    found = {}
    for mtime, path in newest(paths):
        if len(found) >= LIMIT:
            break
        sid = cwd = name = prompt = ""
        try:
            for record in records(path):
                kind = record.get("type")
                if kind == "session" and not sid:
                    sid, cwd = record.get("id"), record.get("cwd")
                elif kind == "session_info":
                    name = record.get("name") or ""
                elif kind == "message" and not prompt:
                    message = record.get("message")
                    if isinstance(message, dict) and message.get("role") == "user":
                        prompt = message_text(message.get("content"))
        except OSError:
            continue
        if valid_id(sid) and sid not in found:
            found[sid] = session("pi", sid, name or prompt, cwd, mtime * 1000)
    sessions = list(found.values())
    mark_running("pi", sessions)
    return sessions


READERS = {"claude": claude_sessions, "codex": codex_sessions, "opencode": opencode_sessions, "pi": pi_sessions}


# --- jumping ---------------------------------------------------------------

def launch(argv, cwd=None):
    env = {key: value for key, value in os.environ.items() if key != "MALLOC_CONF"}
    # A login shell for the PATH; the arguments stay positional, never parsed.
    subprocess.Popen(["bash", "-lc", 'exec "$@"', "bash", *argv], cwd=cwd or HOME, env=env, start_new_session=True,
                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def terminal(argv, cwd=None):
    launch(["omarchy-launch-tui", "--app-id=org.omarchy.agent", *argv], cwd)


def focus_window(chain, title):
    """Focus the window of the nearest process in the chain that has one."""
    windows = run_json("hyprctl", "clients", "-j") or []
    for pid in chain:
        mine = [window for window in windows if window.get("pid") == pid]
        if not mine:
            continue
        # One process can have every window of a terminal; the title tells.
        mine.sort(key=lambda window: not (title and title in window.get("title", "")))
        address = mine[0].get("address", "")
        if re.fullmatch(r"0x[0-9a-f]+", address):
            return run("hyprctl", "dispatch", f'hl.dsp.focus({{ window = "address:{address}" }})') is not None
    return False


def focus_tmux(chain):
    panes = run("tmux", "list-panes", "-a", "-F", "#{pane_pid} #{pane_id} #{session_id}") or ""
    for line in panes.splitlines():
        pid, pane, group = line.split(" ", 2)
        if int(pid) not in chain:
            continue
        run("tmux", "select-window", "-t", pane)
        run("tmux", "select-pane", "-t", pane)
        attached = (run("tmux", "list-clients", "-t", group, "-F", "#{client_pid}") or "").split()
        if not any(focus_window(ancestors(int(client)), "") for client in attached):
            terminal(["tmux", "attach-session", "-t", group])
        return True
    return False


def focus_herdr(chain):
    listed = run_json("herdr", "pane", "list") or {}
    for pane in listed.get("result", {}).get("panes", []):
        info = run_json("herdr", "pane", "process-info", "--pane", pane["pane_id"]) or {}
        if info.get("result", {}).get("process_info", {}).get("shell_pid") not in chain:
            continue
        if run("herdr", "agent", "focus", pane["pane_id"]) is None:
            run("herdr", "tab", "focus", pane["tab_id"])
        launch(["omarchy-launch-terminal-herdr"])
        return True
    return False


def attach_core(chain):
    """A terminal kept alive by herdr-core, whether or not a window shows it."""
    core = which("hc")
    listed = run_json(core, "ls", "--json") if core else None
    for item in (listed or {}).get("terminals", []):
        address = item.get("address")
        if valid_id(address) and (run_json(core, "get", address, "--json") or {}).get("pid") in chain:
            terminal([core, "attach", address])
            return True
    return False


def focus_running(item):
    chain = ancestors(item["pid"])
    for index, pid in enumerate(chain):
        name = comm(pid)
        inside = chain[:index]
        if name.startswith("tmux"):
            return focus_tmux(inside)
        if name == "herdr-core":
            return attach_core(inside)
        if name == "herdr":
            return focus_herdr(inside)
    return focus_window(chain, item["title"])


def jump(client, sid):
    item = next((item for item in READERS[client]() if item["id"] == sid), None)
    if not item:
        return "gone"
    # Never resume a running session: two processes would write to it.
    if item["live"]:
        return "ok" if focus_running(item) else "hidden"
    if not os.path.isdir(item["cwd"]):
        return "nodir"
    terminal(RESUME[client] + [sid], item["cwd"])
    return "ok"


# --- entry -----------------------------------------------------------------

def list_sessions(clients):
    sessions, failed = [], []
    for client in clients:
        try:
            sessions += READERS[client]()
        except (OSError, sqlite3.Error, ValueError, TypeError) as error:
            print(f"{client}: {error}", file=sys.stderr)
            failed.append(client)
    sessions.sort(key=lambda item: (not item["live"], -item["updated"]))
    for item in sessions:
        item["name"] = CLIENTS[item["client"]]
        path = item["cwd"]
        item["folder"] = clean("~" + path[len(HOME):] if path == HOME or path.startswith(HOME + "/") else path)
    return {"sessions": sessions, "failed": failed}


def main(args):
    command, rest = (args[0] if args else ""), args[1:]
    if command == "clients" and not rest:
        result = [{"id": key, "name": name, "installed": which(key) is not None} for key, name in CLIENTS.items()]
    elif command == "list" and all(client in CLIENTS for client in rest):
        result = list_sessions(dict.fromkeys(rest))
    elif command == "jump" and len(rest) == 2 and rest[0] in CLIENTS and valid_id(rest[1]):
        result = {"result": jump(*rest)}
    else:
        print(__doc__, file=sys.stderr)
        return 2
    print(json.dumps(result))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
