package kernel

syscall_entry :: proc "naked" () {
	kprint_exclusive("syscalled\n")
	hcf()
}

@(export)
@(link_section=".usermode_data")
some_var: int

@(link_section=".usermode_text")
usermode_entry :: proc "naked" () {
	
	usermode_body()
}

@(link_section=".usermode_text")
usermode_body :: proc "contextless" () {
	//for now, just fault.
	bad_addr := cast(^u8)uintptr(0xfacc)
	bad_addr^ = 1
	return

}