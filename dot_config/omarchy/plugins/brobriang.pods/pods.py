#!/usr/bin/env python3
"""Lists Podman pods and containers with the files that define them, and acts on them.

  pods.py list
  pods.py act <start|stop|restart|remove> <pod|container> <id> <unit> <file>

Containers made from a Quadlet file belong to a systemd unit and are removed
when it stops, so they are listed from their units too, and driven through them.
Names and labels come from images and other tools: they are cleaned, bounded and
never passed through a shell.
"""
import json
import os
import re
import subprocess
import sys
from pathlib import Path

# How a process told to stop exits: by SIGINT, SIGKILL or SIGTERM.
STOP_CODES = (130, 137, 143)
QUADLETS = Path.home() / ".config/containers/systemd"
QUADLET_TOOL = "/usr/lib/podman/quadlet"
KINDS = {".container": "container", ".pod": "pod", ".kube": "pod"}
UNIT = re.compile(r"[A-Za-z0-9_.:\\@][A-Za-z0-9_.:\\@-]{0,200}\.service")
CONTAINER_ID = re.compile(r"[0-9a-f]{12,64}")
COMPOSE_LABELS = ("com.docker.compose.project.config_files", "io.podman.compose.project.config_files")
ON = {"running", "unhealthy", "starting", "restarting", "degraded"}
REMOVABLE = {"stopped", "failed", "unloaded"}
MAX_ROWS = 200


def run(*command, timeout=15):
    return subprocess.run(command, capture_output=True, text=True, errors="replace",
                          stdin=subprocess.DEVNULL, timeout=timeout)


def clean(value, limit=120):
    text = "".join(char if char.isprintable() else " " for char in str(value or ""))
    return " ".join(text.split())[:limit]


# --- reading -----------------------------------------------------------------

def podman_json(*arguments):
    result = run("podman", *arguments, "--format", "json")
    if result.returncode != 0:
        raise RuntimeError(result.stderr)
    return json.loads(result.stdout or "[]") or []


def parse_units(text):
    units = {}
    for block in text.split("\n\n"):
        fields = dict(line.split("=", 1) for line in block.splitlines() if "=" in line)
        if fields.get("Id"):
            units[fields["Id"]] = fields
    return units


def show_units(names):
    names = [name for name in names if UNIT.fullmatch(name)]
    if not names:
        return {}
    return parse_units(run("systemctl", "--user", "show", "-p",
                           "Id,LoadState,ActiveState,Result,ExecMainStatus,SourcePath,FragmentPath", "--", *names).stdout)


def generated_units():
    listed = run("systemctl", "--user", "list-unit-files", "--type=service",
                 "--state=generated", "--no-legend", "--plain").stdout
    return [line.split()[0] for line in listed.splitlines() if line.strip() and "@" not in line.split()[0]]


def quadlet_files():
    if not QUADLETS.is_dir():
        return []
    return sorted(str(path) for path in QUADLETS.rglob("*") if path.suffix in KINDS and path.is_file())


def quadlet_pod(path):
    """The .pod file a .container file joins, if any."""
    try:
        with open(path, errors="replace") as file:
            found = re.findall(r"^\s*Pod\s*=\s*(\S+\.pod)\s*$", file.read(65536), re.M)
        return found[-1] if found else ""
    except OSError:
        return ""


def default_unit(path):
    path = Path(path)
    return path.stem + ("-pod" if path.suffix == ".pod" else "") + ".service"


# --- shaping -----------------------------------------------------------------

def container_state(container):
    state = str(container.get("State", "")).lower()
    status = str(container.get("Status", ""))
    if state == "running":
        if "(unhealthy)" in status:
            return "unhealthy"
        return "starting" if "(starting)" in status else "running"
    if state in ("paused", "stopping", "restarting"):
        return state
    if state == "exited" and container.get("ExitCode", 0) not in (0, *STOP_CODES):
        return "failed"
    return "stopped"


def pod_state(status):
    status = str(status or "").lower()
    if status in ("running", "degraded", "paused"):
        return status
    return "failed" if status in ("dead", "error") else "stopped"


def unit_state(unit):
    if unit.get("Result") == "exit-code" and unit.get("ExecMainStatus") in map(str, STOP_CODES) \
            and unit.get("ActiveState") == "failed":
        return "stopped"
    return {"active": "running", "reloading": "running", "activating": "starting",
            "deactivating": "stopping", "failed": "failed"}.get(unit.get("ActiveState"), "stopped")


def ports_text(ports):
    seen = []
    for port in ports or []:
        try:
            host, inside, count = int(port["host_port"]), int(port["container_port"]), int(port.get("range") or 1)
        except (KeyError, TypeError, ValueError):
            continue
        text = f"{host}→{inside}" if count == 1 else f"{host}-{host + count - 1}→{inside}"
        if text not in seen:
            seen.append(text)
    return ", ".join(seen[:4])


def compose_file(labels):
    """An image can set labels too, so only a YAML file that exists counts."""
    for label in COMPOSE_LABELS:
        path = str(labels.get(label) or "").split(",")[0]
        if path.startswith("/") and path.endswith((".yml", ".yaml")) and os.path.isfile(path):
            return path
    return ""


