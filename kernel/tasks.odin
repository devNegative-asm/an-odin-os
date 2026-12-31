package kernel

import "base:intrinsics"
import "core:mem"
import "core:slice"
FreeOnFaultList :: struct {
	pointer: rawptr,
	next: ^FreeOnFaultList,
}
KernelTask :: struct {
	stack_start: ^[4*4096]u8,
	syscall_index: int,
	free_on_fault: ^FreeOnFaultList,
	stack_pointer: u64,
	base_pointer: u64,
	page_table_base: ^PageMapLevel4,
	stack_was_allocated: bool,
	blocked_user_task: ^UserTask
}
YmmRegister :: struct #raw_union {
	b64x4: [4]f64,
	b32x8: [8]f32,
}
#assert(size_of(YmmRegister) == 32)
TaskRegisterFile :: struct {
	padding: [0x160]u8 `fmt:"-"`,
	ymm0: YmmRegister `fmt:"-"`,
	ymm1: YmmRegister `fmt:"-"`,
	ymm2: YmmRegister `fmt:"-"`,
	ymm3: YmmRegister `fmt:"-"`,
	ymm4: YmmRegister `fmt:"-"`,
	ymm5: YmmRegister `fmt:"-"`,
	ymm6: YmmRegister `fmt:"-"`,
	ymm7: YmmRegister `fmt:"-"`,
	ymm8: YmmRegister `fmt:"-"`,
	ymm9: YmmRegister `fmt:"-"`,
	ymm10: YmmRegister `fmt:"-"`,
	ymm11: YmmRegister `fmt:"-"`,
	ymm12: YmmRegister `fmt:"-"`,
	ymm13: YmmRegister `fmt:"-"`,
	ymm14: YmmRegister `fmt:"-"`,
	ymm15: YmmRegister `fmt:"-"`,
	r15: u64 `fmt:"x"`,
	r14: u64 `fmt:"x"`,
	r13: u64 `fmt:"x"`,
	r12: u64 `fmt:"x"`,
	r11: u64 `fmt:"x"`,
	r10: u64 `fmt:"x"`,
	r9: u64 `fmt:"x"`,
	r8: u64 `fmt:"x"`,
	rdi: u64 `fmt:"x"`,
	rsi: u64 `fmt:"x"`,
	rbp: u64 `fmt:"x"`,
	rbx: u64 `fmt:"x"`,
	rdx: u64 `fmt:"x"`,
	rcx: u64 `fmt:"x"`,
	rax: u64 `fmt:"x"`,
	rip: u64 `fmt:"x"`,
	cs: u64 `fmt:"x"`,
	rflags: u64 `fmt:"x"`,
	rsp: u64 `fmt:"x"`,
	ss: u64 `fmt:"x"`,
}
UserTaskInterruptStack :: struct #raw_union {
	blob: [1024]u8,
	register_file: TaskRegisterFile
}
#assert(size_of(intrinsics.type_field_type(UserTaskInterruptStack, "blob")) == 1024)
#assert(size_of(TaskRegisterFile) == 1024)
#assert(size_of(UserTaskInterruptStack) == 1024)
UserTask :: struct {
	interrupt_stack: UserTaskInterruptStack,
	page_table_base: ^PageMapLevel4,
	user_commandpage: struct #raw_union {
		value: uintptr,
		pointer: ^SysCommandPage
	},
	syscall_user_stack, syscall_user_rip: uintptr
}
Task :: union {
	^KernelTask,
	^UserTask,
}

MAX_TASK_COUNT :: 4096
TaskQueue :: struct {
	tasks: [MAX_TASK_COUNT]Task,
	// tasks in flight = (ring_task_write_index - ring_task_read_index + 4096) % 4096
	ring_task_write_index: u32,
	ring_task_read_index: u32,
	mutex: Spinlock

}
task_globals : struct {
	task_queue: TaskQueue
}

