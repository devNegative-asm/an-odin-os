#+feature dynamic-literals
package my_os
import "core:os"
import "base:runtime"
import "core:slice"
import "core:fmt"

main :: proc() {
    os.remove_all("kbuild")
    os.make_directory("kbuild")

    fmt.println(cpuid_01())
    exec({
        "odin",
        "build",
        "kernel",
        // "-bedrock",
        "-no-crt",
        "-build-mode:obj",
        "-target:freestanding_amd64_sysv",
        "-reloc-mode:static",
        "-disable-red-zone",
        "-o:speed",
        "-use-single-module",
        "-out:kbuild/kernel"
    })
    ld_cmd : [dynamic]string = {
        "ld",
        "-m", "elf_x86_64",
        "-T", "linker.ld",
        "--oformat=binary",
        "-o", "os3.img",
    }
    kbuild, kberr := os.read_directory_by_path("kbuild", 0, context.allocator)
    if kberr != nil do fmt.panicf("%v", kberr)
    for obj in kbuild {
        append(&ld_cmd, fmt.aprintf("kbuild/%s", obj.name))
    }
    exec(ld_cmd[:])
    os3_stat, estat := os.stat("os3.img", context.allocator)
    if estat != nil do fmt.panicf("%v", estat)
    os3_size_pages := os3_stat.size / 4096
    os3_size_sectors := os3_stat.size / 512
    assert(os3_stat.size % 4096 == 0)
    exec({"nasm", "-f", "bin", "bootloader.asm", "-o", "os1.img"})
    exec({"nasm", "-f", "bin", "protected.asm", "-o", "os2.img", fmt.aprintf("-DSECTOR_COUNT=%d", os3_size_sectors)})
    one, e := os.read_entire_file("os1.img", context.allocator)
    if e != nil do fmt.panicf("%v", e)
    two, e2 := os.read_entire_file("os2.img", context.allocator)
    if e2 != nil do fmt.panicf("%v", e2)
    three, e3 := os.read_entire_file("os3.img", context.allocator)
    if e3 != nil do fmt.panicf("%v", e3)
    data := slice.concatenate([][]u8{one, two, three})
    e = os.write_entire_file("os.img", data)
    // os.remove("os1.img")
    // os.remove("os2.img")
    // os.remove("os3.img")
    if e != nil do fmt.panicf("%v", e)
    if len(data) < (1<<20) {
        exec({"truncate", "-s", "1M", "os.img"})
    }
    process, _ := os.process_start({
        command = {
            "../qemu/qemu-11.1.4/build/qemu-system-x86_64",
            "-machine", "q35,accel=kvm,kernel-irqchip=split",
            "-device", "intel-iommu,intremap=on,eim=on",
            // my cpu does not support hle or rtm, so off they go
            "-cpu", "Broadwell,x2apic=on,hle=off,rtm=off,enforce",
            "-drive", "file=os.img,format=raw,if=ide",
            "-serial", "stdio",
            "-m", "8G",
            "-smp", "4,sockets=1,cores=2,threads=2",
            "-d", "int,cpu_reset,guest_errors",
            "-D", "qemu.log",
            "-vga", "std"
        },
        stdin = os.stdin,
        stdout = os.stdout,
        stderr = os.stderr,
    })
    _, _ = os.process_wait(process)
}

exec :: proc(cmd: []string) {
    desc, stdout, stderr, e := os.process_exec({
        command = cmd
    }, allocator = context.allocator)
    fmt.print(transmute(string)stdout)
    fmt.eprint(transmute(string)stderr)
    if e != nil do os.exit(1)
    if desc.exit_code != 0 do os.exit(desc.exit_code)
    delete(stdout)
    delete(stderr)
}


CPUID_01_Info :: struct {
    using eax: bit_field u32 {
        stepping_id: uint | 4,
        model: uint | 4,
        family_id: uint | 4,
        processor_type: uint | 2,
        reserved: uint | 2,
        e_model_id: uint | 4,
        e_family_id: uint | 8,
        reserved_2: uint | 4,
    },
    using ebx: bit_field u32 {
        brand_index: uint | 8,
        cache_line_size_in_bytes_over_8: uint | 8,
        max_addressable_logical_ids: uint | 8,
        initial_apic_id: uint | 8
    },
    using ecx: bit_field u32 {
        supports_sse3: bool | 1,
        supports_pclmulqdq: bool | 1,
        supports_dtes64: bool | 1,
        supports_monitor_mwait: bool | 1,
        supports_ds_cpl: bool | 1,
        supports_vmx: bool | 1,
        supports_smx: bool | 1,
        supports_est: bool | 1,
        supports_tm2: bool | 1,
        supports_ssse3: bool | 1,
        supports_cntx_id: bool | 1,
        supports_sdbg: bool | 1,
        supports_fma3: bool | 1,
        supports_cmpxchg_16b: bool | 1,
        supports_xtpr: bool | 1,
        supports_pdcm: bool | 1,
        reserved_3: bool | 1,
        supports_pcid: bool | 1,
        supports_dca: bool | 1,
        supports_sse4_1: bool | 1,
        supports_sse4_2: bool | 1,
        supports_x2_apic: bool | 1,
        supports_movbe: bool | 1,
        supports_popcnt: bool | 1,
        supports_tsc_deadline: bool | 1,
        supports_aesni: bool | 1,
        supports_xsave: bool | 1,
        supports_osxsave: bool | 1,
        supports_avx: bool | 1,
        supports_f16c: bool | 1,
        supports_rdrand: bool | 1,
        hypervisor_present: bool | 1,
    },
    using edx: bit_field u32 {
        supports_x87fpu: bool | 1,
        supports_v8086_enhancements: bool | 1,
        supports_de: bool | 1,
        supports_pse: bool | 1,
        supports_rdtsc: bool | 1,
        supports_msr: bool | 1,
        supports_pae: bool | 1,
        supports_mce: bool | 1,
        supports_cmpxchg_8b: bool | 1,
        supports_apic: bool | 1,
        reserved_4: bool | 1,
        supports_sysenter_sysexit: bool | 1,
        supports_mtrr: bool | 1,
        supports_page_global_enable: bool | 1,
        supports_mca: bool | 1,
        supports_cmov: bool | 1,
        supports_pat: bool | 1,
        supports_pse_36: bool | 1,
        supports_psn: bool | 1,
        supports_clflush: bool | 1,
        reserved_5: bool | 1,
        supports_ds: bool | 1,
        supports_acpi: bool | 1,
        supports_mmx: bool | 1,
        supports_fxsr: bool | 1,
        supports_sse: bool | 1,
        supports_sse2: bool | 1,
        supports_ss: bool | 1,
        supports_htt: bool | 1,
        supports_tm: bool | 1,
        supports_ia64_emulation: bool | 1,
        supports_pbe: bool | 1,
    }
}

cpuid_01 :: proc "contextless" () -> (rv: CPUID_01_Info) {
    (asm (rv: ^CPUID_01_Info) [#clobber %rax, #clobber %rbx, #clobber %rcx, #clobber %rdx] {
        mov %eax, 1
        mov %ecx, 0
        cpuid;
        mov [rv], %eax
        mov [rv + 0x04], %ebx
        mov [rv + 0x08], %edx
        mov [rv + 0x0c], %edx
    })(&rv)
    return
}
