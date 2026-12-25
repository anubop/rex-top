-- Linux, from /proc. Needs only sh, awk, df, grep and getconf.
local M = {}

M.reading = [==[
exec awk -v every="$1" '
function first(command,  line) {
  command | getline line; close(command); return line
}
BEGIN {
  OFS = "\t"; host = first("uname -n")
  page = first("getconf PAGESIZE"); if (!page) page = 4096
  for (;;) {
    cores = 0; total = 0
    while ((getline line < "/proc/stat") > 0) {
      n = split(line, f, " ")
      if (f[1] == "cpu") {
        idle = f[5] + f[6]
        for (i = 2; i <= 9 && i <= n; i++) total += f[i]
      } else if (f[1] ~ /^cpu[0-9]/) cores++
      else break
    }
    close("/proc/stat")
    getline line < "/proc/uptime"; close("/proc/uptime"); split(line, f, " ")
    print "host", host, cores, int(f[1])
    spent = total - last_total
    if (last_total && spent > 0)
      printf "cpu\t%.1f\n", 100 * (1 - (idle - last_idle) / spent)

    while ((getline line < "/proc/meminfo") > 0) {
      split(line, f, " "); memory[f[1]] = f[2]
    }
    close("/proc/meminfo")
    if ("MemAvailable:" in memory) free = memory["MemAvailable:"]
    else free = memory["MemFree:"] + memory["Cached:"]
    size = memory["MemTotal:"]
    printf "mem\t%.0f\t%.0f\n", (size - free) * 1024, size * 1024

    command = "df -kP / 2>/dev/null"
    command | getline line # the heading
    if ((command | getline line) > 0) {
      split(line, f, " ")
      printf "disk\t/\t%.0f\t%.0f\n", f[3] * 1024, (f[3] + f[4]) * 1024
    }
    close(command)

    split("", route)
    while ((getline line < "/proc/net/route") > 0) {
      split(line, f, " "); if (f[2] == "00000000") route[f[1]] = 1
    }
    close("/proc/net/route")
    received = sent = 0
    while ((getline line < "/proc/net/dev") > 0) {
      sub(/^ +/, "", line); at = index(line, ":")
      if (!at || !(substr(line, 1, at - 1) in route)) continue
      split(substr(line, at + 1), f, " "); received += f[1]; sent += f[9]
    }
    close("/proc/net/dev")
    printf "net\t%.0f\t%.0f\n", received, sent

    # AMD and Intel. NVIDIA cards have no such file, and use nvidia-smi.
    command = "ls /sys/class/drm/card[0-9]*/device/gpu_busy_percent"
    command = command " 2>/dev/null"; count = 0
    while ((command | getline line) > 0) {
      sub(/gpu_busy_percent$/, "", line); use = name = ""
      getline use < (line "gpu_busy_percent")
      close(line "gpu_busy_percent")
      getline name < (line "product_name"); close(line "product_name")
      used = size = ""
      getline used < (line "mem_info_vram_used")
      close(line "mem_info_vram_used")
      getline size < (line "mem_info_vram_total")
      close(line "mem_info_vram_total")
      print "gpu", count++, use, (name ? name : "GPU"), used, size
    }
    close(command)

    split("", now); command = "cat /proc/[0-9]*/stat 2>/dev/null"
    while ((command | getline line) > 0) {
      from = index(line, "("); if (!match(line, /\) [A-Za-z] /)) continue
      pid = substr(line, 1, from - 2)
      name = substr(line, from + 1, RSTART - from - 1)
      split(substr(line, RSTART + 2), f, " ")
      now[pid] = f[12] + f[13]; share = 0
      if (last_total && spent > 0 && (pid in last))
        share = 100 * (now[pid] - last[pid]) / spent
      if (share >= 0.05 || f[22] * page >= 20000000)
        printf "proc\t%s\t%.1f\t%.0f\t%s\n", pid, share, f[22] * page, name
    }
    close(command)
    split("", last); for (pid in now) last[pid] = now[pid]
    last_total = total; last_idle = idle
    print "end"; fflush()
    if (system("sleep " (started++ ? every : 1))) exit
  }
}'
]==]

-- Only root can see what other users' programs read, write, send and receive.
M.details = [==[
disk() {
  df -kPl 2>/dev/null | awk '$1 ~ /^\/dev\// && $4 > 0 && !seen[$1]++ {
    printf "vol\t%s\t%.0f\t%.0f\n", $6, $3 * 1024, ($3 + $4) * 1024 }'
  { grep -H . /proc/[0-9]*/comm; grep -H "_bytes:" /proc/[0-9]*/io
  } 2>/dev/null | awk '
    { split($0, path, "/"); pid = path[3]
      rest = substr($0, index($0, ":") + 1)
      split(rest, f, ": ") }
    path[4] ~ /^comm:/ { name[pid] = rest }
    f[1] == "read_bytes" { got[pid] = f[2] }
    f[1] == "write_bytes" { put[pid] = f[2] }
    END { for (pid in put) printf "use\tdisk\t%s\t%s\t%s\t%s\n",
      pid, got[pid], put[pid], name[pid] }'
}
network() {
  ss -tinp 2>/dev/null | awk '
    /^[A-Z]/ { pid = ""
      if (match($0, /\(\("[^"]*",pid=[0-9]+/)) {
        user = substr($0, RSTART + 3, RLENGTH - 3)
        at = index(user, "\",pid="); pid = substr(user, at + 6)
        name[pid] = substr(user, 1, at - 1) } }
    /^[ \t]/ && pid != "" { got[pid] += 0; put[pid] += 0
      for (i = 1; i <= NF; i++) { split($i, f, ":")
        if (f[1] == "bytes_received") got[pid] += f[2]
        if (f[1] == "bytes_acked") put[pid] += f[2] } }
    END { for (pid in name) printf "use\tnetwork\t%s\t%.0f\t%.0f\t%s\n",
      pid, got[pid], put[pid], name[pid] }'
}
gpu() {
  nvidia-smi --query-compute-apps=pid,used_memory,name \
    --format=csv,noheader,nounits 2>/dev/null | awk -F ', ' '
    $1 ~ /^[0-9]+$/ { sub(/.*\//, "", $3)
      size = $2 ~ /^[0-9]+$/ ? sprintf("%.0f", $2 * 1048576) : ""
      printf "use\tgpu\t%s\t\t%s\t%s\n", $1, size, $3 }'
  # Other cards. A program can hold the same client open more than once.
  { grep -H . /proc/[0-9]*/comm; grep -H "^drm-" /proc/[0-9]*/fdinfo/*
  } 2>/dev/null | awk '
    { split($0, path, "/"); pid = path[3]
      rest = substr($0, index($0, ":") + 1); split(rest, f, /:[ \t]*/) }
    path[4] ~ /^comm:/ { name[pid] = rest; next }
    f[1] == "drm-client-id" { client = pid "/" f[2]; again = client in seen
      seen[client] = 1; next }
    again { next }
    f[1] ~ /^drm-engine-/ && f[1] !~ /capacity/ { spent[pid] += f[2] }
    f[1] == "drm-memory-vram" { held[pid] += f[2] * 1024 }
    END { for (pid in spent) printf "use\tgpu_time\t%s\t%.0f\t%.0f\t%s\n",
      pid, spent[pid], held[pid], name[pid] }'
}
"$2"; echo end; sleep 1
while "$2"; echo end; do sleep "$1" || exit; done
]==]

return M
