# dnclient-omega-zero

Put your Anbernic handheld on a [Managed Nebula](https://www.defined.net/) network. You copy one script and one enrollment code to the SD card, restart the handheld, and it joins your network at every boot.

> **Not tested on a real handheld yet.** The script passes its tests in a container that has the same BusyBox as BaseOS.

## What you need

- An Anbernic H700 handheld with Wi-Fi, running [BaseOS](https://github.com/pvaibhav/BaseOS) and [andygeorge/omega-zero](https://github.com/andygeorge/omega-zero) 1.3.0-rc.3 or later. The original omega-zero does not run boot scripts, so this does nothing there.
- A [Defined Networking](https://admin.defined.net) account.
- Wi-Fi turned on in the handheld (START, then Network).

## Set it up

1. In the [admin panel](https://admin.defined.net), add a host, choose Linux, and copy the enrollment code. A code works one time, and it expires.
2. Download `boot.sh` from the newest [release](https://github.com/andygeorge/dnclient-omega-zero/releases).
3. Put both on the card. There are two ways to do this.

### Way 1: put the card in your computer

1. Turn the handheld off and put its card in your computer.
2. Copy `boot.sh` into the `Config` folder on the card.
3. In the same folder, make a text file named `dnclient-code.txt`. Paste the enrollment code into it and save.
4. Put the card back in the handheld and turn it on.

### Way 2: over SSH

The card stays in the handheld.

1. On the handheld, go to START, then Network, and set SSH to ON. Press Y on the SSH row. It shows the host name, the address and the password for `root`.
2. On your computer, open a terminal in the folder that has `boot.sh`, and run these three lines. Put the host name or the address from step 1 in the first one.

   ```sh
   H=root@<host name or address>
   ssh "$H" 'cat > /mnt/sdcard/Config/boot.sh' < boot.sh
   ssh "$H" 'cat > /mnt/sdcard/Config/dnclient-code.txt; sync'
   ```

   Each `ssh` line asks for the password. The last line then waits for you: paste the enrollment code, press Enter, then press Ctrl-D.
3. Turn the handheld off, then on again. Use the power button, not `reboot` over SSH: on some handhelds the Wi-Fi driver can make `reboot` hang.

The password is six random digits, which omega-zero made the first time it ran. If your password is still `root`, change it in `baseos.conf`.

## Did it work?

The first boot downloads `dnclient`, which is 27 MB, so it takes longer than the others. After that, the host shows as online in the admin panel.

The script writes what it is doing, in plain words, to `Config/dnclient-status.txt` on the card. When all is well, the file says `Running` and gives the handheld's Nebula address. When something is wrong, it says what, for example that Wi-Fi is off or that the code did not work.

You can read it over SSH too:

```sh
ssh "$H" 'cat /mnt/sdcard/Config/dnclient-status.txt'
```

If the enrollment fails, `dnclient-code.txt` stays on the card, and the status file says why. The script tries the code one time at each boot. A code can be used up by a try that failed, so if the same error comes back, put a new code in the file.

## Log in over Nebula (optional)

You can SSH to the handheld from anywhere on your Nebula network.

1. Put your SSH public keys in `Config/authorized_keys` on the card, one on each line. omega-zero gives them to `root` at each boot.
2. Set SSH to ON in the handheld (START, then Network).
3. In the admin panel, add a firewall rule that lets port 22 in to the handheld's role.

```sh
ssh root@<the handheld's Nebula address or name>
```

A key does not turn the password off. Every host that your firewall rule lets in can also try to guess the six digits. So let in only your own computer's role, and set a longer password in `baseos.conf`.

## Change things later

- **Enroll again.** Make a new `Config/dnclient-code.txt` with a new code, and restart the handheld.
- **Update dnclient.** Replace `Config/boot.sh` with the one from a newer release, and restart. `dnclient` does not update itself.
- **Remove.** Delete `Config/boot.sh`, restart the handheld, and delete the host in the admin panel. To delete the downloaded files too, run `rm -r /data/defined` over SSH.

## Good to know

- **If you lose the card, block the host in the admin panel.** The host's private key is on the card and it is not encrypted.
- **The script can set the handheld's clock.** Nebula needs a correct clock, so the script corrects it if it is more than a minute wrong. If you keep the clock wrong on purpose for a game, this changes it back.
- **A new BaseOS image can erase the enrollment.** An update keeps it. If you write a full image to the card again, you may have to enroll again.
- **Do you have a `Config/boot.sh` of your own already?** See [how to run both](docs/how-it-works.md#you-already-have-a-configbootsh).
- **Devices.** The RG28XX has no Wi-Fi, so it cannot use this. The RG SP, RG34XX and RG34XXSP have what the script needs. The other handhelds that omega-zero supports should work, but nobody has checked them.

## More

- [How it works](docs/how-it-works.md): what `boot.sh` does at each boot, where it keeps its files, and the logs.
- [Tests](docs/tests.md): how to run them.

## Not affiliated

This is a personal project. It is not a product of Defined Networking, and they give no support for it. `dnclient` is downloaded from Defined Networking and comes under their terms, not this repo's licence.

## Licence

See [LICENSE](LICENSE).
