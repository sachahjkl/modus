# Device services for the hardware of a real machine

Today each device service of the system drives one virtio device, or one fixed device of the test machine, at a fixed place of the bus ([`docs/ARCHITECTURE.md`](../../../docs/ARCHITECTURE.md), "U4. Device services"). A real machine has devices of many vendors, at places that the firmware chooses. This file records how a device service serves such a device: what it is, which handles it holds, how the root service chooses it and trusts it, what happens when it fails, and the devices that the system will never serve itself. Nothing of it is built.

The rules are [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "7. No drivers in the kernel, and fixed hardware first", and "5. Kernel off the data path". The mechanism of the kernel is [`docs/ARCHITECTURE.md`](../../../docs/ARCHITECTURE.md), "K5. Device grant and interrupts", and [../infrastructure/iommu.md](../infrastructure/iommu.md). The terms are in [`docs/glossary/running_code.md`](../../../docs/glossary/running_code.md), "Device service", and in [`docs/glossary/devices.md`](../../../docs/glossary/devices.md), "Class protocol".

## The term

The code that knows a device is a device service, whatever the vendor. Other systems call it a driver; the glossary keeps one term for one concept, so this file says "device service". The term "driver domain" stays: it names a guest that holds a driver of another system ([gpu_access.md](gpu_access.md)).

## The model: a translator between a vendor and a class

A device service is an ordinary process that translates. On one side it speaks the registers and the queues of the device of one vendor. On the other side it serves the class protocol of the device: the block ring for a disk, the frame ring for a network device, the input records for a keyboard and a pointer, the timed stream for sound ([timed_stream.md](timed_stream.md)), and the protocols still to write for a display and USB.

- No process but the device service sees the vendor. The storage service reads the block ring the same way for a virtio disk and for an NVMe disk.
- For virtio the translation is thin, because a virtio device is already a set of queues. For a device of a vendor it is thicker, and it stays in the one process.
- The class service (the storage service, the network service, the compositor) does not change when a device service of another vendor serves its class.

This is the "user-space translator" of property 7 in its general form.

## The handles of a device service

A device service holds the handles of its device and nothing else:

- the device memory of its registers (`Device_Create` of the kind `Memory`);
- its message interrupts (`Device_Create` of the kind `Message`);
- a budget of memory for its queues and its buffers, which it declares to the IOMMU with `Memory_Physical`, and the machine handle with the right Physical only;
- the ring of its class, which the root service connects to the class service.

It holds no network, no store, no surface and no grant of the principal. A device service that reads hostile data from its device can harm only its own process and the ring of its class.

## How the root service chooses a device service

The root service reads the bus, as today, and finds each device by its PCI identity: the vendor, the device, the class and the subclass. A table of identities gives, for each identity, the module of its device service, by hash. The root service starts that module with the handles above.

Trust follows the source of the module:

- **A device service of the boot image** is trusted by the signed system description, as each module of the boot image is. Its row in the table of identities is a part of the system description.
- **A device service from the disk** (a module of the store `module_files`, written by a third party) needs an explicit grant of a principal for that one device, in the disk grant table of the principal ([processes_from_a_disk.md](processes_from_a_disk.md)). The grant names the hash of the module and the identity and the place of the device. The name of a module gives nothing.

A device for which no row and no grant exist gets no device service. The root service writes one line that names its identity, and the device stays with no context entry in the IOMMU, so each of its accesses is refused.

## A device of a part of the system: the tablet

The virtio tablet is no device service of its own: the input service holds it beside the PS/2 controller, and writes its absolute reports into the one input ring that the compositor reads. A second process for it would need a second ring into the compositor, or a ring between two input processes, for one stream of pointer records.

- **One arming.** The root service arms the device of a device service and the tablet of the input service with one procedure, `device_arm` (`src/modules/system/root/devices.fm`): the message interrupt, page-granularity BAR sub-ranges excluding the MSI-X table and PBA pages (`pci.bar_split_excluding_msix`), a copy of the configuration, the memory of the queues, the machine with the right Physical only. A layout of slots says where each handle goes: the layout of package `pci` for a device service, the layout of `modus:contract/input_context` for the input service. The input service holds the PS/2 controller in slots 1 to 3, where a device service holds its interrupt, its queues and the machine, so those three take the slots 11 to 13; the configuration and the BARs stay at 4 to 10, where `driver:virtio` reads them. Both sides import the contract, so they cannot name two layouts.
- **The place and the class.** The root service gives the tablet only at its place, `pci.TABLET_DEVICE`, and only when the devices service classified a virtio input device there. Another device at that place, or a tablet at another place, gives the input service the PS/2 controller only.
- **The reset before the bus master.** `device_arm` writes the status 0 into the common configuration of each virtio device, and waits for it, before it turns the bus master on: a device that an earlier process held keeps the addresses of its queues in memory that is free now, and with its bus master on it would write there at its next event. A device that does not finish its reset is not armed.
- **Nothing in the context on a failure.** `device_arm` puts the grants into the context only once every handle exists; a failure turns the bus master off, frees the queues and closes what it made. A tablet that cannot be armed gives one line, and the input service starts with the PS/2 controller.
- **The stop.** The place of the input service then holds the device as the place of a device service does: its stop turns the bus master off before its queues are freed (`internal:root/device_stop`), and the devices service releases its binding. The start policy starts the input service again after a stop that is no refusal, at most 3 times in each minute ([supervision.md](supervision.md), "The input service restarts alone"). With no PS/2 controller and a tablet, the input service goes on with the tablet; with neither, it stops with a refusal.

Refused: a device service `tablet` with its own ring (above); the bus master left off for the new holder to turn on, since only the root service writes the configuration space ([../api/root_service_split.md](../api/root_service_split.md), "The configuration space stays in the core"); a reset by the new holder alone, since the device can write between the bus master and that reset.

## No IOMMU, no third party

With no IOMMU, a device reaches all memory, and the process that drives it holds the whole machine (property 7). So on a machine with no IOMMU, or for a device that no remapping unit covers, the root service refuses each device service from the disk, with one line. A device service of the boot image still starts there, because the publisher of the system signed it; that is the state of today.

## A device service that fails

A device service that stops is started again by the root service. The class service keeps its side of the ring and its own state, and takes the ring back from the new device service. For the block ring, the storage service sends again each request that had no completion; for the frame ring, a lost frame is a loss that the protocols above already accept.

Before calling `Process_Stop` on any device service, the root service clears PCI Bus Master on its device (`started_process_stop` and `internal:root/device_stop`), so the device makes no access to memory between the stop of its service and the reap, also on a machine with no IOMMU. When a device service stops on its own, `driver_end` turns Bus Master off at the reap, runs PCIe Function-Level Reset (`pci.flr_execute`) if the device is FLR-capable, and then closes its queue memory. The kernel already ends the device domain of a stopped device service before its handles close ([../infrastructure/iommu.md](../infrastructure/iommu.md)). Bounded exponential restart backoff (`device_stop.Restart_Backoff`) prevents repeated crashes from storming the root service. The new device service asks the device for a reset before it uses it. A device that does not reset is left with no service, with one line.

## Firmware blobs

Many devices need a firmware blob that the device service sends to the device at its start. A blob is a resource, named by its hash: in the boot image for a device service of the boot image, or in the store `module_files` beside its module for a device service from the disk, under the same grant. The device service receives it read-only and sends it to the device. The system never runs it on the processor.

## A driver domain for the devices that the system will never serve

Some devices have no public description, or a driver of a size that the project will never write: a GPU, a Wi-Fi card. For them, a driver domain runs Linux in a guest, with the device passed to the guest through the IOMMU, and with a small translator that serves the class protocol of the device to the system. Processes of the system see the class protocol only; they never see the guest. The form for the GPU is in [gpu_access.md](gpu_access.md); the guest is in [guest.md](guest.md) and [foreign_systems.md](foreign_systems.md).

## USB

USB adds one level. The device service of the xHCI controller owns the controller and the bus. For each USB device that it finds, it gives one handle to a class device service: the USB keyboard, the USB disk. That handle reaches the endpoints of that one USB device, and no other device of the bus. The class device service then serves its class protocol, as above. A grant for a USB device names that device, and the line of property 20 holds: a USB device is a device queue behind a grant.

## Intel xHCI at startup

For 8086:9d2f, require the xHCI class and an isolated BAR0 requester
even for the boot image. Refuse a missing domain, an unknown group or
a shared group before enabling bus mastering. The firmware can leave
old rings behind. Read the existing 64 KiB BAR0 without a size probe.
Request OS ownership through USB Legacy Support. Wait for firmware
release and halt the controller before changing PCI bus mastering.
Never force the BIOS semaphore. Keep the PCI MSI registers in root.
Use one message from the kernel for BAR0. MSI has no vector table in
BAR0. Do not treat a broken MSI-X capability as MSI.

Check the last byte of both the queue and scratchpad ranges against
AC64 before programming DMA. Full-speed EP0 starts at eight bytes.
Read only the first packet, then use Evaluate Context for a larger
packet size before requesting the complete device descriptor.

Internal USB devices can precede the external mouse. Size the Intel
queue grant for one slot per root port, up to MaxSlots. Each slot
needs a page in addition to the four shared pages. Keep slot metadata
outside DMA memory. After reset, allow the controller and USB devices
their recovery intervals before reading registers or addressing a port.

The boot scan cannot handle replacement. A port change needs grant
revocation, retirement of pending transfers and slots, a new enumeration
and HID rebinding. Otherwise an old grant can reach a new device.

## Root port lifetime

The host owns the topology. A port change wakes it even when a command
or control transfer consumed the event. The connection change bit remains
set across a quick unplug and replug. A connected bit alone cannot prove
that the device is still the same.

Revoke the old grants before disabling a slot. Consume the completion of
Disable Slot before reusing its DMA memory. If the command fails, stop
the controller. Keep DMA storage indexed by hardware slot and compact
only the public list of devices. Other devices keep their queues.

After a connection change, wait for the USB debounce interval on that
port without delaying other endpoints. Restart the interval on another
change. The public list has a generation, not just a count. Opening a
grant requires the generation of the observed device. The HID service
releases held keys and buttons when it loses the grant and binds missing
devices again, including when none existed at startup.

## USB keyboard and mouse input

A composite device can put vendor controls before its boot mouse.
Select the first active boot interface with an interrupt IN endpoint.
Keep only endpoints from that interface. Mixing endpoints across
interfaces can send the boot driver reports from the wrong function.

A failed interrupt transfer must reach the class driver. A halted
endpoint cannot accept another transfer until the controller releases
the halt. Report controller isolation and firmware handoff separately
from a stopped input service. The local boot card can report these
failures without granting hardware access or exposing input reports.

Bind one boot keyboard and one boot mouse on separate USB devices.
The host advertises one interface per device. Keep a separate grant and
interrupt endpoint for each. Poll both before deciding to sleep so a
stream of motion cannot starve the keyboard. Read the initial state
before arming the interrupt endpoint to avoid replaying an older report.
For GET_REPORT, keep the data stage byte count until the status stage
succeeds. Padding a truncated report can invent a button or key change.

Use the device kind as the ring record kind. A keyboard record carries
the usage, acquisition time and action. One mouse record carries the
button mask and the signed X, Y and wheel bytes. Splitting motion and
buttons can move a drag to the wrong position. Never log input contents.
Reserve room before consuming either kind. Combine button states only
as each source publishes a packet. Motion from another device must
not end a drag. The compositor reads the same three button bits from
relative and absolute records, including a USB middle button held
during tablet motion.

A completed interrupt transfer belongs to the class service until it
reads the report. Queue the next transfer only after copying the pending
report. Otherwise two completions before one poll replace a key press
with its release. The endpoint then limits delivery to the consumer's
capacity without dropping reports inside the driver.

The removable desktop includes the xHCI and HID services. Test the USB
keyboard on a machine without an i8042 controller. A second boot keeps
the PS/2 keyboard and the test disk. The firmware reads the USB drive,
but the desktop receives no block device.

Keep the compositor input ring single-writer. The root service maps
a separate ring between the HID service and the input service. The
HID service sends boot keyboard transitions, never characters. The
input service translates the usage to a physical key and applies the
same layout, accents and accessibility settings as for PS/2. Neither
service logs key values. A full ring stops consumption before another
transition. A PS/2 prefix belongs only to its own byte stream.

Alternate one USB record and one controller byte when both wait.
Keep the turn across a full output ring. Use one settings snapshot for
the space check and the translation: enabling slow keys between them
can otherwise add a release that does not fit. Track each modifier by
side and keyboard. Only the last release ends a shared modifier, so
an overlapping press cannot clear Shift or latch it early.

Slow keys measures each hold on its own keyboard. Stamp every transition
in a USB report with the same acquisition time before waiting for room.
PS/2 has no timestamps. When output stalls, use the start of the stall
for queued controller bytes until the controller drains. This can shorten
a hold, but a wait for the compositor cannot turn a tap into a hold.

## The refused forms

| Form | Why refused |
|---|---|
| A device service that holds more than its device (a store for its settings, the network for updates) | A fault in the code that reads the device then reaches that grant. A setting comes in its context; an update is a new module by hash |
| A device service that finds its device itself on the bus | The root service alone holds the configuration ports. A device service that reads the bus could take a device of another service |
| A device service from the disk on a machine with no IOMMU | It holds the whole machine by DMA |
| A device service from the disk trusted by its name or by a signature of its author | A name gives nothing in this system. The grant of a principal names the hash and the device |
| A firmware blob run on the processor, or a blob with no hash | A blob is data for the device. Its identity is its hash, as for a module |
| A Linux driver loaded into a process of the system, with a layer of its kernel interface | It brings the kernel interface of Linux into the system. A whole Linux in a driver domain keeps that interface inside the guest |
| One USB device service for every USB device | A fault in the code of one class reaches the devices of every class |

## The kernel-to-driver capability boundary

Over existing `Device_Create`, `Memory_Physical`, `Write_Combining`, and IOMMU primitives, four capabilities close the remaining real-hardware gaps:

1. **Page-granularity BAR sub-range grants.** A BAR that holds both device registers and the MSI-X table or PBA is mapped to the device service with the MSI-X table and PBA pages excluded. Real NVMe, NIC, and GPU controllers sharing BAR0 with MSI-X then run without allowing the driver to forge interrupt vectors.
2. **Hardware IOMMU group as the atomic isolation boundary.** The kernel models the hardware IOMMU group (not only an individual PCIe bus/device/function) as the isolation boundary:
   - Devices in dedicated IOMMU groups each receive an isolated IOMMU domain and a dedicated user-space device service principal.
   - Devices that share one hardware IOMMU group (for example behind a chipset switch that lacks ACS isolation) cannot be isolated from each other by DMA hardware. An explicit `Iommu_Group` capability grant records that constraint: either one combined chipset device service owns the group, or policy explicitly grants sibling principals shared membership in that group with shared trust recorded in policy and never silently faked.
3. **Strict teardown and Function-Level Reset (FLR).** On stop, crash, or live revocation, the root service clears PCI Bus Master, the kernel tears down the IOMMU domain, and the root service runs PCI Function-Level Reset (FLR) before freeing DMA memory or re-arming. Repeated failures apply bounded restart backoff.
4. **Hard gate for disk device services.** Zero third-party or disk device services start unless an active IOMMU unit covers the device's IOMMU group.

## Principal device grants and live revocation

A principal declares a device binding (`Device_Grant`) in its plan or through the `grants` window:

- Matches PCI identity `(vendor, device, class, subclass, revision)` with an optional bus-location pin.
- Binds that identity to a module BLAKE3 hash (from `module_files` or a lexicon) and read-only firmware blob hashes passed in `Context`.
- Every active `Device_Grant` is visible and revocable in `grants`. Live revocation clears Bus Master, tears down the IOMMU domain, runs FLR, and stops the device service immediately.

## Pure state-machine driver architecture and verification harness

Every real-hardware device service splits cleanly into two layers:

1. **Pure freestanding hardware state machine.** Holds structured register offsets, bitfields, command/completion descriptor rings, error handling, and reset logic over abstract `Register_IO` and `DMA` interfaces with zero syscalls, housed in dedicated driver packages under `src/library`.
2. **Thin Modus capability and class-ring adapter.** Maps the BAR sub-ranges, binds interrupts, declares DMA buffers via `Memory_Physical`, and bridges the pure state machine onto its class protocol (`block`, `frame`, `input`, `timed_stream`, `display`, `usb`, `gpu`).

This split enables a repeatable verification harness for every driver port:

- **Host fuzzing and fault-injection replay** directly over the pure state machine: malformed completion entries, `0xFFFF_FFFF` surprise-unplug register reads, timeouts, and reset sequences.
- **QEMU emulated hardware suites** (`nvme`, `xhci`, `igb`/`e1000e`, `virtio-gpu`) run with `-trace` and strict zero-IOMMU-fault assertions.

## First boot target: Acer Swift 3 SF314-54

The first physical test answers whether the firmware can start the release
image and hand the display to the desktop. It must not depend on a working
internal disk driver. Boot from removable media with no grant to write the
internal disk. Show progress on the firmware framebuffer: a laptop can lack
a serial console. A visible desktop and an accepted keystroke are separate
observations. A missing input device must not hide a successful display test.

The model name identifies the test machine, not its devices. Match the PCI,
USB and ACPI inventory of this unit before selecting drivers. In particular,
a firmware keyboard does not prove that the system can read the keyboard
after it leaves firmware services.

The installed Linux system can report this inventory before the first
boot. A standalone host command reads sysfs directly. Its inputs are
the firmware model and version, PCI identifiers, USB interfaces, ACPI
paths and input bus identifiers. Keep device serial numbers, firmware
UUIDs and unrelated event fields out of the report. An unreadable bus
must be distinguishable from an empty bus.

Record the input parent's driver and the devices on serio and I²C.
The input name alone cannot tell an internal keyboard from a USB device.
Two interfaces of one receiver can even share a name and a driver.
Report whether each advertises the letter keys and Enter. This is a
capability, not proof of a physical keyboard: a dongle can advertise it.
An enabled Linux connector and the framebuffer size give a reference for
the screen test. Neither identifies the mode that UEFI will select.
Optional subsystems can be absent from a Linux build. Mark them as
unavailable instead of reporting an empty inventory.

The rehearsal uses a development volume in a single GPT EFI system
partition. It follows the release layout without using publisher keys.
The virtual machine sees the image through a read-only USB mass storage
device on xHCI. It has no data or scratch disk. A VirtIO boot drive can
hide a dependency on a block service that the laptop does not have.
The signed image carries a `no_block_devices` resource. Its presence
excludes block devices from the set that root can grant, even when a disk
occupies the usual data slot. This also covers a second classification
after a service restart. A second run attaches a writable test disk and
checks its contents after shutdown. The firmware rescue entry still
follows the start policy. It lives in UEFI variables, outside the disk.

The USB kit preserves the tested image. Rebuilding at packaging time
can change the bytes after the two boots. A new directory keeps earlier
observations tied to their files. Hash the inputs in a fixed order and
compare the copies with those hashes before reporting success. A check
on the laptop needs only the kit. The unsigned list detects copying
errors; it proves neither a successful boot nor the publisher's identity.
Reject backslashes before any file access. Linux treats them as ordinary
characters, but the path joiner can strip them. Create each output
exclusively so a write failure leaves no doubt about which files to remove.
On failure, remove only those outputs and the empty directory.

The console must open before the test sends a key. This separates failure
to reach the desktop from failure to accept input.

## I²C HID touchpad input

On the Acer, ACPI identifies the Synaptics touchpad (`06cb:cd41`) as
`I2C1.TPD1` (`SYN1B7F`). The controller is `00:15.1` (`8086:9d61`).
The seven-bit address is `0x2c` at 400 kHz. The HID `_DSM` returns
descriptor register `0x20`. The level interrupt is active low. Firmware
derives its pin from `GPDI` at initialization. The zero in the resource
template is a placeholder. These facts locate the device but do not
describe its report fields.

In touchpad mode, reports give absolute finger positions. A USB boot mouse
decoder reads relative bytes and cannot identify the finger that moved.
Use the report layout from the HID descriptor, not the laptop model.
The I²C length includes its own two bytes. Ignore transfer padding only
after checking that the declared report fits and matches the layout.

Keep the position and contact identifier for one confident finger.
A lift, a second finger or a change of identifier breaks the motion
baseline. Otherwise a finger placed elsewhere can move the pointer
across the screen. Keep the physical button independent of contact:
a click can span a lift. Reject a damaged report before changing either
state. The decoder operates on caller memory. It does not own the bus,
select the device mode or publish events.

## Intel 7265 on the Acer

The Acer has a documented firmware format and a known PCI subsystem.
Use a native device service for this adapter. A Linux driver domain
would require a guest before the laptop could reach its first network.

Intel 8086:095a with subsystem 8086:5010 covers both 7265 variants.
The PCI revision does not select the firmware. Read CSR_HW_REV in BAR0
and reject an unknown type. Pin the uncompressed Intel images independently
of the resource names. Verify the bundle and the selected image before
interpreting the sections. Keep the sections as views of read-only bytes.

Separate identification and image validation from device writes. The
first stage needs no transmit path, interrupt, DMA mapping or bus master.
An accepted file does not establish that the radio started. Only an
ALIVE notification from the adapter can confirm execution of a firmware
stage. Association and a working network connection require separate tests.

The optional Acer image carries the verified bundle and the isolated
`intel_wifi` process together. Match the subsystem before granting access.
Keep this diagnostic service separate from the Ethernet provider. It
has no clients and cannot displace the active network device.

Require an exclusive hardware IOMMU domain before enabling bus mastering.
The device uses 36-bit DMA addresses. The upper four bits of the transfer
address share a register with its length. Root waits for a request from
the service after it maps the queues and verifies the firmware. The
service retains its mappings until root clears bus master and stops it,
even if the adapter fails to acknowledge the stop.
Root also ends the diagnostic if its control ring breaks or the service
stops responding. The ten-second diagnostic deadline bounds total DMA
exposure across both stages. It can cut short a local wait. Two ALIVE
waits and calibration each get up to two seconds within this budget.
Check the ALIVE stage against the pair of bytes in the selected firmware.
The 7265D API 29 templates use 00 09 for INIT and 00 01 for runtime.
Testing only the first byte confuses the two stages.
The receive ring and the staging page have disjoint device addresses.
Prepare the receive ring before loading INIT. Reuse the staging page only
after the flow handler reports completion. A transfer interrupt is not
an ALIVE notification. Check the receive descriptor, packet and status
before reporting startup. Do not send commands or packets until the
corresponding firmware state has been established. A refused start must
stop the device before its DMA mappings are released.

The loader polls with interrupts masked. Clear stale TX causes before
each transfer. Either a fresh flow-handler TX cause or its summary
confirms the transfer. Device errors take priority over completion.
Keep INIT and runtime distinct when reporting transfer errors, a missing
ALIVE or a rejected ALIVE. A password change cannot fix these failures.
Keep the firmware stage for power, receive, configuration, command,
timeout and transmit failures. A network service start refusal has no
firmware stage. Show the USB isolation result on its own line.

## Intel 7265 calibration and runtime

The physical diagnostic and the simulated adapter share one PCI path.
Keep the firmware staging page, receive buffers, transmit descriptors,
command body, scheduler table and keep-warm page disjoint. Only the
command queue can submit work. Publish each descriptor before ringing
the doorbell. A matching response alone releases its command buffer.
Copy receive data before returning descriptors in batches of eight.
Use the ALIVE scheduler address only after checking the device register
and the SRAM range. Disable transmit DMA before reset. Build new queues
for runtime. The simulator reads the programmed addresses and writes RX
completions. It rejects addresses outside each queue's own region.
A zero write pointer after slot 255 publishes a command. During setup
the scheduler is inactive, so the same write only resets the pointer.
An unsolicited MFUART version report can share the ALIVE buffer. Check
its format without completing the pending command or renewing its deadline.
Do not treat simulated responses as measurements from a radio.

At an INIT command deadline, sample the interrupt cause and command queue
indices before stopping the scheduler. Read the interrupt cause first so
an indicated device error takes precedence over queue progress. Use the
next index modulo the queue length; a completed command already advanced
the software index. The sample reports observed progress, not the cause
of the timeout. Pass one checked state through root to the unlock window.
Do not wait for a register change or extend the command deadline.

Read the hardware address and radio capabilities from NVM after INIT ALIVE.
The legacy 7000 NVM has no antenna masks. Take them from the PHY SKU.
Use the firmware PHY SKU and the calibration triggers of the current
stage. Keep a private copy of each calibration result before returning
its receive buffer. Require configuration, non-channel calibration and
both channel group families before accepting INIT_COMPLETE. Cover every
advertised band through its last legacy channel index.
On an INIT timeout, report the NVM section or the antenna command if
its reply is missing. For PHY configuration, require both the reply
and INIT_COMPLETE in either order. Report a missing reply first, even
if INIT_COMPLETE arrived. Report a calibration timeout only after a
valid PHY reply. Keep the same deadline for both events. Use the
stage-specific generic response timeout when the wait has no more
precise diagnosis.

Reuse no result across attempts. Stop INIT before loading runtime from the same
verified image. Clear the receive ring and require a new full-feature
ALIVE. Restore antenna selection and the calibration records in firmware
order before sending the runtime PHY configuration. Bound each exchange
and stop the device on every exit. The diagnostic sends no data frames.

## Driver target: `house-desktop`

The known device groups of `house-desktop` make it the reference machine
for testing driver isolation and accelerated graphics:

- **Processor:** AMD Ryzen 7 5800X 8-Core Processor (16 threads, `AuthenticAMD`, Matisse/Vermeer).
- **IOMMU:** AMD-Vi `00:00.2` AMD Starship/Matisse IOMMU `[1022:1481]`.
- **Clean isolated IOMMU groups** (each device runs in its own IOMMU domain):
  - **Group 14:** `01:00.0` Samsung NVMe SSD Controller SM981/PM981/PM983 `[144d:a808]`.
  - **Group 16:** `0b:00.0` NVIDIA GeForce RTX 4070 SUPER (AD104) `[10de:2783]` + `0b:00.1` AD104 HD Audio `[10de:22bc]`.
  - **Group 20:** `0d:00.3` AMD Matisse USB 3.0 xHCI Host Controller `[1022:149c]`.
  - **Group 21:** `0d:00.4` AMD Starship/Matisse HD Audio `[1022:1487]`.
- **Shared chipset IOMMU group** (AMD 500 Series Chipset switch `02:00.2` lacks ACS isolation, placing all chipset-attached devices in one IOMMU group):
  - **Group 15:** `02:00.0` AMD 500 Series Chipset USB 3.1 xHCI `[1022:43ee]`, `02:00.1` AMD 500 Series Chipset SATA `[1022:43eb]`, `06:00.0` MediaTek MT7927 Wi-Fi 7 `[14c3:7927]`, `08:00.0` MAXIO MAP1202 NVMe SSD `[1e4b:1202]`, and `0a:00.0` Intel I225-V 2.5GbE Ethernet `[8086:15f3]` (rev 03).

### Rollout order for `house-desktop`

1. **Stage 1 (isolated groups and open specs):** AMD-Vi (`1022:1481`) enablement, then Samsung NVMe (`144d:a808`, Group 14), then AMD CPU USB 3.0 xHCI (`1022:149c`, Group 20) with per-USB-device endpoint handles.
2. **Stage 2 (shared chipset Group 15):** explicit `Iommu_Group` grant covering Intel I225-V Ethernet (`8086:15f3`) and MAXIO MAP1202 NVMe (`1e4b:1202`).
3. **Stage 3 (complex and firmware-heavy devices):** RTX 4070 SUPER (`10de:2783`, Group 16 — UEFI GOP framebuffer and `display` class protocol first, then either an open-gpu-kernel-modules/GSP user-space port or the IOMMU Linux driver domain of [gpu_access.md](gpu_access.md)) and MediaTek MT7927 Wi-Fi 7 (`14c3:7927`, Group 15, via driver domain without pulling Linux kernel ABIs into Modus).

## The open points

- **The table of identities.** Its format, its place in the system description, and the rule for one identity that two modules serve.
- **The device grant.** The form of a grant of a principal for one device: the identity, the place on the bus (which changes when a card moves), the hash of the module and of its blob.
- **The restart protocol.** The state that a class service keeps for each ring, the request that it sends again, the count of restarts after which the root service stops trying.
- **The class protocols still to write**: the display (a scanout and its modes) and the handle of one USB device. Sound has the timed stream ([timed_stream.md](timed_stream.md)).

## State

Partially built. The device services of today are of the boot image, at fixed places, for virtio, NVMe, and the fixed devices of the test machine. Built:

- **Kernel AMD-Vi IVMD `0x20`/`0x22`, hardware `Iommu_Group` isolation, and BAR sub-range lookup:** `src/modulus/iommu` and `src/modulus/iommu.fm` parse AMD-Vi IVMD `0x20` (`Every_Device`) and `0x22` (`Device_Range`) reserved memory ranges into standing and service domains, parse PCIe Extended Capability ACS (`0x000D`, `SV | RR | CR | UF = 0x001D`) from ECAM, compute hardware `Iommu_Group` identifiers by coalescing bridges/downstream ports lacking ACS, multi-function devices lacking ACS, conventional bridges, and IVRS aliases, resolve any page-aligned BAR sub-range in `Device_Create(.Memory)` returning `.Shared_Group` in `Device_Memory_Facts` and `group_id` in result 3 (with zero new kernel operations), and enforce in kernel domain attachment that two distinct processes cannot independently attach DMA domains for devices in the same hardware `Iommu_Group`.
- **Page-granularity MSI-X-excluded BAR sub-range grants, PCIe FLR teardown, bounded restart backoff, and Samsung NVMe identity:** `src/library/driver/pci` splits BARs around MSI-X Table and PBA pages into disjoint page-aligned sub-ranges and implements PCIe Function-Level Reset (`CAPABILITY_PCI_EXPRESS` `0x10`, Device Capabilities bit 28 `FLR`, Device Control bit 15, Device Status bit 5). `src/modules/system/root/devices.fm`, `devices_delegation.odin`, `internal:root/device_stop`, `modus:contract/root_delegation`, and `internal:devices/devices_core` grant MSI-X-excluded BAR sub-ranges (allowing real NVMe controllers that share BAR0 with MSI-X to run without forging interrupts), track `iommu_group_id` and `.Shared_Group` on bindings while refusing ungranted shared-group splits, run FLR after Bus Master clear and IOMMU teardown before releasing DMA queues, and register Samsung SM981/PM981 NVMe (`144d:a808`) in `device_identity_table_default`.
- **Pure state-machine driver verification harness and NVMe runtime:** `src/library/driver/driver_harness` provides freestanding `Register_IO`, `Dma_Memory`, and `Fault_Injector` (supporting `0xFFFF_FFFF` surprise-unplug reads, forced register values such as `CSTS.CFS`, dropped writes/timeouts, and deterministic reset replay traces). `src/library/modus/contract/nvme` and `src/modules/system/block` (`nvme_runtime.fm`) wire PCI NVMe class detection (`01:08:02`), QEMU (`1b36:0010`) and Samsung (`144d:a808`) identities, Admin Controller/Namespace bring-up, I/O queue pair management, PRP1/PRP2 DMA lists, and adversarial fault-injection tests. The machine test part `nvme_disk` runs it end to end.
- `src/library/modus/contract/pci_topology` wired into `src/library/internal/devices/devices_core` and `src/modules/system/root/devices_delegation.fm` for live PCI multi-root-bus and bridge topology tracking, per-function 4 KiB ECAM page calculation and disjointness checks, AMD-Vi IVMD reserved DMA refusal, and AMD-Vi IRTE forged-IRQ verification.
- **Revocable principal `Device_Grant` bindings, verified firmware blobs by hash, hard IOMMU gate, and live revocation in `grants`:** `src/library/modus/contract/root_delegation/device_grants.fm`, `src/library/modus/disk_process/grant_table.fm` (`DISKGRNT` v6), `src/library/modus/contract/root_ring`, `src/library/internal/root/device_stop`, `src/modules/system/root`, `src/library/internal/grants/grants_model`, and `src/modules/applications/grants` define and persist revocable principal `Device_Grant` records (PCI identity + optional bus pin, module BLAKE3 hash, up to 4 read-only firmware blob BLAKE3 hashes packed into `pci.GRANT_FIRMWARE`, explicit `Iommu_Group` flag), enforce the hard IOMMU gate refusing disk/third-party device services without active hardware IOMMU coverage while allowing boot-image services on non-IOMMU test machines, and wire live revocation in `grants` (`Root_Command.Device_Grant` / `Grants_Read_Kind.Device_Grant`) that immediately clears PCI Bus Master, stops the device service (tearing down the kernel IOMMU domain), and executes PCIe FLR.
- **Intel Sunrise Point-LP (`8086:9d2f`), AMD Matisse (`1022:149c`) and QEMU (`1b36:000d`) USB 3.0 xHCI host controller device service and per-USB-device endpoint handles:** `src/library/modus/contract/usb` defines standard USB descriptors, setup packets, ring commands, and `Device_Endpoint_Grant` isolating one USB device's slot and permitted xHCI DCI endpoints so USB class services never see the whole bus. `src/library/driver/xhci` provides a pure freestanding xHCI 1.2 state machine over `driver:driver_harness` (`Register_IO`, `Dma_Memory`) covering Capability/Operational/Runtime/Doorbell registers, halt, HCRST reset, DCBAA, scratchpad buffers, Command Ring, Event Ring/ERST, port reset/enumeration, Enable Slot, Address Device, EP0 Control Transfers, and adversarial fault-injection tests. `src/modules/system/usb_xhci` is the thin Modus device service wired into `root`, and the machine test part `xhci_usb` exercises `qemu-xhci` with a USB HID keyboard under AMD-Vi IOMMU with zero DMA faults.
- **Shared chipset Group 15 explicit `Iommu_Group` grants, MAXIO MAP1202 NVMe quirks, and Intel I225-V / IGB / e1000e Ethernet driver:** `src/library/modus/contract/root_delegation/device_grants.fm`, `src/library/internal/devices/devices_core`, `src/modules/system/root`, `src/library/internal/grants/grants_model`, and `src/modules/applications/grants` refuse shared-group devices by default unless an explicit `Iommu_Group` grant authorizes shared membership (recording `shared_trust_recorded` on bindings, displaying a `SHARED IOMMU GROUP <id>` badge in `grants`, and tearing down every bound device in the group on revocation). MAXIO MAP1202 NVMe (`1e4b:1202`, class `01:08:02`) is registered in `device_identity_table_default` and `src/modules/system/block/nvme_runtime.fm` with DRAM-less quirks (Host Memory Buffer disabled, 16-entry I/O queues, 128 KiB transfer cap, deep power states disabled). `src/library/driver/igc` provides a pure freestanding Intel I225-V (`8086:15f3`), 82576 `igb` (`8086:10c9`), and 82574L `e1000e` (`8086:10d3`) Ethernet state machine over `driver:driver_harness`, bridged onto `modus:contract/frame` in `src/modules/system/frame/igc_runtime.fm`, with the `igc_net` machine test part exercising QEMU `igb` under AMD-Vi IOMMU with zero DMA faults.
- **Least-privilege user-space USB HID boot-protocol class device service over `modus:contract/usb`:** `src/library/driver/usb_hid` provides a pure freestanding, zero-allocation USB HID 1.11 Boot Protocol parser and state machine covering interface classification (`0x03:0x01:0x01` keyboard, `0x03:0x01:0x02` mouse), configuration descriptor tree matching, 8-byte boot keyboard reports (modifier bitmask, 6 keycodes, phantom rollover preservation, press/release edge diffing), and 3-byte or 4-byte boot mouse reports (button edges, signed motion deltas, optional scroll wheel). `src/library/modus/contract/usb`, `src/library/driver/xhci`, and `src/modules/system/usb_xhci` parse USB Configuration/Interface/Endpoint trees during enumeration, pack inline control-transfer payloads, and expose grant-checked `Configure_Interrupt_In` and non-blocking `Interrupt_In_Poll` ring commands. `src/modules/system/usb_hid` starts under `root` with a USB service ring, a read-only host process handle and a dedicated input ring. It has no PCI, MMIO or IOMMU access.

Left: USB mass storage class service over `modus:contract/usb`, multiple HID interfaces on one USB device, and Stage 3 display/GPU/Wi-Fi. The order of this work is in [desktop_to_browser.md](desktop_to_browser.md), phase G.

## Passive wireless discovery

Keep the runtime queues and the DMA grant active after calibration.
The caller owns one radio session until explicit shutdown. Refuse a stop
from a callback while an exchange still uses the DMA grant. A protocol
fault stops the session before reuse. A completed scan leaves it ready
for another scan. The physical diagnostic still requests shutdown after
its startup check. Validate discovery on the simulated adapter first.

Both pinned images use LMAC scan with 40 channel slots. Request passive
listening only on the supplied channels. Do not send probes or join a
network. A scan needs a matching command reply and a successful completion.
Pair each beacon with its receive channel. Keep binary SSIDs and separate
access points with the same name. Deduplicate by BSSID. Store results in
caller memory and report insufficient space rather than silently truncating.
Publish results only after completion. Never log nearby network names.

## Simulated wireless association

An explicit selection after a completed scan starts association. The scan
itself never joins. Select by BSSID from the most recent results, not by
name. A later scan replaces those results. Keep the same runtime and DMA
grant through authentication and association. Require an infrastructure
network with a visible SSID. Select open or WPA2-Personal explicitly.
The station requests only PSK with CCMP for group and pairwise traffic.
A transition access point can advertise both PSK and SAE in either
order. It can advertise replay counter capacity and optional protected
management frames. Refuse mandatory protection, SAE alone and any other
suite. Never treat an unsupported protected network as open.

Keep the exact access point RSN element with the selected BSSID.
The association request and message two carry the station selection.
Message three must authenticate the original advertisement, including
the order of the suites and the capabilities. Its wrapped data length
follows from that element, the group key element and AES wrapping.
An authenticated replacement with the narrower station selection is
still a mismatch.

An association identifier establishes neither key agreement nor IP access.
For WPA2 keep it private until all four EAPOL-Key messages succeed.
Use a caller-supplied PMK and fresh station nonce. Check the peer, replay
counter, nonce, MIC and encrypted key data before accepting message three.
The simulated peer uses public test inputs only. After the last confirmed
EAPOL transmission, install the pairwise key in slot zero and the group
key in slot one with ADD_STA_KEY v1. Both pinned images lack the v2 API
bit. Require two success replies before publishing the association.
Reset the radio on a partial installation. Clear key-bearing DMA only
after completion or a confirmed drain. Clear session keys at shutdown.

Only a protected association can submit encrypted data. For non-QoS
uplink frames the station supplies the 48-bit packet number, extended IV
and pairwise key in the legacy TX command. Never reuse a packet number.
The controller adds the eight-byte CCM authentication tag. Include it
in scheduler byte counts but not in the host buffer length. The model
checks the installed key, encrypts the frame and compares two consecutive
transmissions with independent AES-CCM vectors. The peer authenticates
each frame before advancing its replay counter or releasing plaintext.
For the reverse path the simulated controller authenticates independent
CCMP downlink vectors with its installed keys. It supplies the legacy
PHY and MPDU notifications through the RX ring. The driver requires
a valid CRC, no overrun, CCM, completed decryption and a valid MIC.
Only protected non-QoS data from the associated AP on its channel can
reach the station. Bind unicast key ID zero to the station address and
group key ID one to multicast destinations. Track the last accepted
48-bit packet number separately for each key. Advance only after all
checks and delivery. A rejected frame leaves the output and both
counters intact. Shutdown clears the counters with the keys.
TX completions and data share a ring. While waiting for TX, deliver
authenticated downlinks to the caller before resuming the wait. Keep a
partial PHY across a completion. Reception cannot extend the TX deadline.
This tests simulated CCMP in both directions, not physical reception.

The Wi-Fi provider presents Ethernet II frames to the network service.
Translate the EtherType and payload through RFC 1042 SNAP. Preserve both
Ethernet addresses across CCMP reception. The station uses its own MAC
as source. The radio never owns the IP address or parses DHCP.

In simulation, use the network service's DHCP state machine and its
UDP and IPv4 borders. An independent peer behind the simulated AP
receives DISCOVER and REQUEST only after CCMP authentication. Deliver
OFFER and ACK through group CCMP and the legacy RX queue. A lease
requires an accepted ACK for the current transaction. The synthetic
lease grants no network access to a physical service.

Keep the same radio and frame provider across DHCP, ARP and ICMP.
The simulated network client posts receive places before sending and
matches completion tags. Do not equate an idle poll with link loss.
Accept a frame only while the original protected association is live.
Detach the provider before shutdown and reject further submissions.
After binding, resolve the router by ARP. Use the learned address for
two ICMP echo exchanges. The AP sends unicast replies with the pairwise
key and its own packet counter. Keep the group counter from DHCP.
The physical startup diagnostic has no network profile or frame grant.
Its startup deadline remains in force.

## Native Wi-Fi frame service

A signed intel_wifi_profile resource selects the Intel provider for the
network service. It contains only authenticated ciphertext. Derive a
separate wrapping key from the opened machine key. Refuse a damaged
profile instead of falling back to Ethernet or an open association.
Without a profile or selector, keep the bounded boot diagnostic.
A persistent profile fixes the
channel, SSID, BSSID and PMK. Only the isolated driver receives a private
read-only profile page. Generate the station nonce from fresh entropy.

A diskless image has no machine key. Sign only a public SSID, BSSID and
channel in a separate selector. Require the no_block_devices resource.
Never accept both a selector and a sealed profile. Only the local,
capture-excluded unlock window can supply the session PMK. Derive it
from the typed WPA2 passphrase and signed SSID. Do not send the
passphrase to root or store either secret in the image. An empty entry
leaves networking off. Keep the PMK only for this boot.

Open the layout list with the pointer or F2. Use the same labels as
Settings. The open list owns pointer and keyboard input so choosing
a row cannot submit or clear the passphrase underneath it.
Start with the active layout. A local layout change affects subsequent
scan codes only and clears the pending accent. Keep the passphrase
masked until the person at the keyboard requests a preview. Mask it
again on clear or submission. Reject a malformed passphrase in place
so the person can correct it without retyping the whole value.
The profile handoff does not prove association or an address lease.
Start the network on submission. Keep the local card open while a
worker derives the key and asks root for progress. Root accepts status
queries only from that unlock process. Use the private driver ring for
association and a tagged network control query for address readiness.
Never grant an endpoint to the password window. Preserve the radio
refusal after teardown. A key exchange failure does not identify a
wrong password.

After submission or a skip, keep the same local window for the desktop
choice. The diskless image has no named principal records. Show its
only principal, Machine (principal 0). Calling it a guest implies reduced
rights that the machine session does not have. The Wi-Fi passphrase
proves no identity. Select a layout of the running compositor from the
built-in sessions without opening a store or changing any grants.

A console can finish opening after the unlock window. Its place in the
window order must not redirect local keys while the login card covers
the desktop. Route keys to the local, capture-excluded unlock client
before ordinary window shortcuts. A title alone grants no priority.

Start the configured provider on demand for the network service. Give
the driver a private control ring distinct from the frame ring. Open
the frame ring before calibration so the client can give its region.
Only a confirmed protected association can enter the serving phase.
The startup deadline remains until then. Bound the serving phase by
renewable heartbeats. On loss of the client, heartbeat or control ring,
root disables bus mastering before Process_Stop and IOMMU teardown.
Read and write network regions through CPU mappings only. Never grant
the adapter DMA access to client memory. Copy scatter sends into private
storage before validation and keep a receive place across idle waits.


The device-independent package `modus:wpa2` validates RSN and EAPOL-Key
bytes. The driver owns the 802.11 envelope, deadlines and DMA lifetime.

The driver sends management frames through legacy PCI queue five, separate
from host commands on queue zero. Enable dynamic queue allocation in
runtime. A fresh firmware instance has no channel, MAC, binding or peer.
After a scan, create a 20 MHz PHY from the selected channel and the
firmware antenna masks. The 6 Mbps OFDM management rate excludes
CCK-only channel 14. Select the first available transmit chain from
the firmware antenna mask. Create a managed MAC from the NVM address
and selected BSSID. Bind that MAC to the PHY and add the access point as
a station before enabling queue five. Use the first station slot for
the AP of the only managed interface. Carry its ID through the scheduler,
descriptor, byte counts and TX completion. No caller supplies a context.

The adapter must acknowledge each command in order. A binding result of
zero and a station result of one indicate success. Reset on a failed
exchange to discard any partially installed state. The model checks the
wire data independently and refuses transmission until setup completes.
It reads the three transfer buffers from DMA and passes the reconstructed
frame to the access point. The physical diagnostic stops after startup.

Only one frame can be outstanding. Publish the byte count and descriptor
before advancing the write pointer. Keep the buffers until the matching
successful TX response. A peer response can arrive first. Require both
within one deadline before advancing to the next exchange. Stop the
scheduler and drain DMA before releasing memory on any transport fault.
The access point checks both requests independently and returns PHY and
MPDU notifications through the PCI receive ring. Accept only the expected peer, station,
channel, exchange order, success status and valid association identifier.
A refusal or timeout publishes no association. Stop before reusing a
session after a transport fault. A successful session stays associated
until explicit shutdown. The physical diagnostic cannot transmit frames.
