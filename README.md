# dnclient-omega-zero

Put your Anbernic H700 handheld on a [Managed Nebula](https://www.defined.net/) network. No SSH, no cross-compile: copy two files to the SD card and boot.

For handhelds that run [BaseOS](https://github.com/pvaibhav/BaseOS) with [andygeorge/omega-zero](https://github.com/andygeorge/omega-zero) 1.3.0-rc.3 or later. Upstream omega-zero has no boot script, so this does nothing there.

> **Status: design.** The scripts are not in this repo yet. This page says what they will do.

## Enroll

1. In the [Defined Networking admin panel](https://admin.defined.net), add a host (Linux) and copy its enrollment code. The code works one time and expires.
2. Turn the handheld off and put its card in your computer.
3. Copy `boot.sh` from the newest [release](https://github.com/andygeorge/dnclient-omega-zero/releases) to `Config/boot.sh` on the card.
4. Make `Config/dnclient-code.txt` with the enrollment code as its only line.
5. Put the card back and boot. The handheld must be on Wi-Fi (START, Network).

About a minute later the host shows as online in the admin panel. `Config/dnclient-status.txt` on the card says what happened, for when it does not.

## What boot.sh does

omega-zero runs `Config/boot.sh` as root, in the background, once a boot. At each boot it:

1. Waits for Wi-Fi and for a correct clock.
2. Downloads `dnclient` (linux-arm64) from Defined Networking to `/data/defined/`, if it is not there, and checks its SHA-256.
3. If `Config/dnclient-code.txt` is there: enrolls with the code, then deletes the file.
4. Starts `dnclient`, and starts it again if it exits.
5. Writes the result to `Config/dnclient-status.txt`. The full log is `/run/omega-boot/log`, in RAM.

The host's private key and config stay in `/data/defined/state`, not on the card: the card is FAT, which any computer can read. `/data` and `Config/` are not replaced by an update of BaseOS or of omega-zero (an update with this installed: not tested yet).

## SSH over Nebula (optional)

Put your SSH public keys in `Config/authorized_keys`, one a line. omega-zero gives them to root at each boot. Then, with SSH set to ON under START, Network:

```sh
ssh root@<the host's Nebula IP or name>
```

Your network's firewall rules must let port 22 in to the handheld's role.

## Enroll again, or remove

- **Enroll again:** make a new `Config/dnclient-code.txt` and boot. The old identity is kept beside the new one as `state.bak-<date>`.
- **Remove:** delete `Config/boot.sh`, and delete the host in the admin panel. To take the files off too, `rm -r /data/defined` over SSH.

## You already have a Config/boot.sh

omega-zero runs one file. Keep yours, and copy this repo's script to `Config/dnclient.sh` instead; then add this line to yours:

```sh
sh /mnt/sdcard/Config/dnclient.sh &
```

## Devices

Any handheld omega-zero supports should work: they share one SoC, and BaseOS's kernel has TUN. Tested: none yet.

## Not affiliated

This is a personal project. It is not a product of Defined Networking, and it comes with no support from them. `dnclient` is downloaded from Defined Networking and is under their terms, not this repo's licence.

## Licence

See [LICENSE](LICENSE).
