# How it works

This page is for when you want to know what `boot.sh` does, or when you must find out why it did not work. To set it up, see the [README](../README.md).

## What boot.sh does

omega-zero runs `Config/boot.sh` as root, in the background, once a boot. At each boot the script does these steps:

1. **Checks.** It stops if there is no identity and no code, if `/data` is not a real disk, or if the kernel has no TUN.
2. **Wi-Fi and clock.** It waits for Wi-Fi. Then it compares the clock with the time that `api.defined.net` gives, and sets the clock if it is more than a minute off. Nebula needs a correct clock, and BaseOS leaves NTP off by default.
3. **Download.** It downloads `dnclient` (linux-arm64) from Defined Networking to `/data/defined/`, if this version is not there. The version and its SHA-256 are fixed in `boot.sh`. If an update does not work, the old version is used. If another `dnclient` runs already, `boot.sh` stops here.
4. **Enroll.** If `Config/dnclient-code.txt` is there, it starts `dnclient`, enrolls with the code, then deletes the file. A code is tried once a boot. If it fails, the file stays, and the status says why.
5. **Keep running.** It starts `dnclient` again if it exits, or if it has no tunnel for five minutes.
6. **Status.** It writes the result to `Config/dnclient-status.txt`.

## Where the files are

| Path | What |
| --- | --- |
| `/mnt/sdcard/Config/boot.sh` | the script |
| `/mnt/sdcard/Config/dnclient-code.txt` | the enrollment code, deleted when it has worked |
| `/mnt/sdcard/Config/dnclient-status.txt` | the last status, with its time and the `dnclient` version |
| `/data/defined/dnclient` | the downloaded program |
| `/data/defined/state` | the host's private key and config |
| `/data/defined/state.bak-<date>` | the identity from before you enrolled again |
| `/run/omega-boot/log` | the log of `boot.sh`, in RAM |
| `/run/dnclient/log` | the log of `dnclient`, in RAM |

Both logs are in RAM, so a restart clears them. To read them:

```sh
ssh root@<host> 'cat /run/omega-boot/log /run/dnclient/log'
```

## The private key

The key and config are in `/data/defined/state`. `/data` is an ext4 partition of the BaseOS card, not the FAT one that every computer opens. But it is not encrypted: whoever has the card can read the key. If you lose the card, block the host in the admin panel.

An update of BaseOS or of omega-zero does not replace `/data` or `Config/`. An update with this installed is not tested yet. A full BaseOS image written to the card again can clear `/data`; then you must enroll again.

## Enroll again

When you enroll with a new code, the old identity is kept beside the new one as `state.bak-<date>`. It is of use only if the new code was for another host: a new code for the same host ends the old keys.

## Updates

`dnclient` does not update itself on Linux. Each release of `boot.sh` has one `dnclient` version and its SHA-256 fixed in it. The SHA-256 is not read from the server: a sum from the same server as the file proves only that the download is whole.

## You already have a Config/boot.sh

omega-zero runs one file. Keep yours, copy this repo's script to `Config/dnclient.sh` instead, and add these lines to yours:

```sh
tr -d '\r' < /mnt/sdcard/Config/dnclient.sh > /run/dnclient.sh
sh /run/dnclient.sh > /run/dnclient-boot.log 2>&1 &
```

They run a copy in RAM, as omega-zero does, so that the script does not hold the card. The log of the script is then `/run/dnclient-boot.log`.

If your script starts a `dnclient` of its own, take that out first. An identity that is already in `/data/defined/state` is used as it is.

## Devices

The script needs Wi-Fi and a kernel with TUN. The RG28XX has no Wi-Fi. The RG SP, RG34XX and RG34XXSP have TUN; the others are not checked. Tested on a handheld: none yet.
