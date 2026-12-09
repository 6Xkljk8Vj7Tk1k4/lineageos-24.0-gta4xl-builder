# Runs on the tablet (tools/tablet-test.sh, memory_cpu). Proactive reclaim through memory.reclaim of
# cgroup v2 (in the fork's kernel). Android's app compaction (CachedAppOptimizer through
# libprocessgroup) writes "<bytes> swappiness=200" there for a process that went into the cache
# and asks at every start with "0 swappiness=0" whether the kernel takes the argument; without
# the file no compaction happens at all.
R=/sys/fs/cgroup/memory.reclaim
w() { echo "$1" > "$2" 2>/dev/null; echo $?; }
anon_kb() { awk '$1 == "anon" { printf "%d", $2 / 1024 }' "$1/memory.stat" 2>/dev/null; }
if [ -e $R ]; then
	[ "$(w '0 swappiness=0' $R)" = 0 ] && ok "memory.reclaim takes Android's question (0 swappiness=0)" || no "memory.reclaim refuses Android's question (0 swappiness=0): app compaction stays off"
	bad=""
	for v in '' '1M swappiness=201' '1M foo'; do [ "$(w "$v" $R)" = 0 ] && bad="$bad '$v'"; done
	[ -z "$bad" ] && ok "memory.reclaim refuses an empty request, a swappiness of 201 and an unknown key" || no "memory.reclaim accepted:$bad"
	# The app with the most anonymous memory gives 16 MB of it to zram and takes it back on use
	best=""; most=0
	for s in /sys/fs/cgroup/apps/uid_*/pid_*/memory.stat /sys/fs/cgroup/uid_*/pid_*/memory.stat; do
		[ -r "$s" ] || continue
		k=$(anon_kb "${s%/memory.stat}")
		[ "${k:-0}" -gt $most ] && { most=$k; best=${s%/memory.stat}; }
	done
	if [ -n "$best" ] && [ $most -ge 49152 ]; then
		p=$(head -1 $best/cgroup.procs 2>/dev/null); name=$(tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null | cut -d' ' -f1)
		so0=$(awk '$1 == "pswpout" { print $2 }' /proc/vmstat)
		rc=$(w '16M swappiness=200' $best/memory.reclaim)
		now=$(anon_kb $best); so1=$(awk '$1 == "pswpout" { print $2 }' /proc/vmstat)
		gone=$(( (most - ${now:-$most}) / 1024 )); out=$(( (so1 - so0) / 256 ))
		if [ $gone -ge 8 ] && [ $out -ge 8 ]; then
			ok "memory.reclaim moves an app's memory to zram: ${name:-pid $p} gave up $gone MB of $((most / 1024)) MB anonymous memory, $out MB swapped out (16 MB asked for, exit status $rc)"
		else
			no "memory.reclaim '16M swappiness=200' on ${name:-pid $p}: anonymous memory $((most / 1024)) -> $(( ${now:-0} / 1024 )) MB, $out MB swapped out, exit status $rc"
		fi
	else
		nfo "no app group with 48 MB of anonymous memory to try memory.reclaim on (largest: $((most / 1024)) MB)"
	fi
else
	no "no $R: the kernel has no proactive reclaim, so Android's app compaction does nothing"
fi
