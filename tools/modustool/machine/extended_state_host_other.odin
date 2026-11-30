#+build !linux
package machine

// Non-Linux hosts have no /dev/kvm; QEMU runs with TCG and no AVX-512.
host_avx_512 :: proc() -> Host_Avx_512 {
	return .None
}
