#!/bin/sh
# Puts the handheld on a Managed Nebula network. omega-zero runs this as root, in the background,
# once a boot, from a copy in RAM. It downloads dnclient, enrolls it with the code in
# Config/dnclient-code.txt, and keeps it running. See docs/how-it-works.md.
set -u
umask 077

# dnclient's version and the SHA-256 of its linux-arm64 file. They are pinned here, not read from
# the server: a sum from the same server as the file proves only that the download is whole.
VERSION=1.1.0
SHA256="${DN_SHA256:-734831956317d04b54fbcef035697076088722359a0fe81995d6281b80888e1d}"
URL="https://dl.defined.net/stable/binaries/dnclient/v$VERSION/linux/arm64/dnclient"
API=api.defined.net

CONFIG="${OMEGA_ROOT:-/mnt/sdcard}/Config"
CODE_FILE="$CONFIG/dnclient-code.txt"
STATUS_FILE="$CONFIG/dnclient-status.txt"
DIR=/data/defined
BIN="$DIR/dnclient"
STATE="$DIR/state"
# the SHA-256 of the last code that worked
USED="$DIR/used-code"
RUN=/run/dnclient
LOG="$RUN/log"
SOCKET=/var/run/defined/dnclient.sock
# BaseOS makes this file when it starts to power off
STOPPING=/run/baseos-shutting-down
MOUNTS="${DN_MOUNTS:-/proc/mounts}"
MISC="${DN_MISC:-/proc/misc}"
# seconds between two looks at dnclient
TICK="${DN_TICK:-10}"
# looks in a row with no tunnel before dnclient is started again: five minutes
MAX_DOWN="${DN_MAX_DOWN:-30}"

# 2026-12-02, dnclient 1.1.0's release: a clock before this is wrong
MIN_TIME=1796169600
# KiB free that a download needs: the file is 27 MB, and /data is not ours alone
NEED_KB="${DN_NEED_KB:-36000}"
# seconds after which a failed enrollment is one with no answer: dnclient waits for 30
SLOW="${DN_SLOW:-25}"
# KiB free that an enrollment needs to keep what it gets
STATE_KB="${DN_STATE_KB:-1024}"
# tries before a host that is enrolled already goes on with what it has
TRIES=3
# seconds before something on the network is tried again
RETRY="${DN_RETRY:-15}"

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export HOME="$RUN" LC_ALL=C

PID=
LAST=
CLOCK_OK=
NOTE=
WHY=

# Power-off kills what holds /data or the card, which is dnclient but not this script. dnclient
# must not be started again then: it could keep /data from being unmounted cleanly.
quit_if_stopping() {
	[ ! -e "$STOPPING" ] || exit 0
}

pause() {
	quit_if_stopping
	sleep "$1"
	quit_if_stopping
}

# Says what is happening, in the log and on the card. Only a change is written.
status() {
	[ "$1" != "$LAST" ] || return 0
	LAST="$1"
	echo "$1"
	quit_if_stopping
	printf '%s\n(%s, dnclient %s)\n' "$1" "$(date -u '+%Y-%m-%d %H:%M UTC')" "$VERSION" \
		> "$STATUS_FILE.new" && mv "$STATUS_FILE.new" "$STATUS_FILE"
}

die() {
	status "$1"
	exit 1
}

enrolled() {
	[ -s "$STATE/dnclient.yml" ] && [ -s "$STATE/config.yml" ]
}

# The first line that has something in it. Only printable ASCII is kept, so Windows line endings,
# spaces, a byte order mark and UTF-16 from an old Notepad all come off.
read_code() {
	[ -f "$CODE_FILE" ] || return 0
	tr -cd '!-~\n' < "$CODE_FILE" | sed -n '/./{p;q;}'
}

# BaseOS puts a RAM disk on /data when it cannot mount the real one. An identity made there would
# be gone at power-off, and the code with it.
data_is_kept() {
	awk '$2 == "/data" { ok = $3 != "tmpfs" && $4 ~ /^rw(,|$)/ } END { exit !ok }' "$MOUNTS"
}

prepare_tun() {
	grep -q ' tun$' "$MISC" || modprobe tun 2>/dev/null
	grep -q ' tun$' "$MISC" || return 1
	[ -c /dev/net/tun ] || { mkdir -p /dev/net && mknod /dev/net/tun c 10 200; }
}