def short_image(image):
    name = str(image or "").split("@")[0].rsplit("/", 1)[-1]
    return clean(name, 60)


def build(containers, pods, units, files, pod_of=quadlet_pod):
    """One flat list: each pod followed by its containers, then the rest."""
    by_default = {default_unit(path): path for path in files}
    sources = {}
    for name, unit in units.items():
        source, fragment = unit.get("SourcePath", ""), unit.get("FragmentPath", "")
        if Path(source).suffix in KINDS:
            sources[name] = source
        elif name in by_default:
            # Its file no longer converts, so systemd lost track of the source.
            sources[name] = by_default[name]
        elif re.match(r"(container|pod)-", name) and fragment.startswith("/") and not fragment.startswith("/run/"):
            sources[name] = fragment  # made by the older `podman generate systemd`

    def unit_for(labels):
        name = str((labels or {}).get("PODMAN_SYSTEMD_UNIT") or "")
        return name if name in sources else ""

    def row(kind, name, state, unit="", identifier="", file="", detail="", ports="", child=False):
        manager = unit_state(units[unit]) if unit in units else ""
        if manager in ("starting", "stopping"):
            state = manager
        name = clean(name) or identifier[:12]
        return {"key": unit or f"{kind}:{name}", "kind": kind, "name": name, "state": state,
                "on": state in ON, "removable": state in REMOVABLE, "id": identifier, "unit": unit, "file": file or sources.get(unit, ""),
                "detail": detail, "ports": ports, "child": child}

    used = set()
    groups = []
    by_pod = {}
    infra = {}
    for container in containers:
        if container.get("IsInfra"):
            infra[container.get("Pod")] = container
        else:
            by_pod.setdefault(container.get("Pod") or "", []).append(container)

    def container_row(container, child):
        labels = container.get("Labels") or {}
        unit = unit_for(labels)
        if sources.get(unit, "").endswith(".kube"):
            unit = ""  # that unit is the whole pod's
        used.add(unit)
        names = container.get("Names") or [""]
        return row("container", names[0], container_state(container), unit, container.get("Id", ""),
                   compose_file(labels), short_image(container.get("Image")),
                   "" if child else ports_text(container.get("Ports")), child)

    for pod in sorted(pods, key=lambda pod: str(pod.get("Name", "")).lower()):
        members = by_pod.pop(pod.get("Id"), [])
        unit = unit_for(pod.get("Labels"))
        if not unit:
            kube = {unit_for(member.get("Labels")) for member in members}
            unit = next((name for name in kube if sources.get(name, "").endswith(".kube")), "")
        used.add(unit)
        labels = members[0].get("Labels") or {} if members else {}
        head = row("pod", pod.get("Name"), pod_state(pod.get("Status")), unit, pod.get("Id", ""),
                   compose_file(labels), "", ports_text((infra.get(pod.get("Id")) or {}).get("Ports")))
        children = [container_row(member, True) for member in members]
        if head["state"] == "running" and any(child["state"] == "unhealthy" for child in children):
            head["state"] = "unhealthy"
        groups.append((head, children))

    for members in by_pod.values():
        groups += [(container_row(member, False), []) for member in members]

    # Quadlets with nothing running, and files systemd has not taken up.
    idle = []
    for name, source in sources.items():
        if name not in used and Path(source).suffix in KINDS and units[name].get("LoadState") == "loaded":
            idle.append((source, name, unit_state(units[name])))
    known = {os.path.realpath(source) for source in sources.values()}
    idle += [(path, "", "unloaded") for path in files if os.path.realpath(path) not in known]
    # Pods first, so a container that joins one can find it.
    for source, name, state in sorted(idle, key=lambda item: (KINDS[Path(item[0]).suffix] != "pod", item[0])):
        kind = KINDS[Path(source).suffix]
        entry = row(kind, Path(source).stem, state, name, file=source)
        if not name:
            entry["key"] = "file:" + source
        pod_file = pod_of(source) if source.endswith(".container") else ""
        parent = next((group for group in groups if pod_file and Path(group[0]["file"]).name == pod_file), None)
        if parent:
            entry["child"] = True
            parent[1].append(entry)
        else:
            groups.append((entry, []))

    groups.sort(key=lambda group: (group[0]["kind"] != "pod", group[0]["name"].lower()))
    return [entry for head, children in groups
            for entry in [head] + sorted(children, key=lambda child: child["name"].lower())][:MAX_ROWS]


def list_rows():
    containers = podman_json("ps", "-a")
    pods = podman_json("pod", "ps")
    labelled = {str((item.get("Labels") or {}).get("PODMAN_SYSTEMD_UNIT") or "") for item in containers + pods}
    units = show_units(sorted(labelled | set(generated_units())))
    return build(containers, pods, units, quadlet_files())


# --- acting ------------------------------------------------------------------

def quadlet_error(file):
    """Why Quadlet turned a file down, in its own words."""
    if not os.path.exists(QUADLET_TOOL):
        return ""
    name = f'"{Path(file).name}": '
    for line in run(QUADLET_TOOL, "--user", "--dryrun").stderr.splitlines():
        if name in line:
            return line.split(name, 1)[1]
    return ""


