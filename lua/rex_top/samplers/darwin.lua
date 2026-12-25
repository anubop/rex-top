-- macOS, from the tools that come with it.
local M = {}

M.reading = [==[
host=$(hostname -s); cores=$(sysctl -n hw.ncpu)
total=$(sysctl -n hw.memsize); page=$(sysctl -n hw.pagesize)
boot=$(sysctl -n kern.boottime | sed 's/^{ sec = \([0-9]*\).*/\1/')
seen=0
iostat -n 0 -w "$1" | while read -r user system idle rest; do
  case "$idle" in ''|*[!0-9]*) continue ;; esac
  printf 'host\t%s\t%s\t%s\n' "$host" "$cores" "$(($(date +%s) - boot))"
  # The first reading covers the time since boot.
  if [ "$seen" = 1 ]; then printf 'cpu\t%s\n' "$((100 - idle))"; fi
  seen=1
  # What Activity Monitor calls memory used: apps, wired and compressed.
  vm_stat | awk -v page="$page" -v total="$total" -F: '
    { gsub(/[ .]/, "", $2); v[$1] = $2 }
    END { used = v["Anonymous pages"] - v["Pages purgeable"]
      used += v["Pages wired down"] + v["Pages occupied by compressor"]
      printf "mem\t%.0f\t%.0f\n", used * page, total }'
  df -kP /System/Volumes/Data 2>/dev/null | awk 'NR == 2 {
    printf "disk\t/\t%.0f\t%.0f\n", $3 * 1024, ($3 + $4) * 1024 }'
  link=$(route -n get default 2>/dev/null | awk '/interface:/ { print $2 }')
  if [ -n "$link" ]; then
    netstat -ibn -I "$link" | awk '/<Link/ {
      printf "net\t%.0f\t%.0f\n", $(NF - 4), $(NF - 1); exit }'
  fi
  ioreg -r -d 1 -w 0 -c IOAccelerator | awk '
    /"model" = / { split($0, f, "\""); name = f[4] }
    match($0, /"Device Utilization %"=[0-9]+/) {
      use = substr($0, RSTART + 23, RLENGTH - 23) }
    END { if (use != "") printf "gpu\t0\t%s\t%s\n", use, name }'
  ps -Aceo pid=,pcpu=,rss=,comm= | awk -v cores="$cores" '
    { share = $2 / cores; if (share < 0.05 && $3 < 20000) next
      name = $0; sub(/^ *[0-9]+ +[0-9.]+ +[0-9]+ +/, "", name)
      printf "proc\t%s\t%.1f\t%.0f\t%s\n", $1, share, $3 * 1024, name }'
  echo end || exit
done
]==]

-- Disk use comes from proc_pid_rusage(), which no tool prints without root.
-- The numbers in the call are its number (336), PIDRUSAGE (9) and version 4.
M.details = [==[
disk() {
  df -kPl | awk '
    $1 ~ /^\/dev\// && ($6 == "/System/Volumes/Data" || $6 ~ /^\/Volumes\//) {
      name = $6; for (i = 7; i <= NF; i++) name = name " " $i
      if (name == "/System/Volumes/Data") name = "/"
      printf "vol\t%s\t%.0f\t%.0f\n", name, $3 * 1024, ($3 + $4) * 1024 }'
  ps -Aceo pid=,comm= | perl -ne '
    next unless /^\s*(\d+)\s+(.*)$/;
    my $info = "\0" x 512;
    next if syscall(336, 9, $1 + 0, 4, 0, $info, 0) == -1;
    my @v = unpack("a16Q*", $info);
    print "use\tdisk\t$1\t$v[17]\t$v[18]\t$2\n";'
}
gpu() {
  ioreg -r -l -w 0 -c IOAccelerator | awk '
    /"IOUserClientCreator" = "pid / {
      split($0, f, "\""); at = index(f[4], ","); pid = substr(f[4], 5, at - 5)
      name[pid] = substr(f[4], at + 2) }
    /"AppUsage" = / { n = split($0, f, "\"accumulatedGPUTime\"=")
      # The time comes before or after the program, so keep it until both.
      time = 0; for (i = 2; i <= n; i++) time += f[i] + 0
      pending += time }
    /^[ |]*}/ { if (pid != "") spent[pid] += pending; pid = ""; pending = 0 }
    END { for (pid in spent) if (spent[pid] > 0)
      printf "use\tgpu_time\t%s\t%.0f\t\t%s\n", pid, spent[pid], name[pid] }'
}
# Without -n, nettop takes five seconds to look up names.
network() {
  nettop -n -P -x -L 1 -J bytes_in,bytes_out | awk -F, '
    { at = match($1, /\.[0-9]+$/); if (!at) next
      printf "use\tnetwork\t%s\t%s\t%s\t%s\n",
        substr($1, at + 1), $2, $3, substr($1, 1, at - 1) }'
}
"$2"; echo end; sleep 1
while "$2"; echo end; do sleep "$1" || exit; done
]==]

return M
