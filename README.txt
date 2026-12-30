Requirements:
1. multi-core processor, at least 2 up to 256 cores
2. 512MB of RAM or more
3. PS/2 Mouse & keyboard
4. BIOS compatible with linear framebuffer VBE 2.0 (no headless)
5. Installed on a sata drive
6. AVX support, RDTSCP support, x2apic support. must NOT support avx512

To build and run:
`odin run .`

to run with a specific version of qemu,
QEMU_PATH="../qemu/qemu-11.1.4/build/qemu-system-x86_64" odin run .