#!/bin/sh
# One case, in a container of its own. run.sh starts it: cases.sh <name>
set -eu

CONFIG=/mnt/sdcard/Config
CODE="$CONFIG/dnclient-code.txt"
STATUS="$CONFIG/dnclient-status.txt"
STATE=/data/defined/state
OUT=/run/omega-boot/log
DN_SHA256="$(sha256sum < /fake/dnclient | cut -d ' ' -f 1)"
export DN_SHA256 DN_TICK=1 DN_MAX_DOWN=4 DN_RETRY=1
mkdir -p "$CONFIG" /run/omega-boot

fail() {
	echo "$*" >&2
	echo "--- status" >&2
	cat "$STATUS" "$OUT" /run/dnclient/log >&2 || :
	exit 1
}

# as omega-zero does it
boot() {
	tr -d '\r' < /boot.sh > /run/omega-boot/boot.sh
	(cd / && exec setsid sh /run/omega-boot/boot.sh) < /dev/null > "$OUT" 2>&1 &
	BOOT=$!
}

wait_for() {
	n=0
	until grep -qF -e "$1" "$STATUS" 2>/dev/null; do
		n=$((n + 1))
		[ "$n" -le "${2:-300}" ] || fail "the status never said: $1"
		sleep 0.1
	done
}

old_identity() {
	mkdir -p "$STATE"
	echo old > "$STATE/dnclient.yml"
	echo old > "$STATE/config.yml"
}

count() {
	cat /fake/dnclient.log 2>/dev/null | grep -c "^$1" || :
}

dnclient_pid() {
	pgrep -f 'dnclient run' || :
}

case "$1" in
enrolls)
	printf '\357\273\277  good-code_1 \r\n\r\n' > "$CODE"
	boot
	wait_for 'Running. Nebula address: 100.100.0.7 (nebula1).'
	[ ! -e "$CODE" ] || fail "the code is still there"
	grep -qxF 'enroll [good-code_1]' /fake/dnclient.log || fail "the code was changed"
	[ "$(cat "$STATE/config.yml")" = good-code_1 ] || fail "no state"
	[ "$(stat -c %a "$STATE")" = 700 ] || fail "others can read the state"
	! grep -rq good-code_1 "$OUT" /run/dnclient "$CONFIG" || fail "the code was written down"
	[ -z "$(ls -d "$STATE".bak-* 2>/dev/null)" ] || fail "a backup of nothing"
	;;
utf16)
	printf '\377\376g\0o\0o\0d\0\r\0\n\0' > "$CODE"
	boot
	wait_for 'Running.'
	grep -qxF 'enroll [good]' /fake/dnclient.log || fail "the code was changed"
	;;
enrolled-already)
	old_identity
	mkdir -p /data/defined
	cp /fake/dnclient /data/defined/dnclient
	boot
	wait_for 'Running.'
	! grep -q dl.defined.net /fake/curl.log || fail "downloaded it again"
	[ "$(count enroll)" = 0 ] || fail "enrolled with no code"
	;;
old-version)
	old_identity
	cp /fake/dnclient /data/defined/dnclient
	echo '# old' >> /data/defined/dnclient
	boot
	wait_for 'Running.'
	cmp /fake/dnclient /data/defined/dnclient || fail "the old version is still there"
	;;
enrolls-again)
	old_identity
	echo new > "$CODE"
	boot
	wait_for 'Running.'
	[ "$(cat "$STATE/config.yml")" = new ] || fail "the old identity is still used"
	[ "$(cat "$STATE".bak-*/config.yml)" = old ] || fail "no backup"
	[ ! -e "$CODE" ] || fail "the code is still there"
	;;
bad-code)
	echo bad > "$CODE"
	boot
	wait_for 'Enrollment failed: Error: invalid enrollment code.'
	sleep 3
	[ "$(count enroll)" = 1 ] || fail "tried the code more than once"
	[ -e "$CODE" ] || fail "the code is gone"
	[ -z "$(dnclient_pid)" ] || fail "dnclient still runs"
	;;
bad-code-again)
	old_identity
	echo bad > "$CODE"
	boot
	wait_for 'The new enrollment failed: Error: invalid'
	wait_for 'Running.'
	[ "$(cat "$STATE/config.yml")" = old ] || fail "the old identity is gone"
	[ -z "$(ls -d "$STATE".bak-* 2>/dev/null)" ] || fail "a backup is left"
	;;