task_suspend :: #force_no_inline proc "preserve/none" () {
	// I would prefer not to save the base pointer, but preserve/none EXPLICITLY says to preserve rbp.
	// We've found the one element of the empty set, and its name is rbp.
	(asm() [#preserve %rbp, #align_stack, #volatile] {
		// since we put #align_stack and this proc isn't naked, it did an empty push. We want rsp + 8
		lea %rdi, [%rsp + 8]
		mov %rsi, %rbp
		call task_suspend_inner	
	})()
}

pivot_task :: proc () -> (pivoted: bool) {
	per_core_info := &interrupt_globals.per_core_info[get_cpu_index()]
	current_task := per_core_info.current_task
	write_index := task_globals.task_queue.ring_task_write_index
	assert(task_globals.task_queue.tasks[write_index] == nil)
	read_index := task_globals.task_queue.ring_task_read_index
	if write_index == read_index {
		return false
	}
	task_globals.task_queue.tasks[write_index] = current_task
	per_core_info.current_task = task_globals.task_queue.tasks[read_index]
	task_globals.task_queue.tasks[read_index] = nil
	new_read_index := (read_index + 1) % MAX_TASK_COUNT
	new_write_index := (write_index + 1) % MAX_TASK_COUNT
	task_globals.task_queue.ring_task_read_index = new_read_index
	task_globals.task_queue.ring_task_write_index = new_write_index
	return true
}