wait_for_network() {
	until [ -n "$(ip route show default 2>/dev/null)" ] &&
		grep -q '^nameserver' /etc/resolv.conf 2>/dev/null; do
		status "Waiting for Wi-Fi. Turn it on under START, Network."
		pause 5
	done
}

# The time a web server gives, in seconds since 1970. $1 is the URL.
server_time() {
	stamp="$(curl -sS -m 20 -D - -o /dev/null "$1" 2>/dev/null | tr -d '\r' |
		sed -n 's/^[Dd]ate: *//p' | head -n 1)"
	[ -n "$stamp" ] || return 1
	date -u -D '%a, %d %b %Y %H:%M:%S GMT' -d "$stamp" +%s 2>/dev/null
}

uptime_seconds() {
	cut -d . -f 1 /proc/uptime
}

# TLS and Nebula's certificates need a correct clock, and BaseOS leaves NTP off unless its owner
# turns it on. The time comes from HTTPS. A clock that is far off makes HTTPS fail, so plain HTTP
# may then move it, but only to try HTTPS again: anyone on the Wi-Fi can answer plain HTTP. If
# HTTPS still fails, the clock goes back to what it was.
set_clock() {
	if ! there="$(server_time "https://$API/v1/downloads")"; then
		there="$(server_time "http://$API/")" || return 1
		[ "$there" -ge "$MIN_TIME" ] || return 1
		before="$(date +%s)"
		since="$(uptime_seconds)"
		date -u -s "@$there" > /dev/null || return 1
		if ! there="$(server_time "https://$API/v1/downloads")"; then
			date -u -s "@$((before + $(uptime_seconds) - since))" > /dev/null
			return 1
		fi
	fi
	[ "$there" -ge "$MIN_TIME" ] || return 1
	off=$((there - $(date +%s)))
	[ "${off#-}" -gt 60 ] || return 0
	echo "the clock is off by $off seconds: setting it"
	date -u -s "@$there" > /dev/null
}

wait_for_clock() {
	until set_clock; do
		# a good guess is enough for a host that has its certificates
		if enrolled && [ "$(date +%s)" -ge "$MIN_TIME" ]; then
			echo "could not check the clock: going on with $(date -u)"
			return 0
		fi
		status "No answer from $API, so the clock cannot be checked. Trying again."
		pause "$RETRY"
	done
	CLOCK_OK=1
}

have_binary() {
	[ -f "$BIN" ] && echo "$SHA256  $BIN" | sha256sum -c > /dev/null 2>&1
}

# An older version that still runs. A damaged file does not.
old_binary_works() {
	[ -f "$BIN" ] && timeout 20 "$BIN" -version > /dev/null 2>&1
}

free_kb() {
	df -Pk "$DIR" | awk 'NR == 2 { print $4 }'
}

# Also how a new version gets in: a newer boot.sh has another sum. If that does not work and the
# host is enrolled, the old version is used.
install_binary() {
	delay="$RETRY"
	tries=0
	until have_binary; do
		if [ "$tries" -ge "$TRIES" ] && enrolled && old_binary_works; then
			NOTE="$NOTE dnclient could not be updated to $VERSION."
			return 0
		fi
		tries=$((tries + 1))
		rm -f "$BIN.new"
		if [ "$(free_kb)" -lt "$NEED_KB" ]; then
			# With no space for both, a host on the network keeps the version it has: the
			# download can fail, and there may be no other way in to repair it.
			if enrolled && old_binary_works; then
				NOTE="$NOTE dnclient could not be updated to $VERSION: /data is too full."
				return 0
			fi
			rm -f "$BIN"
			[ "$(free_kb)" -ge "$NEED_KB" ] ||
				die "Not enough space on /data: $NEED_KB KiB needed, $(free_kb) free."
		fi
		status "Downloading dnclient."
		curl -fsS --proto '=https' --connect-timeout 20 --speed-limit 1000 --speed-time 60 \
			-o "$BIN.new" "$URL"
		result=$?
		quit_if_stopping
		if [ "$result" -ne 0 ]; then
			status "The download of dnclient failed (curl error $result). Trying again."
		elif ! echo "$SHA256  $BIN.new" | sha256sum -c > /dev/null 2>&1; then
			status "The download of dnclient has the wrong SHA-256. Trying again."
		else
			chmod 700 "$BIN.new" && sync && mv "$BIN.new" "$BIN" && sync && continue
			status "Could not write dnclient to $DIR. Trying again."
		fi
		rm -f "$BIN.new"
		pause "$delay"
		delay=$((delay * 2))
		[ "$delay" -le 300 ] || delay=300
	done
}

