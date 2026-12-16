# containerd v2.3.7 default profile (contrib/apparmor/template.go, rendered for Ubuntu 26.04:
# abi/3.0, tunables/global, abstractions/base present; k3s runs unconfined; no rootlesskit)
# plus the two "//&unconfined" rules from containerd PR #14487 (in containerd >= 2.3.8 / 2.4.3).
#
# Why: Ubuntu 26.04 kernels >= 7.0.0-42 with kernel.apparmor_restrict_unprivileged_unconfined=1
# turn runc's profile switch into a stack, so container processes run as
# cri-containerd.apparmor.d//&unconfined and every in-container signal is denied
# (postgres hangs in gosu, pg_ctl "Permission denied"). k3s-io/k3s#15079, LP#2172640.
#
# Loaded from /etc/apparmor.d at boot (apparmor.service runs before sysinit.target, so before
# k3s); containerd skips loading its own profile when one with this name is already loaded.
# Remove this file once k3s ships containerd with #14487.
abi <abi/3.0>,

#include <tunables/global>

profile cri-containerd.apparmor.d flags=(attach_disconnected,mediate_deleted) {
  #include <abstractions/base>

  network,
  capability,
  file,
  umount,
  # Host (privileged) processes may send signals to container processes.
  signal (receive) peer=unconfined,
  # runc may send signals to container processes.
  signal (receive) peer=runc,
  # crun may send signals to container processes.
  signal (receive) peer=crun,
  # Manager may send signals to container processes.
  signal (receive) peer=unconfined,
  # Container processes may send signals amongst themselves.
  signal (send,receive) peer=cri-containerd.apparmor.d,
  # Same, for the stacked label Ubuntu 26.04 kernels apply (containerd #14487).
  signal (send,receive) peer=cri-containerd.apparmor.d//&unconfined,

  deny @{PROC}/* w,   # deny write for all files directly in /proc (not in a subdir)
  # deny write to files not in /proc/<number>/** or /proc/sys/**
  deny @{PROC}/{[^1-9/],[^1-9/][^0-9/],[^1-9s/][^0-9y/][^0-9s/],[^1-9/][^0-9/][^0-9/][^0-9/]*}/** w,
  deny @{PROC}/sys/[^k]** w,  # deny /proc/sys except /proc/sys/k* (effectively /proc/sys/kernel)
  deny @{PROC}/sys/kernel/{?,??,[^s][^h][^m]**} w,  # deny everything except shm* in /proc/sys/kernel/
  deny @{PROC}/sysrq-trigger rwklx,
  deny @{PROC}/kcore rwklx,

  deny mount,

  deny /sys/[^f]*/** wklx,
  deny /sys/f[^s]*/** wklx,
  deny /sys/fs/[^c]*/** wklx,
  deny /sys/fs/c[^g]*/** wklx,
  deny /sys/fs/cg[^r]*/** wklx,
  deny /sys/firmware/** rwklx,
  deny /sys/devices/virtual/powercap/** rwklx,
  deny /sys/kernel/security/** rwklx,

  # allow processes within the container to trace each other,
  # provided all other LSM and yama setting allow it.
  ptrace (trace,tracedby,read,readby) peer=cri-containerd.apparmor.d,
  ptrace (trace,tracedby,read,readby) peer=cri-containerd.apparmor.d//&unconfined,
}