code-with-no-result)
	echo lost > "$CODE"
	boot
	wait_for 'Enrollment failed' 600
	[ -e "$CODE" ] || fail "the code went with no identity made"
	;;
no-code)
	boot
	wait_for 'Not enrolled.'
	[ ! -e /fake/curl.log ] || fail "used the network with nothing to do"
	;;
no-start)
	touch /fake/no-socket
	echo good > "$CODE"
	boot
	wait_for 'The code was not used'
	[ "$(count enroll)" = 0 ] || fail "used the code"
	;;
data-in-ram)
	echo 'tmpfs /data tmpfs rw 0 0' > /fake/mounts
	echo good > "$CODE"
	DN_MOUNTS=/fake/mounts boot
	wait_for '/data is not a writable disk'
	[ -e "$CODE" ] || fail "the code is gone"
	;;
no-tun)
	echo '1 other' > /fake/misc
	echo good > "$CODE"
	DN_MISC=/fake/misc boot
	wait_for 'no TUN'
	;;
no-space)
	echo good > "$CODE"
	DN_NEED_KB=99999999999 boot
	wait_for 'Not enough space'
	;;
no-api)
	touch /fake/no-api
	echo good > "$CODE"
	boot
	wait_for 'No answer from'
	[ ! -e /fake/dnclient.log ] || fail "went on with no API"
	rm /fake/no-api
	wait_for 'Running.'
	;;
no-api-old-code)
	touch /fake/no-api
	old_identity
	echo new > "$CODE"
	boot
	wait_for 'Running.' 1200
	wait_for 'The code was not used'
	[ -e "$CODE" ] || fail "the code is gone"
	;;
slow-answer)
	echo slow > "$CODE"
	DN_SLOW=2 boot
	wait_for 'Running.' 600
	[ ! -e "$CODE" ] || fail "the code is still there"
	;;
slow-answer-again)
	old_identity
	echo slow > "$CODE"
	DN_SLOW=2 boot
	wait_for 'Running.' 600
	[ "$(cat "$STATE/config.yml")" = slow ] || fail "the old identity is still used"
	[ "$(cat "$STATE".bak-*/config.yml)" = old ] || fail "no backup"
	;;
half-saved)
	old_identity
	echo half > "$CODE"
	boot
	wait_for 'The new enrollment failed: the new identity was not saved.' 600
	[ -e "$CODE" ] || fail "the code went with no identity made"
	[ "$(cat "$STATE".bak-*/dnclient.yml)" = old ] || fail "no backup"
	wait_for 'Running.'
	[ "$(cat "$STATE/dnclient.yml" "$STATE/config.yml" | tr -d '\n')" = oldold ] ||
		fail "half an identity is used"
	;;
data-full)
	mkdir -p /data/defined
	cp /fake/dnclient /data/defined/dnclient
	echo good > "$CODE"
	DN_STATE_KB=99999999999 boot
	wait_for '/data is full. The code was not used'
	[ "$(count enroll)" = 0 ] || fail "used the code"
	;;
used-code)
	old_identity
	echo old > "$CODE"
	printf old | sha256sum | cut -d ' ' -f 1 > /data/defined/used-code
	boot
	wait_for 'Running.'
	[ "$(count enroll)" = 0 ] || fail "tried a used code"
	! grep -q failed "$STATUS" || fail "says that it failed"
	;;
used-code-no-identity)
	# as a join key that works more than once
	mkdir -p /data/defined
	echo key > "$CODE"
	printf key | sha256sum | cut -d ' ' -f 1 > /data/defined/used-code
	boot
	wait_for 'Running.'
	[ "$(count enroll)" = 1 ] || fail "did not try the key"
	;;
old-version-new-code)
	touch /fake/no-download
	old_identity
	cp /fake/dnclient /data/defined/dnclient
	echo '# old' >> /data/defined/dnclient
	echo new > "$CODE"
	boot
	wait_for 'dnclient must be updated first. The code was not used' 1800
	wait_for 'Running.'
	[ "$(count enroll)" = 0 ] || fail "used the code"
	;;