start() {
	quit_if_stopping
	rm -f "$SOCKET"
	"$BIN" run -config "$STATE" < /dev/null >> "$LOG" 2>&1 &
	PID=$!
}

running() {
	[ -n "$PID" ] && kill -0 "$PID" 2>/dev/null
}

stop() {
	running || return 0
	kill "$PID" 2>/dev/null
	n=0
	while running && [ "$n" -lt 15 ]; do
		sleep 1
		n=$((n + 1))
	done
	kill -9 "$PID" 2>/dev/null
	wait "$PID" 2>/dev/null
	PID=
}

# Waits up to $1 seconds for the rest of the arguments to be true, while dnclient runs.
wait_until() {
	left="$1"
	shift
	until "$@"; do
		[ "$left" -gt 0 ] && running || return 1
		left=$((left - 1))
		pause 1
	done
}

# Both files must be new: one new file with one old one is not an identity.
new_identity() {
	enrolled && ! cmp -s "$STATE/dnclient.yml" "$BACKUP/dnclient.yml" &&
		! cmp -s "$STATE/config.yml" "$BACKUP/config.yml"
}

# After an enrollment that saved one file of the two. The copy stays, in case the new files come
# later still.
put_back() {
	! cmp -s "$STATE/dnclient.yml" "$BACKUP/dnclient.yml" ||
		! cmp -s "$STATE/config.yml" "$BACKUP/config.yml" || return 0
	echo "putting the old identity back"
	stop
	for file in dnclient.yml config.yml; do
		cp -p "$BACKUP/$file" "$STATE/$file.old" && mv "$STATE/$file.old" "$STATE/$file"
	done
	sync
}

code_sum() {
	printf '%s' "$CODE" | sha256sum | cut -d ' ' -f 1
}

# A code works one time, even if the enrollment fails, so it is tried once a boot and only when
# everything else is known to work. Returns 1, with the reason in WHY, if no new identity came.
enroll() {
	if ! have_binary; then
		WHY="dnclient must be updated first. The code was not used"
		return 1
	fi
	tries=0
	until curl -fsS -m 30 -o /dev/null "https://$API/v1/downloads"; do
		tries=$((tries + 1))
		if enrolled && [ "$tries" -ge "$TRIES" ]; then
			WHY="no answer from $API. The code was not used"
			return 1
		fi
		status "No answer from https://$API. Trying again."
		pause "$RETRY"
	done
	if [ "$(free_kb)" -lt "$STATE_KB" ]; then
		WHY="/data is full. The code was not used"
		return 1
	fi
	status "Enrolling."
	# named here, when the clock is right
	BACKUP="$STATE.bak-$(date -u +%Y%m%d-%H%M%S)"
	while [ -e "$BACKUP" ]; do
		BACKUP="$BACKUP+"
	done
	had=
	if enrolled; then
		had=1
		if ! cp -a "$STATE" "$BACKUP"; then
			rm -rf "$BACKUP"
			WHY="could not copy the old identity. The code was not used"
			return 1
		fi
		sync
	fi
	start
	if ! wait_until 60 [ -S "$SOCKET" ]; then
		rm -rf "$BACKUP"
		WHY="dnclient did not start. The code was not used"
		return 1
	fi
	since="$(uptime_seconds)"
	# by a pipe: the arguments of a program are there for all to read
	printf '%s' "$CODE" | timeout 90 "$BIN" enroll -code-stdin > "$RUN/enroll.log" 2>&1
	result=$?
	quit_if_stopping
	took=$(($(uptime_seconds) - since))
	cat "$RUN/enroll.log"
	WHY="$(tail -n 1 "$RUN/enroll.log" | cut -c 1-300)"
	if [ "$result" -eq 0 ]; then
		WHY="${WHY:-the new identity was not saved}"
		wait_for_files=30
	elif [ "$took" -ge "$SLOW" ]; then
		# no answer in time is not a no: the identity may still come
		status "Enrolling. The answer is slow."
		wait_for_files=150
	else
		# a clear no: an old identity is as it was
		if [ -n "$had" ]; then
			rm -rf "$BACKUP"
			return 1
		fi
		wait_for_files=10
	fi
	if ! wait_until "$wait_for_files" new_identity; then
		[ -z "$had" ] || put_back
		return 1
	fi
	# The identity is safe before the code goes. If the code cannot be deleted, its sum keeps the
	# next boot from trying it again.
	sync
	code_sum > "$USED"
	sync
	rm -f "$CODE_FILE"
	sync
}

