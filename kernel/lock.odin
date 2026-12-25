package kernel

// sync.Mutex does not work because futex calls some libc stuff and linux syscalls.
import "base:intrinsics"

Spinlock :: distinct u64
spin_lock :: proc "contextless" (lock: ^Spinlock) {
	locked := false
	for !locked {
		old_value, swapped := intrinsics.atomic_compare_exchange_strong(lock, 0, 1)
		locked = swapped
	}
}

spin_unlock :: proc "contextless" (lock: ^Spinlock) {
	intrinsics.atomic_store(lock, 0)
}

@(deferred_in=spin_unlock)
spin_lock_guard :: proc "contextless" (lock: ^Spinlock) {
	spin_lock(lock)
}

spin_try_lock :: proc "contextless" (lock: ^Spinlock) -> bool {
	old_value, swapped := intrinsics.atomic_compare_exchange_strong(lock, 0, 1)
	return swapped
}

RecursiveSpinlock :: struct {
	thread_id: u32,
	count: u32,
}

recursive_spin_lock :: proc "contextless" (lock: ^RecursiveSpinlock) {
	locked := false
	cpu_index := u32(get_cpu_index())
	for !locked {
		existing_state := transmute(RecursiveSpinlock)intrinsics.atomic_load(cast(^u64)lock)
		if existing_state.thread_id == cpu_index || existing_state.count == 0 {
			new_state := RecursiveSpinlock{
				thread_id = cpu_index,
				count = existing_state.count + 1
			}
			old_value, swapped := intrinsics.atomic_compare_exchange_strong(transmute(^u64)lock, transmute(u64)existing_state, transmute(u64)new_state)
			locked = swapped
		}
	}
}

recursive_spin_unlock :: proc "contextless" (lock: ^RecursiveSpinlock) {
	locked := true
	for locked {
		existing_state := transmute(RecursiveSpinlock)intrinsics.atomic_load(cast(^u64)lock)
		new_state := existing_state
		new_state.count -= 1
		old_value, swapped := intrinsics.atomic_compare_exchange_strong(transmute(^u64)lock, transmute(u64)existing_state, transmute(u64)new_state)
		locked = !swapped
	}
}

@(deferred_in=recursive_spin_unlock)
recursive_spin_lock_guard :: proc "contextless" (lock: ^RecursiveSpinlock) {
	recursive_spin_lock(lock)
}

SuspendLock :: distinct u64
suspend_lock :: proc "contextless" (lock: ^SuspendLock) {
	locked := false
	for !locked {
		old_value, swapped := intrinsics.atomic_compare_exchange_strong(lock, 0, 1)
		locked = swapped
		if !locked {
			task_suspend()
		}
	}
}

suspend_unlock :: proc "contextless" (lock: ^SuspendLock) {
	intrinsics.atomic_store(lock, 0)
}

@(deferred_in=suspend_unlock)
suspend_lock_guard :: proc "contextless" (lock: ^SuspendLock) {
	suspend_lock(lock)
}

suspend_try_lock :: proc "contextless" (lock: ^SuspendLock) -> bool {
	old_value, swapped := intrinsics.atomic_compare_exchange_strong(lock, 0, 1)
	return swapped
}