def plan(verb, kind, identifier, unit_active, unit, paused=False):
    """The command for an action. A unit keeps its container, unless the
    container was started behind its back."""
    if unit and (verb != "stop" or unit_active):
        return ["systemctl", "--user", verb, "--", unit]
    if not CONTAINER_ID.fullmatch(identifier):
        return None
    if verb == "start" and paused:
        verb = "unpause"
    return ["podman"] + (["pod"] if kind == "pod" else []) + [verb, identifier]


def joined_files(file, files, pod_of=quadlet_pod):
    """A Quadlet file and, for a .pod, the containers that cannot run without it."""
    if not file.endswith(".pod"):
        return [file]
    return [file] + [path for path in files if path.endswith(".container") and pod_of(path) == Path(file).name]


def remove(kind, identifier, unit, file):
    """Removes something stopped. Never forced, so Podman turns down whatever
    is still running. Quadlet files go to the trash; volumes are left alone."""
    doomed = []
    if Path(file).suffix in KINDS:
        if QUADLETS.resolve() not in Path(file).parent.resolve().joinpath("x").parents:
            return f"its file is outside {QUADLETS}"
        doomed = joined_files(file, quadlet_files())
        wanted = {os.path.realpath(path) for path in doomed}
        names = set(generated_units()) | {default_unit(path) for path in doomed} | ({unit} if unit else set())
        ours = {name: fields for name, fields in show_units(sorted(names)).items()
                if name == unit or name in map(default_unit, doomed)
                or os.path.realpath(fields.get("SourcePath") or "/") in wanted}
        for name, fields in ours.items():
            if fields.get("ActiveState") not in ("inactive", "failed"):
                return f"{name} is still running"
    elif unit:
        return f"it belongs to the systemd unit {unit}"
    if CONTAINER_ID.fullmatch(identifier):
        # `podman pod rm` removes what it can before it trips on a running container.
        if kind == "pod" and any(container.get("Pod") == identifier and container_state(container) not in REMOVABLE
                                 for container in podman_json("ps", "-a")):
            return "some of its containers are still running"
        result = run("podman", *(["pod"] if kind == "pod" else []), "rm", identifier, timeout=120)
        if result.returncode != 0:
            return result.stderr.strip() or f"exit code {result.returncode}"
    elif not doomed:
        return "nothing to remove"
    if doomed:
        result = run("gio", "trash", "--", *doomed)
        run("systemctl", "--user", "daemon-reload", timeout=60)
        failed = [name for name, fields in ours.items() if fields.get("ActiveState") == "failed"]
        if failed:
            run("systemctl", "--user", "reset-failed", "--", *failed)
        if result.returncode != 0:
            return result.stderr.strip() or "its file could not be moved to the trash"
    return None


def act(verb, kind, identifier, unit, file):
    if verb == "remove":
        return remove(kind, identifier, unit, file)
    quadlet = Path(file).suffix in KINDS
    if quadlet and verb != "stop":
        # Take up edits to the file first.
        run("systemctl", "--user", "daemon-reload", timeout=60)
        units = show_units([unit] if unit else generated_units())
        wanted = os.path.realpath(file)
        unit = next((name for name, fields in units.items() if fields.get("LoadState") == "loaded"
                     and os.path.realpath(fields.get("SourcePath") or "/") == wanted), "")
        if not unit:
            return quadlet_error(file) or "systemd did not load the file"
    active = bool(unit) and show_units([unit]).get(unit, {}).get("ActiveState") in ("active", "activating", "reloading")
    paused = False
    if verb == "start" and not unit and CONTAINER_ID.fullmatch(identifier):
        inspect = ["pod", "inspect"] if kind == "pod" else ["container", "inspect"]
        try:
            found = json.loads(run("podman", *inspect, identifier).stdout)
            found = found[0] if isinstance(found, list) else found
            state = found.get("State")
            paused = str(state.get("Status") if isinstance(state, dict) else state).lower() == "paused"
        except (ValueError, IndexError, AttributeError):
            pass
    command = plan(verb, kind, identifier, active, unit, paused)
    if command is None:
        return "nothing to act on"
    result = run(*command, timeout=600)
    if result.returncode == 0:
        return None
    lines = [line for line in result.stderr.splitlines() if line.strip()]
    return lines[0] if lines else f"exit code {result.returncode}"


def main(arguments):
    try:
        if arguments == ["list"]:
            print(json.dumps({"rows": list_rows()}))
            return
        if len(arguments) == 6 and arguments[0] == "act" and arguments[1] in ("start", "stop", "restart", "remove") \
                and arguments[2] in ("pod", "container") and (not arguments[4] or UNIT.fullmatch(arguments[4])):
            error = act(*arguments[1:])
            print(json.dumps({"ok": error is None, "error": clean(error, 300)}))
            return
    except (OSError, RuntimeError, ValueError, subprocess.TimeoutExpired) as error:
        print(json.dumps({"ok": False, "error": clean(error, 300)}))
        return
    sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