# The name of the network interface dnclient has open, or nothing.
tunnel() {
	awk '/^iff:/ { print $2; exit }' "/proc/$PID/fdinfo/"* 2>/dev/null
}

address() {
	ip -o addr show dev "$1" 2>/dev/null |
		awk '$4 !~ /^fe80/ { sub("/.*", "", $4); print $4; exit }'
}

# /run is 32 MB of RAM that the whole system shares.
trim_log() {
	[ "$(stat -c %s "$LOG" 2>/dev/null || echo 0)" -gt 1048576 ] || return 0
	tail -c 262144 "$LOG" > "$LOG.old"
	: > "$LOG"
}

# Keeps dnclient running, and its tunnel too: a process alone does not make a network.
supervise() {
	status "Starting dnclient.$NOTE"
	delay=2
	down=0
	up=0
	looks=0
	while :; do
		# the clock could not be checked at the start: every sixth look, until it can
		looks=$((looks + 1))
		if [ -z "$CLOCK_OK" ] && [ $((looks % 6)) -eq 0 ] && set_clock; then
			CLOCK_OK=1
		fi
		if ! running; then
			if [ -n "$PID" ]; then
				wait "$PID"
				echo "dnclient stopped with exit code $?: starting it in $delay seconds"
				status "dnclient stopped. Starting it again.$NOTE"
				pause "$delay"
				delay=$((delay * 2))
				[ "$delay" -le 60 ] || delay=60
			fi
			start
			down=0
			up=0
		fi
		pause "$TICK"
		trim_log
		running || continue
		dev="$(tunnel)"
		if [ -n "$dev" ]; then
			down=0
			up=$((up + 1))
			[ "$up" -lt 6 ] || delay=2
			status "Running. Nebula address: $(address "$dev") ($dev).$NOTE"
			continue
		fi
		down=$((down + 1))
		up=0
		[ "$down" -ne 3 ] || status "dnclient runs, but it has no tunnel yet.$NOTE"
		if [ "$down" -ge "$MAX_DOWN" ]; then
			status "dnclient has no tunnel. Starting it again.$NOTE"
			stop
			start
			down=0
		fi
	done
}

mkdir -p "$RUN" || exit 1
# dnclient inherits the lock, so there is never a second one, even if this script is killed
exec 9> "$RUN/lock"
flock -n 9 || { echo "already running"; exit 0; }
quit_if_stopping

CODE="$(read_code)"
# A code that gave this host its identity, but could not be deleted then. With no identity it is
# tried: some keys work more than once.
if [ -n "$CODE" ] && enrolled && [ "$(code_sum)" = "$(cat "$USED" 2>/dev/null)" ]; then
	rm -f "$CODE_FILE"
	CODE=
	NOTE=" The code on the card was used before, so it was ignored."
fi

data_is_kept || die "/data is not a writable disk, so an identity would be lost at power-off."
mkdir -p "$STATE" || die "Could not make $STATE."
chmod 700 "$DIR" "$STATE"
if [ -z "$CODE" ] && ! enrolled; then
	die "Not enrolled. Put an enrollment code in Config/dnclient-code.txt and boot again."
fi
prepare_tun || die "This kernel has no TUN, which Nebula needs."

wait_for_network
wait_for_clock
install_binary
# two of them with one identity would push each other off the network
! pidof dnclient > /dev/null ||
	die "Another dnclient runs already. Remove what starts it, then boot again."
if [ -n "$CODE" ] && ! enroll; then
	if ! enrolled; then
		stop
		die "Enrollment failed: $WHY. If the next boot fails too, make a new code."
	fi
	NOTE="$NOTE The new enrollment failed: $WHY."
fi
supervise
