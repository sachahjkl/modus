#+build linux
package machine

import "core:testing"

// Edge-first checks for host_avx_512_of_cpuid_entries: empty, missing
// XSAVEOPT, AVX-512 F without XCR0 state bits, AVX-512 BW without F,
// AVX-512 F alone, and AVX-512 F + BW.
@(test)
host_avx_512_of_cpuid_entries_checks_every_required_bit :: proc(t: ^testing.T) {
	XCR0_ALL :: u32((1 << 0) | (1 << 1) | (1 << 2) | (1 << 5) | (1 << 6) | (1 << 7))
	AVX512F :: u32(1) << 16
	AVX512BW :: u32(1) << 30

	testing.expect_value(t, host_avx_512_of_cpuid_entries(nil), Host_Avx_512.None)

	// Missing XSAVEOPT -> None even when AVX-512 F + BW + XCR0 are present.
	no_xsaveopt := [?]Kvm_Cpuid_Entry {
		{function = 0x7, index = 0, ebx = AVX512F | AVX512BW},
		{function = 0xD, index = 0, eax = XCR0_ALL},
		{function = 0xD, index = 1, eax = 0},
	}
	testing.expect_value(t, host_avx_512_of_cpuid_entries(no_xsaveopt[:]), Host_Avx_512.None)

	// Missing XCR0 AVX-512 bits (nested hypervisor exposing flag without state) -> None.
	no_xcr0 := [?]Kvm_Cpuid_Entry {
		{function = 0x7, index = 0, ebx = AVX512F | AVX512BW},
		{function = 0xD, index = 0, eax = 0x7},
		{function = 0xD, index = 1, eax = 1},
	}
	testing.expect_value(t, host_avx_512_of_cpuid_entries(no_xcr0[:]), Host_Avx_512.None)

	// AVX-512 BW without F -> None.
	bw_only := [?]Kvm_Cpuid_Entry {
		{function = 0x7, index = 0, ebx = AVX512BW},
		{function = 0xD, index = 0, eax = XCR0_ALL},
		{function = 0xD, index = 1, eax = 1},
	}
	testing.expect_value(t, host_avx_512_of_cpuid_entries(bw_only[:]), Host_Avx_512.None)

	// AVX-512 F without BW -> Foundation.
	f_only := [?]Kvm_Cpuid_Entry {
		{function = 0x7, index = 0, ebx = AVX512F},
		{function = 0xD, index = 0, eax = XCR0_ALL},
		{function = 0xD, index = 1, eax = 1},
	}
	testing.expect_value(t, host_avx_512_of_cpuid_entries(f_only[:]), Host_Avx_512.Foundation)

	// AVX-512 F + BW + XCR0 + XSAVEOPT -> Foundation_And_Byte_Word.
	full := [?]Kvm_Cpuid_Entry {
		{function = 0x7, index = 0, ebx = AVX512F | AVX512BW},
		{function = 0xD, index = 0, eax = XCR0_ALL},
		{function = 0xD, index = 1, eax = 1},
	}
	testing.expect_value(t, host_avx_512_of_cpuid_entries(full[:]), Host_Avx_512.Foundation_And_Byte_Word)
}