task_suspend_inner :: #force_no_inline proc "contextless" (stack_ptr: u64, base_ptr: u64) {
	context = kernel_default_context
	disable_interrupts()
	per_core_info := &interrupt_globals.per_core_info[get_cpu_index()]
	current_kernel_task := per_core_info.current_task
	current_task := current_kernel_task.(^KernelTask)
	current_task.stack_pointer = stack_ptr
	current_task.base_pointer = base_ptr
	// atomically reserve a spot for myself on the task queue, and take the next task instead.
	// if my task is the only one (0 tasks in the queue) return since we have nothing better to do.
	spin_lock(&task_globals.task_queue.mutex)
	if !pivot_task() {
		// nothing in the queue
		spin_unlock(&task_globals.task_queue.mutex)
		enable_interrupts()
		return
	}
	switch next_task in per_core_info.current_task {
		case ^KernelTask:
			swap_page_table_root(next_task.page_table_base)
			// we can't unlock the mutex or enable interrupts until after we're on the other stack.
			// This asm template says it diverges, but practically speaking, it looks like a return from `task_suspend` on the other task.
			(asm(mutex: ^Spinlock, new_stack: u64, new_base: u64) -> ! [#volatile, new_stack = %rsp, mutex = %rax, new_base = %rbp] {
				mov [%rax]:u64, 0
				sti;
				ret
			})(&task_globals.task_queue.mutex, next_task.stack_pointer, next_task.base_pointer)
		case ^UserTask:
			// returning to a suspended user task will re-enable interrupts on its own, so I don't need to do that. I still need to move to the other stack before I can release the mutex though.
			swap_page_table_root(next_task.page_table_base)
			// these are all asm templates, so there's no stack shananigans happening here. rbp doesn't need restoring because interrupt_restore_everything restores it.
			(asm(mutex: ^Spinlock, new_stack: rawptr) [#volatile, new_stack = %rsp, mutex = %rax] {
				mov [%rax]:u64, 0
			})(&task_globals.task_queue.mutex, &next_task.interrupt_stack)
			interrupt_restore_everything()
			iretq()
		case nil:
			spin_unlock(&task_globals.task_queue.mutex)
			debug_proc_hcf("task_suspend", "dequeued a nil task", #location())
		case:
			spin_unlock(&task_globals.task_queue.mutex)
			debug_proc_hcf("task_suspend", "invalid task tag", #location())
	}
}

user_task_suspend :: #force_no_inline proc "contextless" (stack_base: uintptr) {
	// interrupts are already disabled. No need to disable them here. returning goes back to iretq which will re-enable interrupts on its own.
	context = kernel_default_context
	per_core_info := &interrupt_globals.per_core_info[get_cpu_index()]
	current_user_task := per_core_info.current_task
	current_task := current_user_task.(^UserTask)
	mem.copy_non_overlapping(&current_task.interrupt_stack, rawptr(stack_base), size_of(current_task.interrupt_stack))
	spin_lock(&task_globals.task_queue.mutex)

	write_index := task_globals.task_queue.ring_task_write_index
	read_index := task_globals.task_queue.ring_task_read_index

	// nothing in the queue
	if !pivot_task() {
		spin_unlock(&task_globals.task_queue.mutex)
		return
	}
	// a timer interrupt brought me here. I need to re-enable that timer. interrupts are still disabled, so there's no risk of it immediately firing.
	write_msr(APIC_END_OF_INTERRUPT_REGISTER, 0)
	switch next_task in per_core_info.current_task {
		case ^KernelTask:
			swap_page_table_root(next_task.page_table_base)
			// we can't unlock the mutex or enable interrupts until after we're on the other stack.
			// This asm template says it diverges, but practically speaking, it looks like a return from `task_suspend` on the other task.
			(asm(mutex: ^Spinlock, new_stack: u64, new_base: u64) -> ! [#volatile, new_stack = %rsp, mutex = %rax, new_base = %rbp] {
				mov [%rax]:u64, 0
				sti;
				ret
			})(&task_globals.task_queue.mutex, next_task.stack_pointer, next_task.base_pointer)
		case ^UserTask:
			// returning to a suspended user task will re-enable interrupts on its own, so I don't need to do that. I still need to move to the other stack before I can release the mutex though.
			swap_page_table_root(next_task.page_table_base)
			// these are all asm templates, so there's no stack shananigans happening here. rbp doesn't need restoring because interrupt_restore_everything restores it.
			(asm(mutex: ^Spinlock, new_stack: rawptr) [#volatile, new_stack = %rsp, mutex = %rax] {
				mov [%rax]:u64, 0
			})(&task_globals.task_queue.mutex, &next_task.interrupt_stack)
			interrupt_restore_everything()
			iretq()
		case nil:
			spin_unlock(&task_globals.task_queue.mutex)
			debug_proc_hcf("task_suspend", "dequeued a nil task", #location())
		case: 
			spin_unlock(&task_globals.task_queue.mutex)
			debug_proc_hcf("task_suspend", "invalid task tag", #location())
	}

}

insert_kernel_task_into_queue :: proc(
	entry_point: proc "contextless" (),
	page_table_root: ^PageMapLevel4,
) -> (success: bool) {
	new_task, task_alloc_error := new(KernelTask)
	defer if !success {
		free(new_task)
	}
	if task_alloc_error != .None {
		return false
	}
	new_task_stack, new_task_stack_alloc_error := make_aligned([]u8, 4096 * 4, 4096)
	defer if !success {
		delete(new_task_stack)
	}
	if new_task_stack_alloc_error != .None {
		return false
	}
	// set up a kind of rop chain. the entry point is returned to with an aligned stack. the bounce is returned to with an unaligned stack.
	// the bounce immediately executes a call instruction, which re-aligns it.
	stack := slice.reinterpret([]rawptr, new_task_stack)
	stack[len(stack) - 1] = rawptr(start_executing_task_queue_entry_bounce)
	stack[len(stack) - 2] = rawptr(entry_point)
	new_task.page_table_base = page_table_root
	new_task.stack_pointer = u64(uintptr(&stack[len(stack) - 2]))
	new_task.stack_was_allocated = true
	new_task.stack_start = auto_cast raw_data(stack)
	// strictly speaking the base pointer doesn't need to be set because it is callee saved.

	spin_lock_guard(&task_globals.task_queue.mutex)

	write_index := task_globals.task_queue.ring_task_write_index
	read_index := task_globals.task_queue.ring_task_read_index
	new_write_index := (write_index + 1) % MAX_TASK_COUNT
	if new_write_index == read_index {
		// only one slot remains. We can't fill it without the ambiguity arising of whether there are 4096 tasks or 0.
		return false
	}
	assert(task_globals.task_queue.tasks[write_index] == nil)
	task_globals.task_queue.tasks[write_index] = new_task
	task_globals.task_queue.ring_task_write_index = new_write_index
	return true
}

start_executing_task_queue_entry_bounce :: proc "naked" () -> ! {
	// oops the stack isn't aligned.
	(asm () [#align_stack, #volatile] {sub %rsp, 8})()
	// if our stack was allocated (which it should be), we need to preserve its pointer so it can be freed.
	per_core_info := &interrupt_globals.per_core_info[#force_inline get_cpu_index()]
	task_stack := rawptr(per_core_info.current_task.(^KernelTask).stack_start)
	hardware_stack := interrupt_globals.startup_apic_and_cpus[#force_inline get_cpu_index()].stack

	// We need a stack to run the polling code. Switch to the core's main kernel stack before freeing the task stack.
	(asm (hardware_stack: rawptr, task_stack: rawptr) -> ! [#volatile, #align_stack, task_stack = %rdi] {
		mov %rsp, hardware_stack
		call start_executing_task_queue
	})(hardware_stack, task_stack)
}

// Any CPU that enters into executing task queue is pretty much guaranteed to stay here until the end of time.
// Interrupts could fire to do stuff in between
// Technically a cpu could escape via jumping out and not returning, but this is not a good idea.
start_executing_task_queue :: proc "contextless" (old_stack: ^[4*4096]u8) -> ! {
	context = kernel_default_context
	per_core_info := &interrupt_globals.per_core_info[get_cpu_index()]
	// A core can enter here directly on its hardware stack, in which case it
	// has no current task to clean up. When reached through the bounce target,
	// current_task is the completed kernel task and old_stack is its stack.
	if per_core_info.current_task != nil {
		current_task := per_core_info.current_task.(^KernelTask)
		if current_task.stack_was_allocated {
			free(old_stack)
		}
		free(current_task)
		per_core_info.current_task = nil
	}
	// interrupts should already be enabled, but just in case
	enable_interrupts()
	
	for {
		// I want to use monitor / mwait here, but some cpus don't support it, including mine.
		spin_lock(&task_globals.task_queue.mutex)
		read_index := task_globals.task_queue.ring_task_read_index
		if task_globals.task_queue.ring_task_read_index == task_globals.task_queue.ring_task_write_index {
			//nothing to do...
			spin_unlock(&task_globals.task_queue.mutex)
			//TODO: to optimize this later, we can keep a list of sleeping CPUs and send an IPI to wake one up. For now, this will just wake up each time the timer interrupt fires.
			hlt()
		} else {
			//accept the task.
			next_task := task_globals.task_queue.tasks[read_index]
			assert(next_task != nil)
			task_globals.task_queue.tasks[read_index] = nil
			per_core_info.current_task = next_task
			new_read_index := (read_index + 1) % MAX_TASK_COUNT
			task_globals.task_queue.ring_task_read_index = new_read_index
			// unlike when we suspend a task, we don't need to disable interrupts here or unlock the mutex in asm.
			// nobody is threatening to steal out a hardware stack from under us. And the task's stack is completely inaccessible to other cores now.
			spin_unlock(&task_globals.task_queue.mutex)
			switch next_task in per_core_info.current_task {
				case ^KernelTask:
					swap_page_table_root(next_task.page_table_base)
					// setting rsp and rbp here isn't atomic, but even if an interrupt fires between them, the interrupt handler will restore rbp.
					(asm(new_stack: u64, new_base: u64) -> ! [#volatile, #align_stack] {
						mov %rbp, new_base
						mov %rsp, new_stack
						ret
					})(next_task.stack_pointer, next_task.base_pointer)
				case ^UserTask:
					disable_interrupts()
					swap_page_table_root(next_task.page_table_base)
					(asm(new_stack: rawptr) [#volatile, new_stack = %rsp] {
					})(&next_task.interrupt_stack)
					interrupt_restore_everything()
					iretq()
				case nil:
					spin_unlock(&task_globals.task_queue.mutex)
					debug_proc_hcf("start_executing_task_queue", "dequeued a nil task", #location())
				case: 
					spin_unlock(&task_globals.task_queue.mutex)
					debug_proc_hcf("start_executing_task_queue", "invalid task tag", #location())
			}
		}
	}
}
