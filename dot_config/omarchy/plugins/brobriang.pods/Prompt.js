.pragma library

// What the agent is told when the user describes a new pod.
function forNewPod(description) {
  return [
    "Set up a new rootless Podman pod or container for me on this machine. What I want is at the end.",
    "",
    "- Define it with Quadlet files in ~/.config/containers/systemd/ (.container, plus .pod, .volume or .network as needed), so my Pods bar widget lists it and can open its file. Use one container when that is enough, and a pod when several belong together.",
    "- Look at what is there first (podman ps -a, podman pod ps, the existing Quadlet files, the ports in use) and leave all of it as it is.",
    "- Use official or well-known images with their full registry name and a pinned major version. Look up the image's documentation rather than guessing its settings.",
    "- Publish ports on 127.0.0.1 only, unless I ask for more. Keep data in named volumes. Put passwords in podman secrets, not in the files.",
    "- Check the files with /usr/lib/podman/quadlet --user --dryrun, run systemctl --user daemon-reload, start it, and confirm it stays up and answers.",
    "- Ask me first if something important is unclear. At the end, tell me its address, how to sign in, and which files you made.",
    "",
    "What I want: " + description
  ].join("\n")
}