damaged-binary)
	touch /fake/no-download
	old_identity
	echo damaged > /data/defined/dnclient
	chmod 700 /data/defined/dnclient
	boot
	# after the three tries that an old version gets
	n=0
	until [ "$(grep -c dl.defined.net /fake/curl.log 2>/dev/null)" = 4 ]; do
		n=$((n + 1))
		[ "$n" -le 200 ] || fail "stopped trying to replace a damaged file"
		sleep 1
	done
	[ "$(count run)" = "" ] || [ "$(count run)" = 0 ] || fail "ran a damaged file"
	;;
clock-later)
	touch /fake/no-api
	echo -90000 > /fake/clock-off
	old_identity
	boot
	wait_for 'Running.'
	[ ! -e /fake/date.log ] || fail "set the clock from nothing"
	rm /fake/no-api
	n=0
	until [ -e /fake/date.log ]; do
		n=$((n + 1))
		[ "$n" -le 30 ] || fail "never checked the clock again"
		sleep 1
	done
	;;
update-no-space)
	old_identity
	cp /fake/dnclient /data/defined/dnclient
	echo '# old' >> /data/defined/dnclient
	DN_NEED_KB=99999999999 boot
	wait_for 'Running.'
	wait_for 'could not be updated'
	;;
update-no-download)
	touch /fake/no-download
	old_identity
	cp /fake/dnclient /data/defined/dnclient
	echo '# old' >> /data/defined/dnclient
	boot
	wait_for 'Running.' 1800
	wait_for 'could not be updated'
	;;
no-api-enrolled)
	touch /fake/no-api
	old_identity
	boot
	wait_for 'Running.'
	;;
clock-off)
	echo clock > /fake/no-https
	echo -90000 > /fake/clock-off
	old_identity
	boot
	wait_for 'Running.'
	set_to="$(tail -n 1 /fake/date.log | sed 's/.*@//')"
	now="$(date +%s)"
	[ $((now - set_to)) -ge 90000 ] && [ $((now - set_to)) -lt 90060 ] || fail "set to $set_to"
	;;
clock-attack)
	# plain HTTP gives a false time and HTTPS never answers
	touch /fake/no-https
	echo 900000 > /fake/clock-off
	old_identity
	boot
	wait_for 'Running.'
	set_to="$(tail -n 1 /fake/date.log | sed 's/.*@//')"
	now="$(date +%s)"
	[ $((now - set_to)) -lt 60 ] && [ $((now - set_to)) -ge 0 ] || fail "left at $set_to"
	;;
clock-right)
	old_identity
	boot
	wait_for 'Running.'
	[ ! -e /fake/date.log ] || fail "set a clock that was right"
	;;
bad-download)
	touch /fake/bad-download
	old_identity
	boot
	wait_for 'wrong SHA-256'
	[ ! -e /data/defined/dnclient ] || fail "kept the damaged file"
	wait_for 'Running.'
	;;
starts-again)
	old_identity
	boot
	wait_for 'Running.'
	kill -9 "$(dnclient_pid)"
	wait_for 'dnclient stopped.'
	wait_for 'Running.'
	[ "$(count run)" = 2 ] || fail "started $(count run) times"
	;;
no-tunnel)
	touch /fake/no-tunnel
	old_identity
	boot
	wait_for 'no tunnel'
	rm /fake/no-tunnel
	wait_for 'Running.'
	;;
power-off)
	old_identity
	boot
	wait_for 'Running.'
	touch /run/baseos-shutting-down
	kill "$(dnclient_pid)"
	sleep 5
	[ "$(count run)" = 1 ] || fail "started dnclient at power-off"
	! kill -0 "$BOOT" 2>/dev/null || fail "boot.sh still runs"
	;;
another-dnclient)
	old_identity
	mkdir -p /other
	/fake/dnclient run -config /other &
	sleep 1
	boot
	wait_for 'Another dnclient runs already.'
	[ "$(count run)" = 1 ] || fail "started a second one"
	;;
one-only)
	old_identity
	boot
	wait_for 'Running.'
	timeout 10 sh /boot.sh | grep -qx 'already running' || fail "a second one ran"
	;;
big-log)
	old_identity
	boot
	wait_for 'Running.'
	head -c 2000000 /dev/zero >> /run/dnclient/log
	sleep 3
	[ "$(stat -c %s /run/dnclient/log)" -lt 1000 ] || fail "the log was not cut"
	[ "$(stat -c %s /run/dnclient/log.old)" = 262144 ] || fail "the end of the log is gone"
	;;
*) fail "no case $1" ;;
esac
