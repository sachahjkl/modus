#+build linux
package machine

import "core:sys/linux"

// Format property: Linux KVM ioctl KVM_GET_SUPPORTED_CPUID
// (_IOWR(0xAE, 0x05, struct kvm_cpuid2)).
KVM_GET_SUPPORTED_CPUID :: u32(0xC008_AE05)

// Inline capacity: KVM on x86-64 exposes ~60-120 CPUID entries; 256 leaves
// ample room without heap allocation, and the ioctl refuses too-small nent
// cleanly with E2BIG.
KVM_CPUID_ENTRY_CAPACITY :: 256

// Format property: kernel struct kvm_cpuid_entry2 layout (linux/kvm.h).
Kvm_Cpuid_Entry :: struct {
	function: u32,
	index:    u32,
	flags:    u32,
	eax:      u32,
	ebx:      u32,
	ecx:      u32,
	edx:      u32,
	padding:  [3]u32,
}
#assert(size_of(Kvm_Cpuid_Entry) == 40)

// Format property: kernel struct kvm_cpuid2 with inline entry storage.
Kvm_Cpuid2_Buffer :: struct {
	nent:    u32,
	padding: u32,
	entries: [KVM_CPUID_ENTRY_CAPACITY]Kvm_Cpuid_Entry,
}

// host_avx_512_of_cpuid_entries determines the AVX-512 level that KVM exposes
// to a `-cpu max` guest, mirroring src/modulus/extended_state.odin
// (`extended_state_supported`). Requiring XSAVEOPT (leaf 0xD subleaf 1 bit 0),
// XCR0 AVX-512 state bits (leaf 0xD subleaf 0 EAX bits 5..7), and AVX-512 F
// (leaf 7 subleaf 0 EBX bit 16) avoids false positives on nested-virtualization
// hosts whose /proc/cpuinfo advertises host flags that KVM hides from guests.
host_avx_512_of_cpuid_entries :: proc(entries: []Kvm_Cpuid_Entry) -> Host_Avx_512 {
	XSAVEOPT_BIT :: u32(1) << 0
	XCR0_AVX_AND_512 :: u32((1 << 2) | (1 << 5) | (1 << 6) | (1 << 7))
	AVX512F_BIT :: u32(1) << 16
	AVX512BW_BIT :: u32(1) << 30

	has_xsaveopt := false
	has_xcr0_512 := false
	has_avx512f := false
	has_avx512bw := false

	for entry in entries {
		switch {
		case entry.function == 0xD && entry.index == 0:
			if entry.eax & XCR0_AVX_AND_512 == XCR0_AVX_AND_512 {
				has_xcr0_512 = true
			}
		case entry.function == 0xD && entry.index == 1:
			if entry.eax & XSAVEOPT_BIT != 0 {
				has_xsaveopt = true
			}
		case entry.function == 0x7 && entry.index == 0:
			if entry.ebx & AVX512F_BIT != 0 {
				has_avx512f = true
			}
			if entry.ebx & AVX512BW_BIT != 0 {
				has_avx512bw = true
			}
		}
	}
	if !has_xsaveopt || !has_xcr0_512 || !has_avx512f {
		return .None
	}
	return has_avx512bw ? .Foundation_And_Byte_Word : .Foundation
}

// host_avx_512 queries KVM_GET_SUPPORTED_CPUID on /dev/kvm so the test
// expects the exact AVX-512 level that QEMU `-accel kvm -cpu max` exposes.
// Without /dev/kvm (TCG fallback) or without KVM AVX-512 support, returns .None.
host_avx_512 :: proc() -> Host_Avx_512 {
	fd, open_err := linux.open("/dev/kvm", {.RDWR})
	if open_err != .NONE {
		return .None
	}
	defer linux.close(fd)
	buf: Kvm_Cpuid2_Buffer
	buf.nent = KVM_CPUID_ENTRY_CAPACITY
	if linux.ioctl(fd, KVM_GET_SUPPORTED_CPUID, uintptr(&buf)) != 0 {
		return .None
	}
	count := min(int(buf.nent), KVM_CPUID_ENTRY_CAPACITY)
	return host_avx_512_of_cpuid_entries(buf.entries[:count])
}
