"""Run with: python3 -B -m unittest discover -s <this folder>"""
import re
import sys
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import pods  # noqa: E402

DIR = "/home/me/.config/containers/systemd/"


def container(name, **fields):
    return {"Id": "a" * 64, "Names": [name], "State": "running", "Status": "Up", "Image": "docker.io/library/x:1", **fields}


def unit(file, active="active"):
    return {"LoadState": "loaded", "ActiveState": active, "SourcePath": DIR + file, "FragmentPath": "/run/x"}


def build(containers=(), pod_list=(), units=None, files=(), joins=None):
    return pods.build(list(containers), list(pod_list), units or {}, list(files), lambda path: (joins or {}).get(path, ""))


class Build(unittest.TestCase):
    def test_states(self):
        state = pods.container_state
        self.assertEqual(state({"State": "running", "Status": "Up (unhealthy)"}), "unhealthy")
        self.assertEqual(state({"State": "exited", "ExitCode": 1}), "failed")
        self.assertEqual(state({"State": "exited", "ExitCode": 143}), "stopped")
        self.assertEqual(pods.pod_state("Degraded"), "degraded")

    def test_killed_on_stop_is_not_a_failure(self):
        failed = {"ActiveState": "failed", "Result": "exit-code"}
        self.assertEqual(pods.unit_state({**failed, "ExecMainStatus": "137"}), "stopped")
        self.assertEqual(pods.unit_state({**failed, "ExecMainStatus": "1"}), "failed")

    def test_stopped_quadlet_stays_listed_with_its_file(self):
        rows = build(units={"web.service": unit("web.container", "inactive")}, files=[DIR + "web.container"])
        self.assertEqual([(r["name"], r["state"], r["unit"], r["file"]) for r in rows],
                         [("web", "stopped", "web.service", DIR + "web.container")])

    def test_running_quadlet_is_listed_once(self):
        labels = {"PODMAN_SYSTEMD_UNIT": "web.service"}
        rows = build([container("web", Labels=labels)], units={"web.service": unit("web.container")}, files=[DIR + "web.container"])
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]["file"], DIR + "web.container")

    def test_broken_file_keeps_its_running_container(self):
        labels = {"PODMAN_SYSTEMD_UNIT": "web.service"}
        gone = {"LoadState": "not-found", "ActiveState": "active", "SourcePath": "", "FragmentPath": ""}
        rows = build([container("web", Labels=labels)], units={"web.service": gone}, files=[DIR + "web.container"])
        self.assertEqual([(r["unit"], r["file"]) for r in rows], [("web.service", DIR + "web.container")])

    def test_unloaded_file(self):
        rows = build(files=[DIR + "new.container"])
        self.assertEqual((rows[0]["state"], rows[0]["unit"], rows[0]["on"]), ("unloaded", "", False))

    def test_pod_holds_its_containers_and_hides_infra(self):
        pod = {"Id": "p1", "Name": "stack", "Status": "Running", "Labels": {}}
        ports = [{"host_port": 8080, "container_port": 80, "range": 1}]
        rows = build([container("lone"), container("b", Pod="p1"), container("a", Pod="p1"),
                      container("infra", Pod="p1", IsInfra=True, Ports=ports)], [pod])
        self.assertEqual([(r["name"], r["child"]) for r in rows],
                         [("stack", False), ("a", True), ("b", True), ("lone", False)])
        self.assertEqual(rows[0]["ports"], "8080→80")

    def test_stopped_quadlet_pod_groups_its_containers(self):
        units = {"s-pod.service": unit("s.pod", "inactive"), "a.service": unit("a.container", "inactive")}
        rows = build(units=units, joins={DIR + "a.container": "s.pod"})
        self.assertEqual([(r["name"], r["kind"], r["child"]) for r in rows], [("s", "pod", False), ("a", "container", True)])

    def test_kube_unit_belongs_to_the_pod(self):
        pod = {"Id": "p1", "Name": "k", "Status": "Running"}
        rows = build([container("k-a", Pod="p1", Labels={"PODMAN_SYSTEMD_UNIT": "k.service"})], [pod], {"k.service": unit("k.kube")})
        self.assertEqual([(r["name"], r["unit"]) for r in rows], [("k", "k.service"), ("k-a", "")])

    def test_image_labels_cannot_reach_other_units_or_files(self):
        labels = {"PODMAN_SYSTEMD_UNIT": "pipewire.service", "com.docker.compose.project.config_files": "/etc/passwd"}
        other = {"LoadState": "loaded", "ActiveState": "active", "SourcePath": "", "FragmentPath": "/usr/lib/systemd/user/pipewire.service"}
        row = build([container("x", Labels=labels)], units={"pipewire.service": other})[0]
        self.assertEqual((row["unit"], row["file"]), ("", ""))


class Act(unittest.TestCase):
    def test_plan(self):
        ident = "b" * 64
        self.assertEqual(pods.plan("stop", "container", ident, True, "w.service"), ["systemctl", "--user", "stop", "--", "w.service"])
        self.assertEqual(pods.plan("stop", "container", ident, False, "w.service"), ["podman", "stop", ident])
        self.assertEqual(pods.plan("restart", "pod", ident, False, ""), ["podman", "pod", "restart", ident])
        self.assertEqual(pods.plan("start", "container", ident, False, "", True), ["podman", "unpause", ident])
        self.assertIsNone(pods.plan("start", "container", "--all", False, ""))


class Remove(unittest.TestCase):
    def test_only_stopped_rows_can_go(self):
        states = {"web.service": "inactive", "up.service": "active", "bad.service": "failed"}
        rows = build(units={name: unit(name.replace(".service", ".container"), active) for name, active in states.items()})
        self.assertEqual({r["name"]: r["removable"] for r in rows}, {"web": True, "up": False, "bad": True})
        self.assertFalse(build([container("p", State="paused")])[0]["removable"])

    def test_a_pod_takes_only_its_own_containers(self):
        files = [DIR + "a.container", DIR + "b.container", DIR + "s.pod"]
        joins = {files[0]: "s.pod", files[1]: "other.pod"}
        self.assertEqual(pods.joined_files(files[2], files, joins.get), [files[2], files[0]])
        self.assertEqual(pods.joined_files(files[0], files, joins.get), [files[0]])

    def test_refuses_files_elsewhere_and_other_units(self):
        self.assertIn("outside", pods.remove("container", "", "", "/etc/containers/systemd/x.container"))
        self.assertIn("belongs", pods.remove("container", "b" * 64, "container-x.service", "/home/me/x.service"))
        self.assertEqual(pods.remove("container", "--all", "", ""), "nothing to remove")


class Untrusted(unittest.TestCase):
    MARKUP = '<img src="https://example.invalid/t">'

    def test_names_are_bounded_and_stay_text(self):
        self.assertEqual(pods.clean("a\n\u202eb\0"), "a b")
        self.assertEqual(len(pods.clean("x" * 999)), 120)
        self.assertEqual(build([container(self.MARKUP)])[0]["name"], self.MARKUP)
        self.assertEqual(len(build([container(f"c{i}") for i in range(500)])), pods.MAX_ROWS)

    def test_every_text_is_plain(self):
        self.assertIn("textFormat: Text.PlainText", (HERE.parent / "PlainText.qml").read_text())
        for file in HERE.parent.glob("*.qml"):
            if file.name != "PlainText.qml":
                self.assertIsNone(re.search(r"(^|\s)Text \{", file.read_text()), file.name)


if __name__ == "__main__":
    unittest.main()
