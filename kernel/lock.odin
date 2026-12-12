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