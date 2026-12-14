# Install

**If you have `modus-usb.img`, go to [Check the development kit](#check-the-development-kit).** The release signature and certificate instructions apply only to published images.

This guide says how to get the disk image of a release, how to verify it, how to write it to a USB key, and how to set the firmware of a machine to start it. The terms are in `docs/glossary/trusted_boot.md` and `docs/glossary/project.md`.

**For whom.** A principal who starts the system on a real machine, with no build of their own.

**Read before.** `TRUSTED_BOOT.md`, "1. The claims": what the start proves.

**The map of this guide.** "1. The files of a release" names the files. "2. Verify the files" checks them, with the tool or with OpenSSL. "3. Write the USB key" copies the image. "4. Start with Secure Boot" enrols the certificate. "5. Start with Secure Boot off" says what that loses. "6. A new release" says what changes at an update.

The system runs on x86-64 with UEFI firmware. It is tested on QEMU with virtio devices, a UEFI firmware and a TPM, and not on a real machine. Its disk and network services drive virtio devices: a machine with no such device has no data disk and no network in the system.

## 1. The files of a release

Each release from the first one that the release signing key signed publishes three files under its tag `v<release number>`, on the releases of the repository. The site names them in its section "Download", on the home and on the page of the releases.

| File | What it is |
|---|---|
| `modus-<release number>-x86_64.img.zst` | The disk image, compressed with zstd: a GPT disk with one EFI system partition, which holds the boot program and the debug image |
| `SHA256SUMS.txt` | The checksum list: the SHA-256 of the compressed image, in the form of `sha256sum` |
| `SHA256SUMS.txt.sig` | The release signature of the checksum list, by the release signing key |

The site also publishes two public files of the publisher of the system:

| File | What it is |
|---|---|
| `release_signing_key.public`, `release_signing_key.pem` | The public key of the release signing key: base64url, and PEM for OpenSSL. The repository holds it as `resources/keys/release_signing_key.public` |
| `firmware_signing_key.cer`, `firmware_signing_key.crt` | The certificate of the firmware signing key, in DER and in PEM: the certificate to enrol for Secure Boot. The repository holds it as `resources/keys/firmware_signing_key.crt` |

The image is the system that the publisher of the system signed with their keys. It is never a volume of a test: `modustool release image` refuses the test keys and every boot image of a test. Its pointer theme is the theme of the system: the image holds no Posy theme, whose license allows no public download (`POINTERS.md`, "7. The place of the Posy theme").

## 2. Verify the files

Verify before you write the USB key. A file that does not verify did not come from the publisher of the system, or changed on the way: do not use it.

### With the tool

In a copy of the repository, with the three files in one folder:

```sh
nix develop -c modustool verify modus-0.93.0-x86_64.img.zst SHA256SUMS.txt
```

The build embeds `resources/keys/release_signing_key.public` in the tool. The tool verifies the signature of `SHA256SUMS.txt` before it reads the image. Keep the original file name. The tool checks the name and the SHA-256 of the compressed image. On success, it exits with status 0.

### With OpenSSL and sha256sum

The release signature is an Ed25519 signature of two parts: the release signature context, the bytes `modus release checksums 1` and an end of line, then the bytes of `SHA256SUMS.txt`. OpenSSL 3 verifies an Ed25519 signature of a whole file, so the first step makes that file. The signature file is base64url with no padding, so the second step adds the padding before the decoder of coreutils reads it.

The steps need OpenSSL 3.0 or later: an older OpenSSL, and the LibreSSL of macOS, have no `pkeyutl -rawin` for Ed25519. On Linux, `basenc` and `sha256sum` are in GNU coreutils 8.31 or later.

With the three files and `release_signing_key.pem` in one folder, on Linux:

```sh
printf 'modus release checksums 1\n' > signed_message
cat SHA256SUMS.txt >> signed_message
printf '%s==' "$(cat SHA256SUMS.txt.sig)" | basenc --base64url -d > signature.bin
openssl pkeyutl -verify -pubin -inkey release_signing_key.pem -rawin -in signed_message -sigfile signature.bin
sha256sum -c SHA256SUMS.txt
```

On macOS, with OpenSSL 3 (for example from Homebrew) first on the path, the decode changes the two characters of base64url to those of base64, and `shasum` checks the hash:

```sh
printf 'modus release checksums 1\n' > signed_message
cat SHA256SUMS.txt >> signed_message
printf '%s==' "$(tr '_-' '/+' < SHA256SUMS.txt.sig)" | base64 -D > signature.bin
openssl pkeyutl -verify -pubin -inkey release_signing_key.pem -rawin -in signed_message -sigfile signature.bin
shasum -a 256 -c SHA256SUMS.txt
```

OpenSSL prints `Signature Verified Successfully`, and `sha256sum` or `shasum` prints the name of the image and `OK`. A verification of `SHA256SUMS.txt` alone, with no context, fails: the signed message starts with the context.

Take `release_signing_key.pem` from a source that you trust apart from the server of the files: the repository, or the site. A key from the same server as a changed image proves nothing.

## 3. Write the USB key

The write replaces all the data of the USB key.

1. Decompress the image:

   ```sh
   zstd -d modus-0.93.0-x86_64.img.zst
   ```

2. Find the device of the USB key. Run `lsblk` before and after you plug it in: the new disk is the key, for example `/dev/sdX`. Do not take a partition (`/dev/sdX1`): take the whole disk.

3. Check the image size with `stat -c %s modus-0.93.0-x86_64.img`. The key must hold at least this many bytes.

4. Write the image, and wait for the end of the write:

   ```sh
   sudo dd if=modus-0.93.0-x86_64.img of=/dev/sdX bs=4M conv=fsync status=progress
   sync
   ```

## 4. Start with Secure Boot

With Secure Boot on, the firmware verifies the boot program with the certificates of its variable `db` before it runs it. The boot program of a release is signed with the firmware signing key of the publisher of the system. So the firmware starts it only after a principal present at the machine enrolled the certificate of that key.

1. Copy `firmware_signing_key.cer` to a USB key with a FAT file system that the firmware reads. The USB key of the system works too: its partition is FAT32.
2. Open the setup of the firmware, at the start of the machine. Its key and its menus depend on the machine.
3. Find the settings of Secure Boot. Set the mode of the keys to the custom mode, if the firmware asks for it.
4. Add the certificate to `db`: a menu such as "Append key", "Enroll signature" or "Add to db", from the file `firmware_signing_key.cer`. Some firmware reads only PEM: then take `firmware_signing_key.crt`.
5. Turn Secure Boot on, save, and start from the USB key of the system.

The boot display then says "verified by: the firmware (Secure Boot), then the boot program".

**The certificates of the vendor.** Step 4 adds the certificate and keeps the other certificates of `db`. So the firmware also starts each boot program that a certificate of the vendor verifies (`TRUSTED_BOOT.md`, "Layer 3: Secure Boot"). A firmware can take the certificate as its only entry of `db`, with the platform key and the key exchange key, as the test machine does. On some machines a device of the machine, such as a graphics card, has firmware that the certificates of the vendor sign: with them removed from `db`, the firmware does not run it, and the screen can stay dark. Remove them only on a machine whose vendor says that it works with no such certificate.

**The machine key.** With Secure Boot on, `machine_seal()` in the console seals the machine key to the TPM, to this system and to this state of Secure Boot (`PRINCIPALS.md`, "The machine key sealed by the TPM"). Keep the recovery key that the window of `unlock` shows.

## 5. Start with Secure Boot off

The firmware starts the boot program with no check. The boot program still checks the signature of the system description and the hash of each file before the kernel starts (`TRUSTED_BOOT.md`, "Layer 1: the signed system description").

What that loses:

- **The check of the boot program.** Anyone who can write the USB key can replace the boot program, its public key and its checks. The boot display says "verified by the boot program, which the firmware did not verify".
- **The seal of the machine key.** The root service refuses `machine_seal()` with Secure Boot off: a replaced boot program could extend PCR 11 with the hash of a correct system description, and a seal would trust it. The disk grants of principal 0 then last across a restart only with a machine passphrase, typed at each start; with none, they last until the machine stops (`PRINCIPALS.md`, "Principal 0 and its machine passphrase").

### Desktop installer

Run `start("installer")` to check whether the installer has a destination disk.
The current desktop grants it no disk. The window explains why installation cannot start.
Use the host tool to prepare a disk image.

For NVMe storage, use a disk with 512-byte sectors and a dedicated modus store partition (`GUID_MODUS_STORE`).
The block service checks the protective MBR and both GPT copies before it accepts requests.
If the check fails or the partition holds less than one 4 KiB block, the service stops.
It never uses the entire NVMe disk as the store.

### USB rehearsal

Build the development image with `nix develop -c modustool machine usb --debug --jobs=2`.
The command writes `build/tool/work/machine/usb/modus-usb.img`.
It verifies both GPT tables and compares the EFI partition with the desktop volume.
OVMF boots the image twice. The second run also checks that root excludes a writable disk at PCI 00:10.0.

This image uses the test signing key. It requires Secure Boot off.
The signed `no_block_devices` resource prevents root from granting block devices.
The boot program can add `modus (rescue)` to the firmware boot menu.
This changes UEFI variables. The development image is for a local test only.

Before the first physical test, record the devices of the target machine.
On the build host, build the standalone tool:

```sh
nix develop -c formula build tools/modustool/build.fm --threads 2 --out build/tool
```

After both virtual boots pass, create a USB kit for the Acer Swift 3 SF314-54.
Choose a new directory for each tested revision. For example:

```sh
build/tool/modustool usb-kit create build/acer-sf314-54-$(git rev-parse --short HEAD)
```

The command copies the existing image, `build/tool/modustool` and `docs/INSTALL.md`.
It writes `SHA256SUMS` and checks each copy against the source checksum.
Use forward slashes in directory paths for both commands.
Creation refuses missing inputs and existing directories. If a copy or check fails,
the tool removes its own outputs and the directory if empty. It never writes to a USB device.
The list checks local copies only. It has no release signature.

### Check the development kit

Copy the directory to the target. On the installed x86-64 Linux system, open the directory and run:

```sh
chmod +x ./modustool
./modustool usb-kit check .
```

If the check succeeds, record the devices:

```sh
./modustool hardware > hardware.txt
```

The command needs neither root nor Nix on the target. Check its exit status.
If it cannot list a bus, it names the missing directory and returns a nonzero status.
Keep the report with the boot observations. Compare the input bus and the ACPI paths
with the actual keyboard response after the firmware hands control to modus.

In `[input]`, check the keyboard's `id/bustype` and `parent_driver`.
Linux reports `0011` for i8042, `0003` for USB and `0018` for I²C.
Compare them with `[serio]`, `[usb]` and `[i2c]`.
`letters_enter=true` means the interface advertises all 26 letter keys and Enter.
A USB receiver can advertise these keys even without a keyboard attached.
In `[connector]`, record which output Linux enabled.
Use `[framebuffer]` for the Linux framebuffer size and depth.
The firmware can select another mode.
If Linux does not expose an optional subsystem, its section says `unavailable`.

### Write and verify the development key

The write replaces all data on the USB key. Leave the internal disk mounted as usual.

1. Before you insert the key, run `lsblk -bp -o NAME,TYPE,TRAN,SIZE,MOUNTPOINTS`.
2. Insert the key. Run the same command again.
3. Identify the new USB disk by its capacity. If the device is ambiguous, stop.
4. Unmount each mounted partition on the key.
5. Check the image size with `stat -c %s modus-usb.img`. The key must hold at least this many bytes.
6. Replace `/dev/sdX` below with the whole USB disk, never a partition. Run the commands from the kit directory.

```sh
sudo dd if=modus-usb.img of=/dev/sdX bs=4M conv=fsync status=progress
```

If the write succeeds, unplug the key. Insert it again and identify the disk again.
Its device name can change. Unmount any partitions that Linux mounted on the key.
Replace `/dev/sdX` with the current device name. Compare exactly the bytes of the image:

```sh
sudo cmp -n "$(stat -c %s modus-usb.img)" modus-usb.img /dev/sdX
```

If `cmp` returns a nonzero status, stop. A successful comparison produces no output.

### Prepare the Intel 7265 firmware

For PCI `8086:095a` with subsystem `8086:5010`, prepare both firmware
images. The two variants share the PCI identifiers. Only the register
`CSR_HW_REV` distinguishes the variants on this laptop.

Use the uncompressed files from `linux-firmware` (tested with 20261124).
Give a new output path. Check the bundle after copying it.

```sh
modustool hardware intel7265 iwlwifi-7265-17.ucode iwlwifi-7265D-29.ucode acer-7265.bundle
modustool hardware check-intel7265 acer-7265.bundle
```

The commands verify both BLAKE3 hashes and decode the initialization
and runtime sections. The bundle occupies 2,216,932 bytes.

To test both firmware images on the simulated adapter, run:

```sh
nix develop -c modustool hardware simulate-intel7265 acer-7265.bundle
```

The simulator compares each DMA transfer with the selected firmware.
It reads commands from the PCI transmit descriptors and writes replies
to the receive ring. It supplies the adapter identity, calibration records
and ALIVE notifications.
The driver must stop INIT, load the runtime firmware and restore all seven
records. The simulator checks the antenna selection and the calibration
triggers for each stage. It does not execute the Intel code or measure a radio.

The runtime firmware stays active for three passive scans. The first finds
two simulated access points with the same name on channels 6 and 36.
The driver refuses the protected access point on channel 6. The second
scan finds nothing on channel 11 and clears the previous selection.

The third scan selects the access point on channel 36 by BSSID.
Each firmware variant starts on an open network. The other runs use
WPA2-Personal with CCMP for the data, refusal and local network tests.
The adapter starts with no channel or station. The driver uses the beacon
interval, channel and BSSID from the scan and the local address from NVM.
It binds the managed interface to the channel and adds the access point
as station 0. Check that the output includes `channel 36, station 0`.

The driver sends authentication and association requests through PCI
queue 5. The simulated adapter reads each descriptor and passes the
frame to the access point. The driver must receive both a successful
transmit completion and a reply from the access point. The simulator
reverses their order for the second frame.

For each firmware variant, check all four results:

- Open: look for `2 management TX descriptors` and `open association AID 42`.
- WPA2: look for `4 EAPOL-Key messages`, `2 keys installed`,
  `2 uplink frames (82 bytes)`, `4 downlink frames (164 bytes)`,
  `4 MIC refusals` and `4 replay refusals`.
- DHCP: look for `DHCP bound 192.0.2.42/24` and `damaged and unrelated ACKs refused`.
- Local traffic: look for `ARP resolved 192.0.2.1` and `2 ICMP replies`.

The WPA2 test uses a public test key and fixed test nonces. The simulated
access point compares both station messages with independent reference
bytes. After the fourth transmission completes, the driver installs the
pairwise and group keys. Both commands must succeed before the driver
reports association.

The station sends the same 41 bytes twice with different packet numbers.
The simulated controller encrypts each frame with CCMP. The simulator
checks both ciphertexts and authentication tags against independent
reference values. The access point verifies and decrypts both frames.
Both runs keep the runtime active until explicit stop.

The station receives two unicast frames and two broadcast frames.
Each key has its own packet counter. The test repeats old frames and
alters the encrypted data or its message integrity code (MIC).
The station rejects all eight frames without changing the output or
either counter.

The DHCP test starts a new protected association. The network service's
DHCP client sends DISCOVER and REQUEST through the simulated radio.
The access point returns OFFER and ACK in encrypted broadcast frames.
The client accepts a one-hour lease with router `192.0.2.1` and DNS
server `192.0.2.53`. A damaged ACK or an ACK for another transaction
leaves the client without an address.

The station keeps the same association and frame ring after DHCP.
It resolves the router's hardware address and verifies two ICMP echo
replies. The first carries 17 bytes. The second fills the IPv4 MTU.
The test rejects an ARP reply for another address and a damaged echo.

The lease exists only in the simulator.
On the Acer, the startup diagnostic stops before discovery or transmission.


To include the Intel startup diagnostic in the development image, run:

```sh
nix develop -c modustool machine usb acer-7265.bundle --debug --jobs=2
```

The builder checks the bundle again before signing the image. Without
the bundle argument, the image omits the diagnostic and the firmware.
The virtual USB boots test the image without an Intel adapter.

On the Acer, the service requires the matching PCI subsystem, a single
MSI message and an exclusive IOMMU domain. It checks the firmware again
before transferring INIT. The service reads the adapter configuration,
collects calibration records and restores them after runtime startup.
Look for the `intel_wifi` fact that gives the API and the number of
restored records. The service stops the adapter after the test.
Physical startup on the Acer remains unverified.
This test does not associate with an access point.

### Use Wi-Fi without a data disk

Choose an access point that advertises WPA2-Personal with CCMP.
Use its exact SSID, BSSID and channel. For example:

```sh
nix develop -c modustool machine usb acer-7265.bundle lab 02:00:00:00:00:02 36 --release --jobs=2
```

The signed image contains the public network selection and both firmware
images. It gives no block device to the system. The virtual machine uses
a public test passphrase and checks that the console receives no text.

To enable SSH, append the OpenSSH Ed25519 public key for `status` after the channel.
To allow remote shutdown, append a second, distinct public key for `shutdown`.
Keep both private keys on the client.
See [the SSH server](NETWORK.md#the-ssh-server) for the address and host key.

On the laptop, check the network name in the Wi-Fi window.
Click the keyboard layout or press F2. Select a layout from the list.
Click **Show password** or press F3 to reveal the password.
Escape closes the list. With the list closed, Escape clears the field.
After submission, the window shows the connection stage or the reason the adapter stopped.
If the firmware stops, note the stage (INIT or runtime) and the message.
The Wi-Fi line distinguishes a command timeout from a queue or configuration problem.
During INIT, a timeout can identify a missing reply to a hardware or software
nonvolatile memory (NVM) read, antenna selection, or PHY configuration.
If the PHY reply arrived but the calibration completion did not, the window
reports that calibration did not finish. Copy the full message.
After an INIT command timeout, look below the USB line for the adapter error or command queue state.
The queue state shows the indices observed at the deadline. It does not identify the cause of the timeout.
The shared DMA group message on the USB line applies to the USB controller.
The USB line reports the controller and input services. It does not confirm
that a particular mouse is connected.
An IPv4 address confirms local configuration. It does not confirm Internet access.
Enter the passphrase on a local keyboard. Use 8 to 63 printable ASCII
characters. To skip Wi-Fi, leave the field empty and press Enter.
Only the derived key goes to the root service. It lasts for this boot.
The first network request starts association. The prompt does not
confirm that the access point accepted the key.

After you enter or skip the passphrase, check the principal and session.
The diskless image offers only Machine (principal 0). It has no named accounts.
Use Left or Right to select i3 Tiling or Modus Desktop.
Press Enter to continue. The choice lasts for this boot.

In i3 Tiling, tiled and floating windows with system-drawn titles have a
one-pixel outline on all four title edges. The bottom edge separates the
title from the window content. The outline follows focus and high contrast.
In tabbed and stacked layouts, the header shows the title and the window
content starts immediately below the headers. Floating windows can cover the
headers. Right-click an exposed header to open its window menu.

The login layout applies only to the password field.
On either desktop, click the keyboard code in the bar or press Super+Space.
Choose a layout with the mouse or use the arrow keys and press Enter.
Escape closes the menu without changing the layout.
Without a data disk, the choice lasts until shutdown.

On a mixed WPA2/WPA3 network, modus selects WPA2-PSK if the access
point offers PSK and SAE with CCMP for both unicast and group traffic.
Management frame protection must be optional. The driver rejects
WPA3-only networks and never retries a protected network as open.

### Build a Wi-Fi desktop

Use a machine with a persistent machine key. Prepare a profile with
`modus:wifi_profile.seal` and a fresh 24-byte nonce. The profile contains
the SSID, BSSID, channel and WPA2-Personal PMK. Use the machine key of
the target. Give the builder only the sealed record.

```sh
nix develop -c modustool machine wifi acer-7265.bundle profile.sealed --debug --jobs=2
```

The signed desktop includes the driver, firmware and sealed record.
QEMU checks desktop startup without an Intel adapter. The machine
authenticates the record after it opens its key. A missing key or a
damaged record prevents wireless startup. The service never switches
to an open network or to Ethernet.

On the first network request, the driver scans the selected channel.
Look for `the protected association is ready for network frames`.
The driver keeps the association while the network service holds it.
If the driver stops responding for five seconds, root revokes DMA.
A later request can start a new association.

### First boot on the Acer Swift 3 SF314-54

Connect a USB boot mouse directly to the laptop. Check motion and both buttons.
Unplug the mouse. Reconnect it to the same port and repeat the check.
Test a USB boot keyboard on a separate port. Repeat the test after disconnecting it while holding a letter.
The Intel `8086:9d2f` controller needs an isolated IOMMU group and firmware release. Physical operation on this model remains unverified.

Record the current Secure Boot setting. Disable Secure Boot for the test.
Select the USB key in the one-time boot menu.
Record the last visible boot step, then check whether the console appears.
If the console appears, move a USB mouse in both directions. Click inside the console twice.
If a transfer stops, unplug the mouse. Plug it in again.
A composite mouse can use a boot interface after its vendor interface.
Type `shutdown()`. Record the results for the pointer and keyboard separately.
Check that the power indicator goes out. A motionless screen alone does not confirm power loss.
If the firmware supplies no supported fixed ACPI S5 control, the kernel logs the reason and halts the processors on shutdown.
If the built-in controls do not respond, repeat the test with a USB boot keyboard and mouse on separate ports.

After the test, remove the key and restore the previous Secure Boot setting.
Confirm that Linux starts from the internal disk. Keep the report and the last visible boot step together.

The first virtual boot checks both USB devices with the PS/2 controller disabled.
The second checks PS/2. Neither test identifies the built-in devices of the laptop.

When both keyboards are connected, hold Shift on one and type on the other.
With Slow keys on, each keyboard measures its own holds. A wait for the
compositor does not count towards the hold threshold.

## 6. A new release

A new release is another system, with another measure in PCR 11. After a principal writes it to the USB key, the TPM does not release a machine key sealed to the release before it: the window of `unlock` asks for the recovery key once, and with Secure Boot on `unlock` seals the key again to the new system.

The certificate of the firmware signing key stays the same from release to release. The firmware needs a new certificate only when the publisher of the system replaces the firmware signing key (`TRUSTED_BOOT.md`, "Loss").

## 7. Test a desktop installation

Run `modustool machine install` to install a desktop on a fresh virtual disk.
The test grants one disk to the installer. The ordinary desktop and the USB test image do not grant any installation disk.

Select the disk with Space. Use the arrow keys to adjust the EFI partition.
Press Enter to review the disk name, size and partitions.
Press Space to confirm erasure. Press Enter to start the installation.
If you go back, review the disk again and confirm erasure again.

The installer checks the disk identifier, capacity and contents before writing.
It requires a blank disk. It flushes and reads back the boot files and both partition tables.
The host checks the installed files independently and starts the desktop twice using only this disk.
The second start reads an object written on the first start.
