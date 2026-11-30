#+feature dynamic-literals
package my_os
import "core:os"
import "base:runtime"
import "core:slice"
import "core:fmt"

main :: proc() {
    os.remove_all("kbuild")
    os.make_directory("kbuild")
    exec({
        "odin",
        "build",
        "kernel",
        "-bedrock",
        "-no-crt",
        "-build-mode:obj",
        "-target:freestanding_amd64_sysv",
        "-reloc-mode:static",
        "-disable-red-zone",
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
    exec({"truncate", "-s", "1M", "os.img"})
    process, _ := os.process_start({
        command = {
            "qemu-system-x86_64",
            "-machine", "q35",
            "-drive", "file=os.img,format=raw,if=ide",
            "-serial", "stdio",
            "-m", "8G",
            "-d", "int,cpu_reset,guest_errors",
            "-D", "qemu.log"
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
