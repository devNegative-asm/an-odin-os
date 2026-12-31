package page_allocator_tests

// embrace the vibe testing
import "core:math/rand"
import "base:runtime"
import "core:mem"
import "core:sync"
import "core:testing"
import "core:thread"
import "../page_allocator"

PAGE_SIZE :: u64(4096)
MAX_TEST_PAGES :: 33792

// core:mem.Tracking_Allocator owns all allocation bookkeeping. The adapter
// below only provides deterministic allocation-failure injection for tests.
Metadata_Allocation_Snapshot :: struct {
    count: int,
    bytes: int,
}

Metadata_Tracker :: struct {
    backing_allocator: runtime.Allocator,
    tracking: mem.Tracking_Allocator,
    tracking_allocator: runtime.Allocator,
    allocation_attempts: int,
    fail_at_attempt: int,
    failure_mutex: sync.Mutex,
    destroy_errors: int,
    lock_locked: bool,
    lock_initializing: bool,
    lock_calls: int,
    unlock_calls: int,
    lock_errors: int,
    lock_context: rawptr,
}

Test_Lock_Context :: struct {
    mutex: sync.Mutex,
    tracker: rawptr,
}

Test_Environment :: struct {
    previous_allocator: runtime.Allocator,
    tracker: Metadata_Tracker,
    lock_context: Test_Lock_Context,
}

Test_Pool :: struct {
    tree: page_allocator.Page_Range_Tree,
    storage: []u8,
    memory: [2][]u8,
    page_count: [2]u64,
    occupied: [2][MAX_TEST_PAGES]bool,
    range_count: int,
    log2_page_count: u64,
    backing_allocator: runtime.Allocator,
    metadata_tracker: ^Metadata_Tracker,
    metadata_baseline_count: int,
    metadata_baseline_bytes: int,
    lock_calls_at_init: int,
    unlock_calls_at_init: int,
    live_page_count: u64,
    model_error: bool,
}

Fuzz_Allocation :: struct {
    allocation: rawptr,
    log2_page_count: u64,
}

CONCURRENT_WORKER_COUNT :: 8
CONCURRENT_ALLOCATIONS_PER_WORKER :: 128

Concurrent_Allocation_Worker :: struct {
    tree: ^page_allocator.Page_Range_Tree,
    metadata_allocator: runtime.Allocator,
    allocations: [CONCURRENT_ALLOCATIONS_PER_WORKER]rawptr,
    success_count: int,
}

begin_test_environment :: proc(t: ^testing.T) -> (env: ^Test_Environment, ok: bool) {
    env = new(Test_Environment)
    env.previous_allocator = context.allocator
    env.tracker.backing_allocator = runtime.default_allocator()
    mem.tracking_allocator_init(
        &env.tracker.tracking,
        env.tracker.backing_allocator,
        env.previous_allocator,
    )
    env.tracker.tracking.bad_free_callback = mem.tracking_allocator_bad_free_callback_add_to_array
    env.tracker.tracking_allocator = mem.tracking_allocator(&env.tracker.tracking)
    env.lock_context.tracker = rawptr(&env.tracker)
    env.tracker.lock_context = rawptr(&env.lock_context)
    _ = t
    ok = true
    return
}

// The returned allocator MUST be assigned to context.allocator by the caller
// when this helper is used before the end of the caller's scope. Context changes
// made inside this procedure do not propagate back to the caller's scope.
end_test_environment :: proc(t: ^testing.T, env: ^Test_Environment) -> (previous_allocator: runtime.Allocator) {
    previous_allocator = env.previous_allocator
    context.allocator = previous_allocator

    live_count := metadata_live_count(&env.tracker)
    live_bytes := metadata_live_bytes(&env.tracker)
    testing.expect(t, live_count == 0, "destroying the allocator left metadata allocations outstanding")
    testing.expect(t, live_bytes == 0, "destroying the allocator left metadata bytes outstanding")
    testing.expect(
        t,
        len(env.tracker.tracking.bad_free_array) == 0,
        "metadata allocator observed an invalid or duplicate free",
    )
    testing.expect(t, env.tracker.destroy_errors == 0, "destroying a test pool did not restore its metadata baseline")
    testing.expect(t, env.tracker.lock_errors == 0, "allocator lock callbacks were misused")
    testing.expect(t, !env.tracker.lock_locked, "allocator finished with its lock held")
    testing.expect(
        t,
        env.tracker.tracking.current_memory_allocated == i64(live_bytes),
        "tracking allocator byte accounting disagreed with its outstanding allocation map",
    )

    // Do not conceal leaks: the assertions above run before fallback cleanup.
    // If a test failed, release remaining allocations through core:mem's tracker
    // so the test process itself does not accumulate leaked backing memory.
    for len(env.tracker.tracking.allocation_map) > 0 {
        leaked_memory: rawptr
        leaked_entry: mem.Tracking_Allocator_Entry
        found_leak := false
        for memory, entry in env.tracker.tracking.allocation_map {
            leaked_memory = memory
            leaked_entry = entry
            found_leak = true
            break
        }
        if !found_leak {
            break
        }
        _, cleanup_error := env.tracker.tracking_allocator.procedure(
            env.tracker.tracking_allocator.data,
            .Free,
            leaked_entry.size,
            leaked_entry.alignment,
            leaked_memory,
            leaked_entry.size,
        )
        if !testing.expect(t, cleanup_error == .None, "test cleanup could not release a remaining tracked allocation") {
            break
        }
    }

    mem.tracking_allocator_destroy(&env.tracker.tracking)
    free(env)
    return previous_allocator
}

// This adapter does not track pointers or frees. It only injects a selected
// allocation/resize failure, then delegates every operation to core:mem's
// Tracking_Allocator.
test_metadata_allocator :: proc(tracker: ^Metadata_Tracker) -> runtime.Allocator {
    return runtime.Allocator{
        procedure = test_metadata_allocator_proc,
        data = tracker,
    }
}

test_metadata_allocator_proc :: proc(
    allocator_data: rawptr,
    mode: runtime.Allocator_Mode,
    size, alignment: int,
    old_memory: rawptr,
    old_size: int,
    loc := #caller_location,
) -> (result: []u8, err: runtime.Allocator_Error) {
    tracker := cast(^Metadata_Tracker)allocator_data

    if mode == .Alloc || mode == .Alloc_Non_Zeroed || mode == .Resize || mode == .Resize_Non_Zeroed {
        // The concurrent allocator test shares this adapter between workers.
        // Protect the failure-injection counters independently of the core
        // Tracking_Allocator, which protects its own allocation map.
        sync.mutex_lock(&tracker.failure_mutex)
        tracker.allocation_attempts += 1
        should_fail := tracker.fail_at_attempt != 0 && tracker.allocation_attempts == tracker.fail_at_attempt
        sync.mutex_unlock(&tracker.failure_mutex)
        if should_fail {
            return nil, .Out_Of_Memory
        }
    }

    return tracker.tracking_allocator.procedure(
        tracker.tracking_allocator.data,
        mode,
        size,
        alignment,
        old_memory,
        old_size,
        loc,
    )
}

metadata_live_count :: proc(tracker: ^Metadata_Tracker) -> int {
    return len(tracker.tracking.allocation_map)
}

metadata_live_bytes :: proc(tracker: ^Metadata_Tracker) -> int {
    bytes: i64 = 0
    for _, entry in tracker.tracking.allocation_map {
        bytes += i64(entry.size)
    }
    return int(bytes)
}

@(private="file")
make_test_pool :: proc(
    t: ^testing.T,
    log2_page_count: u64,
    backing_allocator: runtime.Allocator,
    range_count: int = 1,
    address_bits: u64 = 48,
) -> (pool: Test_Pool, ok: bool) {
    page_count := u64(1) << log2_page_count
    page_counts := [2]u64{page_count, page_count}
    pool, ok = make_test_pool_with_page_counts(
        t,
        page_counts,
        range_count,
        page_count,
        backing_allocator,
        0,
        false,
        address_bits,
    )
    if ok {
        pool.log2_page_count = log2_page_count
    }
    return
}

make_test_pool_with_page_counts :: proc(
    t: ^testing.T,
    page_counts: [2]u64,
    range_count: int,
    alignment_pages: u64,
    backing_allocator: runtime.Allocator,
    fail_init_at_attempt: int = 0,
    allow_init_failure: bool = false,
    address_bits: u64 = 48,
) -> (pool: Test_Pool, ok: bool) {
    pool.range_count = range_count
    pool.backing_allocator = backing_allocator
    pool.page_count = page_counts
    pool.metadata_tracker = cast(^Metadata_Tracker)context.allocator.data
    pool.metadata_baseline_count = metadata_live_count(pool.metadata_tracker)
    pool.metadata_baseline_bytes = metadata_live_bytes(pool.metadata_tracker)

    if !testing.expect(t, range_count > 0 && range_count <= 2, "test fixture requires one or two ranges") {
        return
    }
    if !testing.expect(
        t,
        alignment_pages > 0 && (alignment_pages & (alignment_pages-1)) == 0,
        "test fixture alignment must be a nonzero power of two pages",
    ) {
        return
    }

    alignment_bytes := int(alignment_pages * PAGE_SIZE)
    total_bytes := alignment_bytes
    for i in 0..<range_count {
        if !testing.expect(
            t,
            page_counts[i] > 0 && page_counts[i] <= MAX_TEST_PAGES,
            "test page range is outside the supported fixture size",
        ) {
            return
        }
        total_bytes += int(page_counts[i] * PAGE_SIZE) + alignment_bytes
    }

    storage, storage_error := mem.alloc_bytes(
        total_bytes,
        alignment_bytes,
        allocator = backing_allocator,
    )
    if !testing.expect(t, storage_error == .None, "could not allocate test page-pool backing memory") {
        return
    }

    pool.storage = storage
    storage_start := uintptr(raw_data(storage))
    pool_alignment := uintptr(alignment_bytes)
    cursor := (storage_start + pool_alignment - 1) & ~(pool_alignment - 1)
    for i in 0..<range_count {
        cursor = (cursor + pool_alignment - 1) & ~(pool_alignment - 1)
        offset := int(cursor - storage_start)
        byte_count := int(page_counts[i] * PAGE_SIZE)
        pool.memory[i] = storage[offset:offset+byte_count]
        cursor += uintptr(byte_count + alignment_bytes)
    }

    pool.tree.lock = pool.metadata_tracker.lock_context
    pool.metadata_tracker.lock_initializing = true
    pool.metadata_tracker.allocation_attempts = 0
    pool.metadata_tracker.fail_at_attempt = fail_init_at_attempt
    ranges := [2][]u8{pool.memory[0], pool.memory[1]}
    init_error := page_allocator.init_page_allocator(
        &pool.tree,
        ranges[:range_count],
        test_lock,
        test_unlock,
        address_bits,
    )
    pool.metadata_tracker.fail_at_attempt = 0
    pool.metadata_tracker.lock_initializing = false
    if init_error != .None {
        if !allow_init_failure {
            testing.expect(t, false, "page allocator initialization failed")
        }
        destroy_test_pool(&pool)
        return
    }

    pool.lock_calls_at_init = pool.metadata_tracker.lock_calls
    pool.unlock_calls_at_init = pool.metadata_tracker.unlock_calls

    ok = true
    return
}

make_layout_test_pool :: proc(
    t: ^testing.T,
    storage_page_count: u64,
    alignment_pages: u64,
    init_offsets: [3]u64,
    init_lengths: [3]u64,
    init_range_count: int,
    backing_allocator: runtime.Allocator,
    address_bits: u64 = 48,
) -> (pool: Test_Pool, ok: bool) {
    if !testing.expect(
        t,
        storage_page_count > 0 && storage_page_count <= MAX_TEST_PAGES,
        "layout fixture storage size is outside the supported test range",
    ) {
        return
    }
    if !testing.expect(
        t,
        alignment_pages > 0 && (alignment_pages & (alignment_pages-1)) == 0,
        "layout fixture alignment must be a nonzero power of two pages",
    ) {
        return
    }
    if !testing.expect(t, init_range_count > 0 && init_range_count <= 3, "layout fixture requires one to three input ranges") {
        return
    }

    for i in 0..<init_range_count {
        if !testing.expect(t, init_offsets[i] <= storage_page_count, "layout fixture input range started outside its backing storage") {
            return
        }
        remaining_pages := storage_page_count-init_offsets[i]
        if !testing.expect(t, init_lengths[i] <= remaining_pages, "layout fixture input range escaped its backing storage") {
            return
        }
    }

    alignment_bytes := int(alignment_pages * PAGE_SIZE)
    storage_bytes := int(storage_page_count * PAGE_SIZE)
    storage, storage_error := mem.alloc_bytes(
        storage_bytes+alignment_bytes,
        alignment_bytes,
        allocator = backing_allocator,
    )
    if !testing.expect(t, storage_error == .None, "could not allocate layout fixture backing memory") {
        return
    }

    pool.storage = storage
    pool.backing_allocator = backing_allocator
    pool.metadata_tracker = cast(^Metadata_Tracker)context.allocator.data
    pool.metadata_baseline_count = metadata_live_count(pool.metadata_tracker)
    pool.metadata_baseline_bytes = metadata_live_bytes(pool.metadata_tracker)
    pool.range_count = 1
    pool.page_count[0] = storage_page_count

    storage_start := uintptr(raw_data(storage))
    pool_alignment := uintptr(alignment_bytes)
    cursor := (storage_start+pool_alignment-1) & ~(pool_alignment-1)
    storage_offset := int(cursor-storage_start)
    pool.memory[0] = storage[storage_offset:storage_offset+storage_bytes]

    init_ranges: [3][]u8
    for i in 0..<init_range_count {
        begin := int(init_offsets[i] * PAGE_SIZE)
        end := begin + int(init_lengths[i] * PAGE_SIZE)
        if i == 0 && init_lengths[i] == 0 {
            init_ranges[i] = nil
        } else {
            init_ranges[i] = pool.memory[0][begin:end]
        }
    }

    pool.tree.lock = pool.metadata_tracker.lock_context
    pool.metadata_tracker.lock_initializing = true
    pool.metadata_tracker.allocation_attempts = 0
    pool.metadata_tracker.fail_at_attempt = 0
    init_error := page_allocator.init_page_allocator(
        &pool.tree,
        init_ranges[:init_range_count],
        test_lock,
        test_unlock,
        address_bits,
    )
    pool.metadata_tracker.lock_initializing = false
    if init_error != .None {
        testing.expect(t, false, "layout fixture allocator initialization failed")
        destroy_test_pool(&pool)
        return
    }

    pool.lock_calls_at_init = pool.metadata_tracker.lock_calls
    pool.unlock_calls_at_init = pool.metadata_tracker.unlock_calls
    ok = true
    return
}

destroy_test_pool :: proc(pool: ^Test_Pool) {
    if pool.tree.address_bits >= 21 {
        page_allocator.destroy_page_allocator(&pool.tree)
        if metadata_live_count(pool.metadata_tracker) != pool.metadata_baseline_count || metadata_live_bytes(pool.metadata_tracker) != pool.metadata_baseline_bytes {
            pool.metadata_tracker.destroy_errors += 1
        }
    }
    if len(pool.storage) > 0 {
        _ = mem.free_bytes(pool.storage, pool.backing_allocator)
        pool.storage = nil
        pool.memory[0] = nil
        pool.memory[1] = nil
    }
}

test_lock :: proc(lock: ^rawptr) {
    lock_context := cast(^Test_Lock_Context)lock^
    sync.mutex_lock(&lock_context.mutex)

    tracker := cast(^Metadata_Tracker)lock_context.tracker
    if tracker.lock_locked {
        tracker.lock_errors += 1
    }
    tracker.lock_locked = true
    tracker.lock_calls += 1
}

test_unlock :: proc(lock: ^rawptr) {
    lock_context := cast(^Test_Lock_Context)lock^
    tracker := cast(^Metadata_Tracker)lock_context.tracker

    // init_page_allocator invokes unlock_proc once to initialize a caller-
    // supplied lock. A zero-valued sync.Mutex is already initialized and
    // unlocked, so this initial callback is intentionally a no-op.
    if tracker.lock_initializing && !tracker.lock_locked {
        tracker.unlock_calls += 1
        return
    }

    if !tracker.lock_locked {
        tracker.lock_errors += 1
        return
    }

    tracker.lock_locked = false
    tracker.unlock_calls += 1
    sync.mutex_unlock(&lock_context.mutex)
}

expect_metadata_accounting_consistent :: proc(t: ^testing.T, tracker: ^Metadata_Tracker) {
    live_bytes := metadata_live_bytes(tracker)
    testing.expect(t, metadata_live_count(tracker) >= 0, "tracking allocator reported a negative allocation count")
    testing.expect(t, live_bytes >= 0, "tracking allocator reported a negative byte count")
    testing.expect(
        t,
        tracker.tracking.current_memory_allocated == i64(live_bytes),
        "tracking allocator byte counter disagreed with its outstanding allocation map",
    )
    testing.expect(
        t,
        tracker.tracking.total_memory_allocated-tracker.tracking.total_memory_freed == tracker.tracking.current_memory_allocated,
        "tracking allocator's cumulative byte accounting was inconsistent",
    )
    testing.expect(
        t,
        tracker.tracking.total_allocation_count == tracker.tracking.total_free_count+i64(metadata_live_count(tracker)),
        "tracking allocator's allocation/free counts were inconsistent",
    )
    testing.expect(
        t,
        len(tracker.tracking.bad_free_array) == 0,
        "tracking allocator recorded an invalid or duplicate free",
    )
}

expect_allocator_call_completed :: proc(t: ^testing.T, pool: ^Test_Pool) {
    testing.expect(t, !pool.metadata_tracker.lock_locked, "allocator call returned while holding the supplied lock")
    expect_metadata_accounting_consistent(t, pool.metadata_tracker)
}

expect_metadata_footprint :: proc(
    t: ^testing.T,
    tracker: ^Metadata_Tracker,
    expected_count, expected_bytes: int,
    message: string,
) {
    testing.expect(t, metadata_live_count(tracker) == expected_count, message)
    testing.expect(t, metadata_live_bytes(tracker) == expected_bytes, message)
    expect_metadata_accounting_consistent(t, tracker)
}

capture_metadata_snapshot :: proc(tracker: ^Metadata_Tracker) -> (snapshot: Metadata_Allocation_Snapshot) {
    snapshot.count = metadata_live_count(tracker)
    snapshot.bytes = metadata_live_bytes(tracker)
    return
}
expect_metadata_snapshot :: proc(
    t: ^testing.T,
    tracker: ^Metadata_Tracker,
    expected: Metadata_Allocation_Snapshot,
    message: string,
) -> bool {
    if !testing.expect(t, metadata_live_count(tracker) == expected.count, message) {
        return false
    }
    if !testing.expect(t, metadata_live_bytes(tracker) == expected.bytes, message) {
        return false
    }
    expect_metadata_accounting_consistent(t, tracker)
    return true
}
expect_lock_callbacks_balanced :: proc(t: ^testing.T, pool: ^Test_Pool) {
    tracker := pool.metadata_tracker
    testing.expect(t, !tracker.lock_locked, "allocator returned while the test lock was still held")
    testing.expect(t, tracker.lock_errors == 0, "allocator invoked lock callbacks in an invalid order")
    testing.expect(
        t,
        tracker.lock_calls-pool.lock_calls_at_init == tracker.unlock_calls-pool.unlock_calls_at_init,
        "allocator lock and unlock callbacks were not balanced",
    )
}

page_ptr_at :: proc(base: rawptr, page_offset: u64) -> rawptr {
    return rawptr(uintptr(base) + uintptr(page_offset * PAGE_SIZE))
}

find_pool_range :: proc(
    pool: ^Test_Pool,
    allocation: rawptr,
    allocation_log2_pages: u64,
) -> (range_index: int, first_page: u64, found: bool) {
    if allocation == nil {
        return
    }

    allocation_start := uintptr(allocation)
    allocation_size := uintptr((u64(1) << allocation_log2_pages) * PAGE_SIZE)
    allocation_end := allocation_start + allocation_size

    for i in 0..<pool.range_count {
        pool_start := uintptr(raw_data(pool.memory[i]))
        pool_end := pool_start + uintptr(len(pool.memory[i]))
        if allocation_start >= pool_start && allocation_end <= pool_end {
            offset := allocation_start - pool_start
            if offset % uintptr(PAGE_SIZE) == 0 {
                range_index = i
                first_page = u64(offset / uintptr(PAGE_SIZE))
                found = true
                return
            }
        }
    }
    return
}

allocation_is_in_pool :: proc(
    pool: ^Test_Pool,
    allocation: rawptr,
    allocation_log2_pages: u64,
) -> bool {
    _, _, found := find_pool_range(pool, allocation, allocation_log2_pages)
    return found
}

allocation_is_in_subrange :: proc(
    allocation: rawptr,
    allocation_log2_pages: u64,
    subrange_start: rawptr,
    subrange_page_count: u64,
) -> bool {
    allocation_start := uintptr(allocation)
    allocation_end := allocation_start + uintptr((u64(1) << allocation_log2_pages) * PAGE_SIZE)
    subrange_begin := uintptr(subrange_start)
    subrange_end := subrange_begin + uintptr(subrange_page_count * PAGE_SIZE)
    return allocation_start >= subrange_begin && allocation_end <= subrange_end
}

expect_pool_allocation :: proc(
    t: ^testing.T,
    pool: ^Test_Pool,
    allocation: rawptr,
    allocation_log2_pages: u64,
) {
    allocation_size := uintptr((u64(1) << allocation_log2_pages) * PAGE_SIZE)
    testing.expect(t, allocation != nil, "successful allocation returned a nil pointer")
    testing.expect(
        t,
        uintptr(allocation) % allocation_size == 0,
        "allocation was not aligned to its requested size",
    )
    testing.expect(
        t,
        allocation_is_in_pool(pool, allocation, allocation_log2_pages),
        "allocation was outside the initialized page ranges",
    )
}

allocations_overlap :: proc(a: rawptr, a_log2_pages: u64, b: rawptr, b_log2_pages: u64) -> bool {
    a_start := uintptr(a)
    a_end := a_start + uintptr((u64(1) << a_log2_pages) * PAGE_SIZE)
    b_start := uintptr(b)
    b_end := b_start + uintptr((u64(1) << b_log2_pages) * PAGE_SIZE)
    return a_start < b_end && b_start < a_end
}

register_test_allocation :: proc(
    t: ^testing.T,
    pool: ^Test_Pool,
    allocation: rawptr,
    allocation_log2_pages: u64,
) -> bool {
    range_index, first_page, found := find_pool_range(pool, allocation, allocation_log2_pages)
    if !testing.expect(t, found, "successful allocation was not wholly contained in one supplied range") {
        pool.model_error = true
        return false
    }

    page_count := u64(1) << allocation_log2_pages
    if !testing.expect(
        t,
        uintptr(allocation) % uintptr(page_count*PAGE_SIZE) == 0,
        "successful allocation did not satisfy its requested alignment",
    ) {
        pool.model_error = true
        return false
    }

    for page in first_page..<first_page+page_count {
        if !testing.expect(t, !pool.occupied[range_index][page], "allocator returned a page that was already allocated") {
            pool.model_error = true
            return false
        }
    }

    for page in first_page..<first_page+page_count {
        pool.occupied[range_index][page] = true
    }
    pool.live_page_count += page_count
    return true
}

unregister_test_allocation :: proc(
    t: ^testing.T,
    pool: ^Test_Pool,
    allocation: rawptr,
    allocation_log2_pages: u64,
) -> bool {
    range_index, first_page, found := find_pool_range(pool, allocation, allocation_log2_pages)
    if !testing.expect(t, found, "freed allocation was not wholly contained in one supplied range") {
        pool.model_error = true
        return false
    }

    page_count := u64(1) << allocation_log2_pages
    for page in first_page..<first_page+page_count {
        if !testing.expect(t, pool.occupied[range_index][page], "test attempted to free a page that was not marked allocated") {
            pool.model_error = true
            return false
        }
    }

    for page in first_page..<first_page+page_count {
        pool.occupied[range_index][page] = false
    }
    pool.live_page_count -= page_count
    return true
}

test_alloc_single :: proc(
    t: ^testing.T,
    pool: ^Test_Pool,
) -> (allocation: rawptr, success: bool) {
    allocation, success = page_allocator.alloc_single_page(&pool.tree)
    expect_allocator_call_completed(t, pool)
    if success {
        _ = register_test_allocation(t, pool, allocation, 0)
    } else {
        testing.expect(t, allocation == nil, "failed single-page allocation returned a non-nil pointer")
    }
    return
}

test_alloc_block :: proc(
    t: ^testing.T,
    pool: ^Test_Pool,
    log2_page_count: u64,
) -> (allocation: rawptr, success: bool) {
    allocation, success = page_allocator.alloc_2_exp_n_pages(&pool.tree, log2_page_count)
    expect_allocator_call_completed(t, pool)
    if success {
        _ = register_test_allocation(t, pool, allocation, log2_page_count)
    } else {
        testing.expect(t, allocation == nil, "failed power-of-two allocation returned a non-nil pointer")
    }
    return
}

test_free_block :: proc(
    t: ^testing.T,
    pool: ^Test_Pool,
    allocation: rawptr,
    log2_page_count: u64,
) -> bool {
    error: runtime.Allocator_Error
    if log2_page_count == 0 {
        error = page_allocator.free_single_page(&pool.tree, allocation)
    } else {
        error = page_allocator.free_2_exp_n_pages(&pool.tree, allocation, log2_page_count)
    }
    expect_allocator_call_completed(t, pool)
    if error == .None {
        return unregister_test_allocation(t, pool, allocation, log2_page_count)
    }
    return false
}

release_test_pool_allocations :: proc(t: ^testing.T, pool: ^Test_Pool) {
    for range_index in 0..<pool.range_count {
        for page in u64(0)..<pool.page_count[range_index] {
            if pool.occupied[range_index][page] {
                allocation := page_ptr_at(rawptr(raw_data(pool.memory[range_index])), page)
                error := page_allocator.free_single_page(&pool.tree, allocation)
                if testing.expect(t, error == .None, "cleanup could not free a page still marked allocated") {
                    pool.occupied[range_index][page] = false
                    pool.live_page_count -= 1
                }
            }
        }
    }

    testing.expect(t, pool.live_page_count == 0, "test cleanup left pages marked allocated")
    expect_lock_callbacks_balanced(t, pool)
    expect_metadata_accounting_consistent(t, pool.metadata_tracker)
}

model_can_allocate :: proc(pool: ^Test_Pool, log2_page_count: u64) -> bool {
    requested_pages := u64(1) << log2_page_count
    requested_bytes := uintptr(requested_pages * PAGE_SIZE)

    for range_index in 0..<pool.range_count {
        if requested_pages > pool.page_count[range_index] {
            continue
        }
        range_base := uintptr(raw_data(pool.memory[range_index]))
        final_start := pool.page_count[range_index] - requested_pages
        for first_page in u64(0)..=final_start {
            candidate := range_base + uintptr(first_page*PAGE_SIZE)
            if candidate % requested_bytes != 0 {
                continue
            }
            available := true
            for page in first_page..<first_page+requested_pages {
                if pool.occupied[range_index][page] {
                    available = false
                    break
                }
            }
            if available {
                return true
            }
        }
    }
    return false
}


concurrent_allocation_worker_proc :: proc(t: ^thread.Thread) {
    worker := cast(^Concurrent_Allocation_Worker)t.data

    // Install the same test allocator adapter used by
    // the creating test scope. The tree mutex serializes allocator mutations.
    previous_allocator := context.allocator
    context.allocator = worker.metadata_allocator
    defer context.allocator = previous_allocator

    for i in 0..<CONCURRENT_ALLOCATIONS_PER_WORKER {
        allocation, success := page_allocator.alloc_single_page(worker.tree)
        if success {
            worker.allocations[i] = allocation
            worker.success_count += 1
        }
    }
}

@(test)
concurrent_allocations_are_serialized_and_never_overlap :: proc(t: ^testing.T) {
    if !testing.expect(t, thread.IS_SUPPORTED, "this platform does not support the concurrent allocator test") {
        return
    }

    env, env_ok := begin_test_environment(t)
    if !env_ok {
        return
    }
    defer end_test_environment(t, env)
    context.allocator = test_metadata_allocator(&env.tracker)

    pool, pool_ok := make_test_pool(t, 10, env.tracker.backing_allocator)
    if !pool_ok {
        return
    }
    defer destroy_test_pool(&pool)
    defer release_test_pool_allocations(t, &pool)

    workers: [CONCURRENT_WORKER_COUNT]Concurrent_Allocation_Worker
    threads: [CONCURRENT_WORKER_COUNT]^thread.Thread
    started := 0

    for i in 0..<CONCURRENT_WORKER_COUNT {
        workers[i].tree = &pool.tree
        workers[i].metadata_allocator = context.allocator
        worker_thread := thread.create(concurrent_allocation_worker_proc)
        if !testing.expect(t, worker_thread != nil, "could not create an allocator stress-test thread") {
            break
        }
        worker_thread.data = rawptr(&workers[i])
        threads[i] = worker_thread
        thread.start(worker_thread)
        started += 1
    }

    for i in 0..<started {
        thread.join(threads[i])
        thread.destroy(threads[i])
    }

    all_threads_started := testing.expect(
        t,
        started == CONCURRENT_WORKER_COUNT,
        "not all allocator stress-test threads were started",
    )
    all_allocations_registered := true
    for worker_index in 0..<started {
        worker := &workers[worker_index]
        if !testing.expect(
            t,
            worker.success_count == CONCURRENT_ALLOCATIONS_PER_WORKER,
            "a concurrent worker could not allocate its expected share of the pool",
        ) {
            all_allocations_registered = false
        }
        for allocation_index in 0..<worker.success_count {
            allocation := worker.allocations[allocation_index]
            if !testing.expect(t, allocation != nil, "a concurrent worker recorded a nil allocation") {
                all_allocations_registered = false
                continue
            }
            if !register_test_allocation(t, &pool, allocation, 0) {
                all_allocations_registered = false
            }
        }
    }

    if !all_threads_started || !all_allocations_registered {
        return
    }

    testing.expect(
        t,
        pool.live_page_count == u64(started*CONCURRENT_ALLOCATIONS_PER_WORKER),
        "concurrent allocation results did not account for every allocated page",
    )
    _, extra_success := test_alloc_single(t, &pool)
    testing.expect(t, !extra_success, "concurrent allocations left unexpected free capacity")
    expect_lock_callbacks_balanced(t, &pool)

    for worker_index in 0..<started {
        worker := &workers[worker_index]
        for allocation_index in 0..<worker.success_count {
            allocation := worker.allocations[allocation_index]
            if allocation != nil {
                _ = test_free_block(t, &pool, allocation, 0)
            }
        }
    }

    full_pool, full_pool_success := test_alloc_block(t, &pool, 10)
    if testing.expect(t, full_pool_success, "concurrent allocation/free did not restore the complete pool") {
        testing.expect(t, test_free_block(t, &pool, full_pool, 10), "freeing the restored pool failed")
    }
    expect_lock_callbacks_balanced(t, &pool)
}

@(test)
empty_range_set_has_no_allocatable_pages :: proc(t: ^testing.T) {
    env, env_ok := begin_test_environment(t)
    if !env_ok {
        return
    }
    defer end_test_environment(t, env)
    context.allocator = test_metadata_allocator(&env.tracker)

    tree: page_allocator.Page_Range_Tree
    tree.lock = env.tracker.lock_context
    env.tracker.lock_initializing = true
    empty_ranges := [1][]u8{nil}
    init_error := page_allocator.init_page_allocator(
        &tree,
        empty_ranges[:0],
        test_lock,
        test_unlock,
    )
    env.tracker.lock_initializing = false
    if !testing.expect(t, init_error == .None, "initializing an empty range set failed") {
        return
    }

    allocation, success := page_allocator.alloc_single_page(&tree)
    testing.expect(t, !success && allocation == nil, "empty range set returned a single page")
    allocation, success = page_allocator.alloc_2_exp_n_pages(&tree, 4)
    testing.expect(t, !success && allocation == nil, "empty range set returned a multi-page block")
    testing.expect(t, env.tracker.lock_errors == 0, "empty-tree operations misused the lock callbacks")
    testing.expect(t, !env.tracker.lock_locked, "empty-tree operation returned with the lock held")
}

@(test)
single_page_allocations_are_unique_and_capacity_is_recovered :: proc(t: ^testing.T) {
    env, env_ok := begin_test_environment(t)
    if !env_ok {
        return
    }
    defer end_test_environment(t, env)
    context.allocator = test_metadata_allocator(&env.tracker)

    pool, pool_ok := make_test_pool(t, 5, env.tracker.backing_allocator)
    if !pool_ok {
        return
    }
    defer destroy_test_pool(&pool)
    defer release_test_pool_allocations(t, &pool)

    allocations: [32]rawptr
    for i in 0..<32 {
        allocation, success := test_alloc_single(t, &pool)
        if !testing.expect(t, success, "allocator ran out of pages before the pool was full") {
            return
        }
        expect_pool_allocation(t, &pool, allocation, 0)
        allocations[i] = allocation
    }

    _, extra_single_success := test_alloc_single(t, &pool)
    testing.expect(t, !extra_single_success, "allocator succeeded after every page had been allocated")
    _, extra_block_success := test_alloc_block(t, &pool, 0)
    testing.expect(t, !extra_block_success, "power-of-two allocation succeeded after the pool was exhausted")

    freed_page := allocations[13]
    testing.expect(t, test_free_block(t, &pool, freed_page, 0), "free_single_page reported an error for a live allocation")

    replacement, success := test_alloc_block(t, &pool, 0)
    if !testing.expect(t, success, "a freed page could not be allocated again") {
        return
    }
    testing.expect(t, replacement == freed_page, "the only free page was not made available again")

    testing.expect(
        t,
        test_free_block(t, &pool, replacement, 0),
        "free_single_page could not free a page allocated through alloc_2_exp_n_pages",
    )
    replacement, success = test_alloc_single(t, &pool)
    if !testing.expect(t, success, "alloc_single_page could not reuse a page freed through the single-page API") {
        return
    }
    testing.expect(t, replacement == freed_page, "the only free page was not reused")
    _, extra_single_success = test_alloc_single(t, &pool)
    testing.expect(t, !extra_single_success, "allocator reported free capacity after the replacement allocation")

    free_error := page_allocator.free_2_exp_n_pages(&pool.tree, replacement, 0)
    if testing.expect(t, free_error == .None, "free_2_exp_n_pages could not free a one-page allocation") {
        _ = unregister_test_allocation(t, &pool, replacement, 0)
    }
}

@(test)
power_of_two_allocations_are_aligned_reusable_and_exhaust_the_pool :: proc(t: ^testing.T) {
    env, env_ok := begin_test_environment(t)
    if !env_ok {
        return
    }
    defer end_test_environment(t, env)
    context.allocator = test_metadata_allocator(&env.tracker)

    pool, pool_ok := make_test_pool(t, 10, env.tracker.backing_allocator)
    if !pool_ok {
        return
    }
    defer destroy_test_pool(&pool)
    defer release_test_pool_allocations(t, &pool)

    for log2_size in u64(0)..=pool.log2_page_count {
        allocation, success := test_alloc_block(t, &pool, log2_size)
        if !testing.expect(t, success, "a power-of-two allocation that fits in the empty pool failed") {
            return
        }
        expect_pool_allocation(t, &pool, allocation, log2_size)

        if log2_size == pool.log2_page_count {
            _, another_success := test_alloc_single(t, &pool)
            testing.expect(t, !another_success, "a full-pool allocation left unexpected capacity")
        }

        testing.expect(t, test_free_block(t, &pool, allocation, log2_size), "freeing a power-of-two allocation failed")
    }

    full_pool, success := test_alloc_block(t, &pool, pool.log2_page_count)
    if !testing.expect(t, success, "the full pool could not be allocated after the size sweep") {
        return
    }
    expect_pool_allocation(t, &pool, full_pool, pool.log2_page_count)
    testing.expect(t, test_free_block(t, &pool, full_pool, pool.log2_page_count), "freeing the final full-pool allocation failed")

    _, oversize_success := test_alloc_block(t, &pool, pool.log2_page_count+1)
    testing.expect(t, !oversize_success, "an allocation larger than the initialized pool succeeded")
}

@(test)
metadata_usage_stabilizes_after_repeated_allocate_free_cycles :: proc(t: ^testing.T) {
    env, env_ok := begin_test_environment(t)
    if !env_ok {
        return
    }
    defer end_test_environment(t, env)
    context.allocator = test_metadata_allocator(&env.tracker)

    pool, pool_ok := make_test_pool(t, 10, env.tracker.backing_allocator)
    if !pool_ok {
        return
    }
    defer destroy_test_pool(&pool)
    defer release_test_pool_allocations(t, &pool)

    steady_metadata: Metadata_Allocation_Snapshot
    allocations: [1024]rawptr

    // The first pass may grow reusable metadata storage. Identical subsequent
    // passes must not keep increasing the amount of live metadata.
    for cycle in 0..<4 {
        for i in 0..<1024 {
            allocation, success := test_alloc_single(t, &pool)
            if !testing.expect(t, success, "metadata warm-up could not allocate the full page pool") {
                return
            }
            allocations[i] = allocation
        }

        _, exhausted_success := test_alloc_single(t, &pool)
        testing.expect(t, !exhausted_success, "metadata warm-up left unexpected free pages")

        for i in 0..<1024 {
            index := (i * 257) % 1024
            if !testing.expect(
                t,
                test_free_block(t, &pool, allocations[index], 0),
                "repeated metadata workload could not free an allocated page",
            ) {
                return
            }
        }
        testing.expect(t, pool.live_page_count == 0, "metadata workload did not return all pages to the free state")

        if cycle == 0 {
            steady_metadata = capture_metadata_snapshot(&env.tracker)
        } else {
            expect_metadata_snapshot(
                t,
                &env.tracker,
                steady_metadata,
                "identical allocation/free cycles changed the outstanding metadata footprint",
            )
        }
    }
}

@(test)
partial_frees_preserve_neighbors_and_coalesce_fragmented_space :: proc(t: ^testing.T) {
    env, env_ok := begin_test_environment(t)
    if !env_ok {
        return
    }
    defer end_test_environment(t, env)
    context.allocator = test_metadata_allocator(&env.tracker)

    pool, pool_ok := make_test_pool(t, 6, env.tracker.backing_allocator)
    if !pool_ok {
        return
    }
    defer destroy_test_pool(&pool)
    defer release_test_pool_allocations(t, &pool)

    whole, success := test_alloc_block(t, &pool, 6)
    if !testing.expect(t, success, "could not allocate the complete 64-page pool") {
        return
    }
    testing.expect(t, test_free_block(t, &pool, page_ptr_at(whole, 56), 3), "freeing the trailing 8 pages failed")
    testing.expect(t, test_free_block(t, &pool, page_ptr_at(whole, 52), 2), "freeing the trailing 4 pages failed")
    testing.expect(t, test_free_block(t, &pool, page_ptr_at(whole, 50), 1), "freeing the trailing 2 pages failed")

    _, too_large_success := test_alloc_block(t, &pool, 5)
    testing.expect(t, !too_large_success, "a 32-page allocation succeeded when only 14 pages were free")

    tail_8, tail_8_success := test_alloc_block(t, &pool, 3)
    if !testing.expect(t, tail_8_success, "the released 8-page range could not be allocated") {
        return
    }
    tail_4, tail_4_success := test_alloc_block(t, &pool, 2)
    if !testing.expect(t, tail_4_success, "the released 4-page range could not be allocated") {
        return
    }
    tail_2, tail_2_success := test_alloc_block(t, &pool, 1)
    if !testing.expect(t, tail_2_success, "the released 2-page range could not be allocated") {
        return
    }

    expect_pool_allocation(t, &pool, tail_8, 3)
    expect_pool_allocation(t, &pool, tail_4, 2)
    expect_pool_allocation(t, &pool, tail_2, 1)
    testing.expect(t, allocation_is_in_subrange(tail_8, 3, page_ptr_at(whole, 50), 14), "8-page allocation escaped the released tail")
    testing.expect(t, allocation_is_in_subrange(tail_4, 2, page_ptr_at(whole, 50), 14), "4-page allocation escaped the released tail")
    testing.expect(t, allocation_is_in_subrange(tail_2, 1, page_ptr_at(whole, 50), 14), "2-page allocation escaped the released tail")
    testing.expect(t, !allocations_overlap(tail_8, 3, tail_4, 2), "tail allocations overlapped")
    testing.expect(t, !allocations_overlap(tail_8, 3, tail_2, 1), "tail allocations overlapped")
    testing.expect(t, !allocations_overlap(tail_4, 2, tail_2, 1), "tail allocations overlapped")

    _, no_capacity_success := test_alloc_single(t, &pool)
    testing.expect(t, !no_capacity_success, "allocator exposed pages beyond the 14-page released tail")

    // The first 50 pages still belong to the original 64-page allocation.
    // Release them as 32 + 16 + 2 before asking the allocator to hand those
    // blocks back; the trailing 14 pages above have already been reallocated.
    testing.expect(t, test_free_block(t, &pool, whole, 5), "freeing the first 32 pages failed")
    testing.expect(t, test_free_block(t, &pool, page_ptr_at(whole, 32), 4), "freeing the next 16 pages failed")
    testing.expect(t, test_free_block(t, &pool, page_ptr_at(whole, 48), 1), "freeing the final 2 pages failed")

    remaining_32, remaining_32_success := test_alloc_block(t, &pool, 5)
    if !testing.expect(t, remaining_32_success, "the remaining 50-page region could not provide its first 32-page block") {
        return
    }
    remaining_16, remaining_16_success := test_alloc_block(t, &pool, 4)
    if !testing.expect(t, remaining_16_success, "the remaining 50-page region could not provide its next 16-page block") {
        return
    }
    remaining_2, remaining_2_success := test_alloc_block(t, &pool, 1)
    if !testing.expect(t, remaining_2_success, "the remaining 50-page region could not provide its final 2-page block") {
        return
    }
    testing.expect(t, allocation_is_in_subrange(remaining_32, 5, whole, 50), "32-page allocation escaped the remaining 50-page region")
    testing.expect(t, allocation_is_in_subrange(remaining_16, 4, whole, 50), "16-page allocation escaped the remaining 50-page region")
    testing.expect(t, allocation_is_in_subrange(remaining_2, 1, whole, 50), "2-page allocation escaped the remaining 50-page region")
    testing.expect(t, !allocations_overlap(remaining_32, 5, remaining_16, 4), "remaining 32-page and 16-page allocations overlapped")
    testing.expect(t, !allocations_overlap(remaining_32, 5, remaining_2, 1), "remaining 32-page and 2-page allocations overlapped")
    testing.expect(t, !allocations_overlap(remaining_16, 4, remaining_2, 1), "remaining 16-page and 2-page allocations overlapped")
    _, exact_50_exhausted_success := test_alloc_single(t, &pool)
    testing.expect(t, !exact_50_exhausted_success, "the three allocations did not consume the remaining 50 pages")

    testing.expect(t, test_free_block(t, &pool, remaining_32, 5), "freeing the remaining 32-page block failed")
    testing.expect(t, test_free_block(t, &pool, remaining_16, 4), "freeing the remaining 16-page block failed")
    testing.expect(t, test_free_block(t, &pool, remaining_2, 1), "freeing the remaining 2-page block failed")
    testing.expect(t, test_free_block(t, &pool, tail_8, 3), "freeing the allocated 8-page tail failed")
    testing.expect(t, test_free_block(t, &pool, tail_4, 2), "freeing the allocated 4-page tail failed")
    testing.expect(t, test_free_block(t, &pool, tail_2, 1), "freeing the allocated 2-page tail failed")

    whole, success = test_alloc_block(t, &pool, 6)
    if !testing.expect(t, success, "adjacent free ranges did not coalesce back into 64 pages") {
        return
    }

    for page in 0..<64 {
        if page % 2 == 0 {
            testing.expect(
                t,
                test_free_block(t, &pool, page_ptr_at(whole, u64(page)), 0),
                "freeing an alternating page failed",
            )
        }
    }

    _, two_page_success := test_alloc_block(t, &pool, 1)
    testing.expect(t, !two_page_success, "a 2-page allocation succeeded across alternating free pages")

    even_allocations: [32]rawptr
    for i in 0..<32 {
        allocation, page_success := test_alloc_single(t, &pool)
        if !testing.expect(t, page_success, "an available alternating page could not be allocated") {
            return
        }
        page_offset := (uintptr(allocation) - uintptr(whole)) / uintptr(PAGE_SIZE)
        testing.expect(t, page_offset % 2 == 0, "an allocation used an odd page that should still be occupied")
        for j in 0..<i {
            testing.expect(t, allocation != even_allocations[j], "alternating-page allocations overlapped")
        }
        even_allocations[i] = allocation
    }

    _, no_even_pages_success := test_alloc_single(t, &pool)
    testing.expect(t, !no_even_pages_success, "all alternating free pages were consumed but allocation still succeeded")

    for i in 0..<32 {
        testing.expect(t, test_free_block(t, &pool, even_allocations[i], 0), "freeing an allocated alternating page failed")
    }
    for page in 0..<64 {
        if page % 2 == 1 {
            testing.expect(
                t,
                test_free_block(t, &pool, page_ptr_at(whole, u64(page)), 0),
                "freeing the remaining alternating page failed",
            )
        }
    }

    whole_again, whole_again_success := test_alloc_block(t, &pool, 6)
    if !testing.expect(t, whole_again_success, "the fully released pool did not coalesce into one 64-page allocation") {
        return
    }
    testing.expect(t, whole_again == whole, "the only available 64-page range was not returned")

    middle_free := page_ptr_at(whole_again, 16)
    testing.expect(t, test_free_block(t, &pool, middle_free, 4), "freeing an aligned allocation from the middle of a live block failed")
    middle_replacement, middle_replacement_success := test_alloc_block(t, &pool, 4)
    if !testing.expect(t, middle_replacement_success, "the freed middle block could not be allocated") {
        return
    }
    testing.expect(t, middle_replacement == middle_free, "the only available block was not the freed middle range")
    _, outside_middle_success := test_alloc_single(t, &pool)
    testing.expect(t, !outside_middle_success, "freeing a middle block incorrectly released one of its neighbors")
    testing.expect(t, test_free_block(t, &pool, middle_replacement, 4), "freeing the reallocated middle block failed")

    // The first and last portions of the original 64-page allocation are still
    // allocated. Release them before expecting the entire range to be reusable.
    testing.expect(t, test_free_block(t, &pool, whole_again, 4), "freeing the first 16-page neighbor failed")
    testing.expect(t, test_free_block(t, &pool, page_ptr_at(whole_again, 32), 5), "freeing the trailing 32-page neighbor failed")

    whole_final, whole_final_success := test_alloc_block(t, &pool, 6)
    if !testing.expect(t, whole_final_success, "the middle free did not coalesce with its allocated neighbors") {
        return
    }
    testing.expect(t, whole_final == whole_again, "the coalesced range changed its base address")
    testing.expect(t, test_free_block(t, &pool, whole_final, 6), "freeing the final coalesced range failed")
}

@(test)
multiple_ranges_contribute_capacity_without_overlapping_allocations :: proc(t: ^testing.T) {
    env, env_ok := begin_test_environment(t)
    if !env_ok {
        return
    }
    defer end_test_environment(t, env)
    context.allocator = test_metadata_allocator(&env.tracker)

    pool, pool_ok := make_test_pool(t, 4, env.tracker.backing_allocator, 2)
    if !pool_ok {
        return
    }
    defer destroy_test_pool(&pool)
    defer release_test_pool_allocations(t, &pool)

    _, spanning_success := test_alloc_block(t, &pool, 5)
    testing.expect(
        t,
        !spanning_success,
        "allocator combined two disjoint 16-page ranges into one 32-page allocation",
    )

    allocations: [32]rawptr
    for i in 0..<32 {
        allocation, success := test_alloc_single(t, &pool)
        if !testing.expect(t, success, "allocator did not account for all pages across both ranges") {
            return
        }
        for j in 0..<i {
            testing.expect(t, allocation != allocations[j], "allocations from multiple ranges overlapped")
        }
        allocations[i] = allocation
    }

    _, extra_single_success := test_alloc_single(t, &pool)
    testing.expect(t, !extra_single_success, "allocator exceeded the combined capacity of the supplied ranges")

    for i in 0..<32 {
        testing.expect(t, test_free_block(t, &pool, allocations[i], 0), "freeing a page from the combined ranges failed")
    }

    first_block, success := test_alloc_block(t, &pool, 4)
    if !testing.expect(t, success, "a 16-page block could not be allocated after all pages were freed") {
        return
    }
	second_block: rawptr
    second_block, success = test_alloc_block(t, &pool, 4)
    if !testing.expect(t, success, "the second 16-page block could not be allocated") {
        return
    }

    testing.expect(t, !allocations_overlap(first_block, 4, second_block, 4), "the two 16-page allocations overlapped")
    _, extra_block_success := test_alloc_block(t, &pool, 4)
    testing.expect(t, !extra_block_success, "a third 16-page allocation exceeded the combined pool capacity")
    testing.expect(t, test_free_block(t, &pool, first_block, 4), "freeing the first 16-page allocation failed")
    testing.expect(t, test_free_block(t, &pool, second_block, 4), "freeing the second 16-page allocation failed")
}

@(test)
single_page_allocations_remain_unique_across_a_1024_page_pool :: proc(t: ^testing.T) {
    env, env_ok := begin_test_environment(t)
    if !env_ok {
        return
    }
    defer end_test_environment(t, env)
    context.allocator = test_metadata_allocator(&env.tracker)

    pool, pool_ok := make_test_pool(t, 10, env.tracker.backing_allocator)
    if !pool_ok {
        return
    }
    defer destroy_test_pool(&pool)
    defer release_test_pool_allocations(t, &pool)

    allocations: [1024]rawptr
    for i in 0..<1024 {
        allocation, success := test_alloc_single(t, &pool)
        if !testing.expect(t, success, "single-page allocation failed before all 1024 pages were consumed") {
            return
        }
        allocations[i] = allocation
    }

    _, exhausted_success := test_alloc_single(t, &pool)
    testing.expect(t, !exhausted_success, "allocator returned a page after all 1024 pages were allocated")

    for i in 0..<1024 {
        index := (i * 37) % 1024
        testing.expect(t, test_free_block(t, &pool, allocations[index], 0), "freeing a page in the permuted release order failed")
    }

    whole, success := test_alloc_block(t, &pool, 10)
    if !testing.expect(t, success, "all 1024 freed pages did not coalesce into one aligned allocation") {
        return
    }
    expect_pool_allocation(t, &pool, whole, 10)
    testing.expect(t, test_free_block(t, &pool, whole, 10), "freeing the coalesced 1024-page allocation failed")
}

@(test)
large_blocks_can_be_split_at_the_512_page_boundary_and_recombined :: proc(t: ^testing.T) {
    env, env_ok := begin_test_environment(t)
    if !env_ok {
        return
    }
    defer end_test_environment(t, env)
    context.allocator = test_metadata_allocator(&env.tracker)

    pool, pool_ok := make_test_pool(t, 10, env.tracker.backing_allocator)
    if !pool_ok {
        return
    }
    defer destroy_test_pool(&pool)
    defer release_test_pool_allocations(t, &pool)

    whole, success := test_alloc_block(t, &pool, 10)
    if !testing.expect(t, success, "could not allocate the full 1024-page region") {
        return
    }

    testing.expect(t, test_free_block(t, &pool, whole, 9), "freeing the first 512-page half failed")
    testing.expect(t, test_free_block(t, &pool, page_ptr_at(whole, 512), 9), "freeing the second 512-page half failed")

    first_half, first_half_success := test_alloc_block(t, &pool, 9)
    if !testing.expect(t, first_half_success, "the first 512-page half could not be allocated") {
        return
    }
    second_half, second_half_success := test_alloc_block(t, &pool, 9)
    if !testing.expect(t, second_half_success, "the second 512-page half could not be allocated") {
        return
    }
    testing.expect(t, !allocations_overlap(first_half, 9, second_half, 9), "the two 512-page allocations overlapped")

    _, extra_success := test_alloc_single(t, &pool)
    testing.expect(t, !extra_success, "allocator exposed capacity while both 512-page halves were allocated")

    testing.expect(t, test_free_block(t, &pool, first_half, 9), "freeing the first reallocated half failed")
    testing.expect(t, test_free_block(t, &pool, second_half, 9), "freeing the second reallocated half failed")

    whole_again, whole_again_success := test_alloc_block(t, &pool, 10)
    if !testing.expect(t, whole_again_success, "the adjacent 512-page halves did not recombine into 1024 pages") {
        return
    }
    testing.expect(t, whole_again == whole, "the only available 1024-page allocation changed its base address")
    testing.expect(t, test_free_block(t, &pool, whole_again, 10), "freeing the recombined allocation failed")
}

@(test)
non_power_of_two_ranges_expose_exact_page_capacity_without_cross_range_spans :: proc(t: ^testing.T) {
    env, env_ok := begin_test_environment(t)
    if !env_ok {
        return
    }
    defer end_test_environment(t, env)
    context.allocator = test_metadata_allocator(&env.tracker)

    page_counts := [2]u64{37, 73}
    pool, pool_ok := make_test_pool_with_page_counts(
        t,
        page_counts,
        2,
        64,
        env.tracker.backing_allocator,
    )
    if !pool_ok {
        return
    }
    defer destroy_test_pool(&pool)
    defer release_test_pool_allocations(t, &pool)

    _, too_large_success := test_alloc_block(t, &pool, 7)
    testing.expect(t, !too_large_success, "a 128-page allocation incorrectly combined two disjoint ranges")

    aligned_block, success := test_alloc_block(t, &pool, 6)
    if !testing.expect(t, success, "the aligned 64-page block in the 73-page range could not be allocated") {
        return
    }
    testing.expect(
        t,
        allocation_is_in_subrange(aligned_block, 6, rawptr(raw_data(pool.memory[1])), 73),
        "64-page allocation did not come wholly from the range large enough to contain it",
    )
    testing.expect(t, test_free_block(t, &pool, aligned_block, 6), "freeing the aligned 64-page allocation failed")

    allocations: [110]rawptr
    for i in 0..<110 {
        allocation, success := test_alloc_single(t, &pool)
        if !testing.expect(t, success, "allocator failed before consuming the exact capacity of irregular ranges") {
            return
        }
        allocations[i] = allocation
    }

    _, exhausted_success := test_alloc_single(t, &pool)
    testing.expect(t, !exhausted_success, "allocator exceeded the 37 + 73 page capacity")

    for i in 0..<110 {
        index := (i * 17) % 110
        testing.expect(t, test_free_block(t, &pool, allocations[index], 0), "freeing an irregular-range page failed")
    }

    for i in 0..<110 {
        allocation, reused_success := test_alloc_single(t, &pool)
        if !testing.expect(t, reused_success, "a page could not be reused after every irregular-range page was freed") {
            return
        }
        allocations[i] = allocation
    }
    for i in 0..<110 {
        testing.expect(t, test_free_block(t, &pool, allocations[i], 0), "freeing a reused irregular-range page failed")
    }
}

@(test)
coarse_block_round_trips_do_not_retain_transient_metadata :: proc(t: ^testing.T) {
    env, env_ok := begin_test_environment(t)
    if !env_ok {
        return
    }
    defer end_test_environment(t, env)
    context.allocator = test_metadata_allocator(&env.tracker)

    pool, pool_ok := make_test_pool(t, 9, env.tracker.backing_allocator)
    if !pool_ok {
        return
    }
    defer destroy_test_pool(&pool)
    defer release_test_pool_allocations(t, &pool)

    baseline_count := metadata_live_count(&env.tracker)
    baseline_bytes := metadata_live_bytes(&env.tracker)
    for cycle in 0..<16 {
        allocation, success := test_alloc_block(t, &pool, 9)
        if !testing.expect(t, success, "a complete aligned 512-page allocation failed") {
            return
        }
        expect_pool_allocation(t, &pool, allocation, 9)
        testing.expect(t, test_free_block(t, &pool, allocation, 9), "freeing a complete aligned 512-page allocation failed")
        testing.expect(t, pool.live_page_count == 0, "coarse allocation round trip left pages marked allocated")
        expect_metadata_footprint(
            t,
            &env.tracker,
            baseline_count,
            baseline_bytes,
            "a coarse allocation/free round trip retained transient metadata allocations",
        )
    }
}

@(test)
fragmented_free_pages_do_not_satisfy_contiguous_block_requests :: proc(t: ^testing.T) {
    env, env_ok := begin_test_environment(t)
    if !env_ok {
        return
    }
    defer end_test_environment(t, env)
    context.allocator = test_metadata_allocator(&env.tracker)

    pool, pool_ok := make_test_pool(t, 7, env.tracker.backing_allocator)
    if !pool_ok {
        return
    }
    defer destroy_test_pool(&pool)
    defer release_test_pool_allocations(t, &pool)

    allocations: [128]rawptr
    for i in 0..<128 {
        allocation, success := test_alloc_single(t, &pool)
        if !testing.expect(t, success, "single-page allocation failed before the 128-page pool was full") {
            return
        }
        allocations[i] = allocation
    }

    for i in 0..<128 {
        if i%2 == 0 {
            testing.expect(t, test_free_block(t, &pool, allocations[i], 0), "freeing an alternating page failed")
        }
    }

    testing.expect(t, pool.live_page_count == 64, "alternating frees did not leave exactly half the pool allocated")
    _, fragmented_pair_success := test_alloc_block(t, &pool, 1)
    testing.expect(
        t,
        !fragmented_pair_success,
        "allocator combined separated free pages into a contiguous two-page allocation",
    )

    replacements: [64]rawptr
    for i in 0..<64 {
        allocation, success := test_alloc_single(t, &pool)
        if !testing.expect(t, success, "allocator could not reuse all individually free fragmented pages") {
            return
        }
        replacements[i] = allocation
    }
    _, exhausted_success := test_alloc_single(t, &pool)
    testing.expect(t, !exhausted_success, "allocator reported capacity after all 128 pages were allocated again")

    replacement_index := 0
    for i in 0..<128 {
        if i%2 == 0 {
            testing.expect(
                t,
                test_free_block(t, &pool, replacements[replacement_index], 0),
                "freeing a replacement page failed",
            )
            replacement_index += 1
        } else {
            testing.expect(t, test_free_block(t, &pool, allocations[i], 0), "freeing an original odd page failed")
        }
    }

    whole, whole_success := test_alloc_block(t, &pool, 7)
    if testing.expect(t, whole_success, "all fragmented pages did not coalesce into the complete 128-page block") {
        expect_pool_allocation(t, &pool, whole, 7)
        testing.expect(t, test_free_block(t, &pool, whole, 7), "freeing the reassembled 128-page block failed")
    }
}

@(test)
contiguous_overlapping_and_empty_input_ranges_have_union_semantics :: proc(t: ^testing.T) {
    env, env_ok := begin_test_environment(t)
    if !env_ok {
        return
    }
    defer end_test_environment(t, env)
    context.allocator = test_metadata_allocator(&env.tracker)

    contiguous_pool, contiguous_ok := make_layout_test_pool(
        t,
        64,
        64,
        [3]u64{0, 32, 0},
        [3]u64{32, 32, 0},
        2,
        env.tracker.backing_allocator,
    )
    if contiguous_ok {
        whole, success := test_alloc_block(t, &contiguous_pool, 6)
        if testing.expect(
            t,
            success,
            "two adjacent input ranges could not satisfy one allocation spanning their shared boundary",
        ) {
            testing.expect(t, whole == rawptr(raw_data(contiguous_pool.memory[0])), "the only aligned contiguous allocation had an unexpected base")
            testing.expect(t, test_free_block(t, &contiguous_pool, whole, 6), "freeing an allocation spanning adjacent input ranges failed")
        }
        release_test_pool_allocations(t, &contiguous_pool)
        destroy_test_pool(&contiguous_pool)
    }

    reversed_contiguous_pool, reversed_contiguous_ok := make_layout_test_pool(
        t,
        64,
        64,
        [3]u64{32, 0, 0},
        [3]u64{32, 32, 0},
        2,
        env.tracker.backing_allocator,
    )
    if reversed_contiguous_ok {
        whole, success := test_alloc_block(t, &reversed_contiguous_pool, 6)
        if testing.expect(
            t,
            success,
            "adjacent ranges submitted in reverse address order could not satisfy one spanning allocation",
        ) {
            testing.expect(
                t,
                whole == rawptr(raw_data(reversed_contiguous_pool.memory[0])),
                "reverse-ordered adjacent ranges did not expose the complete contiguous interval",
            )
            testing.expect(
                t,
                test_free_block(t, &reversed_contiguous_pool, whole, 6),
                "freeing a spanning allocation from reverse-ordered adjacent ranges failed",
            )
        }
        release_test_pool_allocations(t, &reversed_contiguous_pool)
        destroy_test_pool(&reversed_contiguous_pool)
    }

    overlapping_pool, overlapping_ok := make_layout_test_pool(
        t,
        32,
        64,
        [3]u64{0, 16, 0},
        [3]u64{24, 16, 0},
        2,
        env.tracker.backing_allocator,
    )
    if overlapping_ok {
        allocations: [32]rawptr
        allocation_count := 0
        for i in 0..<32 {
            allocation, success := test_alloc_single(t, &overlapping_pool)
            if !testing.expect(t, success, "overlapping input ranges lost allocatable capacity") {
                break
            }
            allocations[i] = allocation
            allocation_count += 1
        }
        _, extra_success := test_alloc_single(t, &overlapping_pool)
        testing.expect(t, !extra_success, "the same physical pages were counted twice because input ranges overlapped")
        for i in 0..<allocation_count {
            testing.expect(t, test_free_block(t, &overlapping_pool, allocations[i], 0), "freeing a page from overlapping input ranges failed")
        }
        testing.expect(t, overlapping_pool.live_page_count == 0, "overlapping-range test did not return all pages to the free state")
        release_test_pool_allocations(t, &overlapping_pool)
        destroy_test_pool(&overlapping_pool)
    }

    reversed_overlap_pool, reversed_overlap_ok := make_layout_test_pool(
        t,
        32,
        64,
        [3]u64{16, 0, 0},
        [3]u64{16, 24, 0},
        2,
        env.tracker.backing_allocator,
    )
    if reversed_overlap_ok {
        allocations: [32]rawptr
        allocation_count := 0
        for i in 0..<32 {
            allocation, success := test_alloc_single(t, &reversed_overlap_pool)
            if !testing.expect(t, success, "reverse-ordered overlapping ranges lost part of their union") {
                break
            }
            allocations[i] = allocation
            allocation_count += 1
        }
        _, extra_success := test_alloc_single(t, &reversed_overlap_pool)
        testing.expect(t, !extra_success, "reverse-ordered overlapping ranges counted shared pages twice")
        for i in 0..<allocation_count {
            testing.expect(
                t,
                test_free_block(t, &reversed_overlap_pool, allocations[i], 0),
                "freeing a page from reverse-ordered overlapping ranges failed",
            )
        }
        testing.expect(t, reversed_overlap_pool.live_page_count == 0, "reverse-overlap test did not release every page")
        release_test_pool_allocations(t, &reversed_overlap_pool)
        destroy_test_pool(&reversed_overlap_pool)
    }

    duplicate_range_pool, duplicate_range_ok := make_layout_test_pool(
        t,
        32,
        64,
        [3]u64{0, 0, 0},
        [3]u64{32, 32, 0},
        2,
        env.tracker.backing_allocator,
    )
    if duplicate_range_ok {
        allocations: [32]rawptr
        allocation_count := 0
        for i in 0..<32 {
            allocation, success := test_alloc_single(t, &duplicate_range_pool)
            if !testing.expect(t, success, "submitting the same range twice reduced available capacity") {
                break
            }
            allocations[i] = allocation
            allocation_count += 1
        }
        _, extra_success := test_alloc_single(t, &duplicate_range_pool)
        testing.expect(t, !extra_success, "submitting an identical range twice counted its pages twice")
        for i in 0..<allocation_count {
            testing.expect(
                t,
                test_free_block(t, &duplicate_range_pool, allocations[i], 0),
                "freeing a page after duplicate range initialization failed",
            )
        }
        release_test_pool_allocations(t, &duplicate_range_pool)
        destroy_test_pool(&duplicate_range_pool)
    }

    empty_range_pool, empty_range_ok := make_layout_test_pool(
        t,
        32,
        32,
        [3]u64{0, 0, 32},
        [3]u64{0, 32, 0},
        3,
        env.tracker.backing_allocator,
    )
    if empty_range_ok {
        allocations: [32]rawptr
        allocation_count := 0
        for i in 0..<32 {
            allocation, success := test_alloc_single(t, &empty_range_pool)
            if !testing.expect(t, success, "a zero-length input range interfered with a valid input range") {
                break
            }
            allocations[i] = allocation
            allocation_count += 1
        }
        _, extra_success := test_alloc_single(t, &empty_range_pool)
        testing.expect(t, !extra_success, "a zero-length input range added phantom capacity")
        for i in 0..<allocation_count {
            testing.expect(t, test_free_block(t, &empty_range_pool, allocations[i], 0), "freeing a page with an empty input range present failed")
        }
        release_test_pool_allocations(t, &empty_range_pool)
        destroy_test_pool(&empty_range_pool)
    }
}

@(test)
metadata_footprint_stabilizes_after_repeated_fragmented_workloads :: proc(t: ^testing.T) {
    env, env_ok := begin_test_environment(t)
    if !env_ok {
        return
    }
    defer end_test_environment(t, env)
    context.allocator = test_metadata_allocator(&env.tracker)

    pool, pool_ok := make_test_pool(t, 10, env.tracker.backing_allocator)
    if !pool_ok {
        return
    }
    defer destroy_test_pool(&pool)
    defer release_test_pool_allocations(t, &pool)

    warm, warm_success := test_alloc_block(t, &pool, 10)
    if !testing.expect(t, warm_success, "metadata warm-up could not allocate the complete 1024-page pool") {
        return
    }
    testing.expect(t, test_free_block(t, &pool, warm, 10), "metadata warm-up could not free the complete 1024-page pool")

    steady_metadata: Metadata_Allocation_Snapshot
    for cycle in 0..<5 {
        whole, whole_success := test_alloc_block(t, &pool, 10)
        if !testing.expect(t, whole_success, "fragmented metadata workload could not allocate the complete pool") {
            return
        }

        released_allocations: [64]rawptr
        for i in 0..<64 {
            page_index := u64((i*29) % 1024)
            allocation := page_ptr_at(whole, page_index)
            if !testing.expect(t, test_free_block(t, &pool, allocation, 0), "fragmented metadata workload could not free a selected page") {
                return
            }
        }

        for i in 0..<64 {
            allocation, success := test_alloc_single(t, &pool)
            if !testing.expect(t, success, "allocator could not reuse the fragmented pages during metadata workload") {
                return
            }
            released_allocations[i] = allocation
        }
        for i in 0..<64 {
            testing.expect(t, test_free_block(t, &pool, released_allocations[i], 0), "freeing a reused fragmented page failed")
        }

        for page in u64(0)..<1024 {
            if pool.occupied[0][page] {
                allocation := page_ptr_at(rawptr(raw_data(pool.memory[0])), page)
                testing.expect(t, test_free_block(t, &pool, allocation, 0), "final fragmented cleanup could not free a remaining page")
            }
        }
        testing.expect(t, pool.live_page_count == 0, "fragmented metadata workload left pages allocated")
        expect_metadata_accounting_consistent(t, &env.tracker)

        if cycle == 0 {
            steady_metadata = capture_metadata_snapshot(&env.tracker)
        } else {
            expect_metadata_snapshot(
                t,
                &env.tracker,
                steady_metadata,
                "repeating an identical fragmented workload changed the outstanding metadata footprint",
            )
        }
    }
}

address_width_case :: proc(t: ^testing.T, address_bits: u64) {
    env, env_ok := begin_test_environment(t)
    if !env_ok {
        return
    }
    defer end_test_environment(t, env)
    context.allocator = test_metadata_allocator(&env.tracker)

    pool, pool_ok := make_test_pool(t, 9, env.tracker.backing_allocator, 1, address_bits)
    if !pool_ok {
        return
    }
    defer destroy_test_pool(&pool)
    defer release_test_pool_allocations(t, &pool)

    full, success := test_alloc_block(t, &pool, 9)
    if !testing.expect(t, success, "full-range allocation failed for a supported address width") {
        return
    }
    testing.expect(t, test_free_block(t, &pool, full, 9), "full-range free failed for a supported address width")

    allocations: [512]rawptr
    for i in 0..<512 {
        allocation, page_success := test_alloc_single(t, &pool)
        if !testing.expect(t, page_success, "single-page allocation failed for a supported address width") {
            return
        }
        allocations[i] = allocation
    }
    for i in 0..<512 {
        index := (i * 13) % 512
        testing.expect(t, test_free_block(t, &pool, allocations[index], 0), "single-page free failed for a supported address width")
    }
    full, success = test_alloc_block(t, &pool, 9)
    if !testing.expect(t, success, "the pool did not coalesce for a supported address width") {
        return
    }
    testing.expect(t, test_free_block(t, &pool, full, 9), "freeing the coalesced pool failed for a supported address width")
}

@(test)
supported_address_widths_preserve_allocation_behavior :: proc(t: ^testing.T) {
    for address_bits in ([2]u64{48, 57}) {
        address_width_case(t, address_bits)
    }
}

@(test)
large_ranges_preserve_allocation_behavior_across_many_subranges :: proc(t: ^testing.T) {
    env, env_ok := begin_test_environment(t)
    if !env_ok {
        return
    }
    defer end_test_environment(t, env)
    context.allocator = test_metadata_allocator(&env.tracker)

    page_counts := [2]u64{33792, 0}
    pool, pool_ok := make_test_pool_with_page_counts(
        t,
        page_counts,
        1,
        512,
        env.tracker.backing_allocator,
    )
    if !pool_ok {
        return
    }
    defer destroy_test_pool(&pool)
    defer release_test_pool_allocations(t, &pool)

    allocations: [33792]rawptr
    for i in 0..<33792 {
        allocation, success := test_alloc_single(t, &pool)
        if !testing.expect(t, success, "single-page allocation failed while populating the 33792-page range") {
            return
        }
        allocations[i] = allocation
    }
    _, exhausted_success := test_alloc_single(t, &pool)
    testing.expect(t, !exhausted_success, "allocator exceeded the 33792-page capacity")

    for i in 0..<33792 {
        index := (i * 7919) % 33792
        if !testing.expect(
            t,
            test_free_block(t, &pool, allocations[index], 0),
            "freeing a page among many adjacent 512-page regions failed",
        ) {
            return
        }
    }
    testing.expect(t, pool.live_page_count == 0, "freeing the populated range did not release every page")

    blocks: [66]rawptr
    for i in 0..<66 {
        block, block_success := test_alloc_block(t, &pool, 9)
        if !testing.expect(t, block_success, "a 512-page block could not be allocated from the large range") {
            return
        }
        for j in 0..<i {
            testing.expect(t, !allocations_overlap(block, 9, blocks[j], 9), "512-page allocations overlapped")
        }
        blocks[i] = block
    }
    _, no_capacity_success := test_alloc_single(t, &pool)
    testing.expect(t, !no_capacity_success, "allocator exposed capacity after all 66 512-page blocks were allocated")

    for i in 0..<66 {
        index := (i * 13) % 66
        testing.expect(t, test_free_block(t, &pool, blocks[index], 9), "freeing a 512-page block from the large range failed")
    }
    testing.expect(t, pool.live_page_count == 0, "freeing all 66 blocks did not restore the entire range")
}

@(test)
initialization_metadata_failures_are_reported_without_stranded_allocations :: proc(t: ^testing.T) {
    for scenario in 0..<2 {
        page_counts: [2]u64
        range_count: int
        alignment_pages: u64
        if scenario == 0 {
            page_counts = [2]u64{512, 0}
            range_count = 1
            alignment_pages = 512
        } else {
            page_counts = [2]u64{37, 73}
            range_count = 2
            alignment_pages = 64
        }

        probe_env, probe_env_ok := begin_test_environment(t)
        if !probe_env_ok {
            return
        }
        context.allocator = test_metadata_allocator(&probe_env.tracker)

        probe_pool, probe_ok := make_test_pool_with_page_counts(
            t,
            page_counts,
            range_count,
            alignment_pages,
            probe_env.tracker.backing_allocator,
        )
        if !testing.expect(t, probe_ok, "control allocator initialization failed") {
            context.allocator = end_test_environment(t, probe_env)
            return
        }
        metadata_allocation_attempts := probe_env.tracker.allocation_attempts
        destroy_test_pool(&probe_pool)
        context.allocator = end_test_environment(t, probe_env)

        if !testing.expect(t, metadata_allocation_attempts > 0, "control initialization did not request metadata allocations") {
            continue
        }

        for fail_at in 1..=metadata_allocation_attempts {
            env, env_ok := begin_test_environment(t)
            if !env_ok {
                return
            }
            context.allocator = test_metadata_allocator(&env.tracker)

            pool, pool_ok := make_test_pool_with_page_counts(
                t,
                page_counts,
                range_count,
                alignment_pages,
                env.tracker.backing_allocator,
                fail_at,
                true,
            )
            testing.expect(t, !pool_ok, "forced failure of an initialization metadata allocation was ignored")
            if pool_ok {
                destroy_test_pool(&pool)
            } else {
                testing.expect(t, metadata_live_count(&env.tracker) == 0, "failed initialization left metadata allocations live")
                testing.expect(t, metadata_live_bytes(&env.tracker) == 0, "failed initialization left metadata bytes live")
            }
            context.allocator = end_test_environment(t, env)
        }
    }
}

@(test)
metadata_allocation_failures_are_reported_and_allocator_recovers :: proc(t: ^testing.T) {
    probe_env, probe_env_ok := begin_test_environment(t)
    if !probe_env_ok {
        return
    }
    context.allocator = test_metadata_allocator(&probe_env.tracker)

    probe_pool, probe_pool_ok := make_test_pool(t, 9, probe_env.tracker.backing_allocator)
    if !testing.expect(t, probe_pool_ok, "control pool initialization failed") {
        context.allocator = end_test_environment(t, probe_env)
        return
    }
    probe_env.tracker.allocation_attempts = 0
    probe_allocation, probe_success := test_alloc_single(t, &probe_pool)
    if !testing.expect(t, probe_success, "control single-page allocation failed") {
        release_test_pool_allocations(t, &probe_pool)
        destroy_test_pool(&probe_pool)
        context.allocator = end_test_environment(t, probe_env)
        return
    }
    allocation_metadata_attempts := probe_env.tracker.allocation_attempts
    testing.expect(t, test_free_block(t, &probe_pool, probe_allocation, 0), "control single-page free failed")
    probe_whole, probe_whole_success := test_alloc_block(t, &probe_pool, 9)
    if testing.expect(t, probe_whole_success, "control allocator could not recover its complete range") {
        testing.expect(t, test_free_block(t, &probe_pool, probe_whole, 9), "control recovered range could not be freed")
    }
    release_test_pool_allocations(t, &probe_pool)
    destroy_test_pool(&probe_pool)
    context.allocator = end_test_environment(t, probe_env)

    testing.expect(t, allocation_metadata_attempts > 0, "control allocation did not request metadata")
    if allocation_metadata_attempts == 0 {
        return
    }

    for fail_at in 1..=allocation_metadata_attempts {
        env, env_ok := begin_test_environment(t)
        if !env_ok {
            return
        }
        context.allocator = test_metadata_allocator(&env.tracker)

        pool, pool_ok := make_test_pool(t, 9, env.tracker.backing_allocator)
        if !pool_ok {
            context.allocator = end_test_environment(t, env)
            return
        }
        steady_metadata: Metadata_Allocation_Snapshot
        for cycle in 0..<2 {
            env.tracker.allocation_attempts = 0
            env.tracker.fail_at_attempt = fail_at
            allocation, success := test_alloc_single(t, &pool)
            env.tracker.fail_at_attempt = 0

            if cycle == 0 {
                testing.expect(t, !success, "forced metadata allocation failure did not fail the page allocation")
            }
            if success {
                testing.expect(t, test_free_block(t, &pool, allocation, 0), "free after an allocation attempt failed")
            }

            recovered, recovered_success := test_alloc_block(t, &pool, 9)
            if testing.expect(t, recovered_success, "allocator did not recover its complete capacity after a metadata allocation failure") {
                testing.expect(t, test_free_block(t, &pool, recovered, 9), "freeing the fully recovered range failed")
            }
            release_test_pool_allocations(t, &pool)

            if cycle == 0 {
                steady_metadata = capture_metadata_snapshot(&env.tracker)
            } else {
                expect_metadata_snapshot(
                    t,
                    &env.tracker,
                    steady_metadata,
                    "replaying a metadata allocation failure changed the outstanding metadata footprint",
                )
            }
        }
        destroy_test_pool(&pool)
        context.allocator = end_test_environment(t, env)
    }
}

@(test)
metadata_allocation_failure_during_partial_free_is_reported_and_retryable :: proc(t: ^testing.T) {
    probe_env, probe_env_ok := begin_test_environment(t)
    if !probe_env_ok {
        return
    }
    context.allocator = test_metadata_allocator(&probe_env.tracker)

    probe_pool, probe_pool_ok := make_test_pool(t, 9, probe_env.tracker.backing_allocator)
    if !testing.expect(t, probe_pool_ok, "control pool initialization failed") {
        context.allocator = end_test_environment(t, probe_env)
        return
    }
    probe_whole, probe_whole_success := test_alloc_block(t, &probe_pool, 9)
    if !testing.expect(t, probe_whole_success, "control full-range allocation failed") {
        release_test_pool_allocations(t, &probe_pool)
        destroy_test_pool(&probe_pool)
        context.allocator = end_test_environment(t, probe_env)
        return
    }

    probe_env.tracker.allocation_attempts = 0
    probe_free_success := test_free_block(t, &probe_pool, page_ptr_at(probe_whole, 17), 0)
    free_metadata_attempts := probe_env.tracker.allocation_attempts
    testing.expect(t, probe_free_success, "control partial free failed")
    testing.expect(t, free_metadata_attempts > 0, "control partial free did not request metadata growth")
    recovered_page, recovered_page_success := test_alloc_single(t, &probe_pool)
    testing.expect(t, recovered_page_success, "control partial free did not expose a free page")
    if recovered_page_success {
        testing.expect(t, recovered_page == page_ptr_at(probe_whole, 17), "control partial free exposed the wrong page")
        testing.expect(t, test_free_block(t, &probe_pool, recovered_page, 0), "control replacement page could not be freed")
    }
    release_test_pool_allocations(t, &probe_pool)
    destroy_test_pool(&probe_pool)
    context.allocator = end_test_environment(t, probe_env)

    if free_metadata_attempts == 0 {
        return
    }

    for fail_at in 1..=free_metadata_attempts {
        env, env_ok := begin_test_environment(t)
        if !env_ok {
            return
        }
        context.allocator = test_metadata_allocator(&env.tracker)

        pool, pool_ok := make_test_pool(t, 9, env.tracker.backing_allocator)
        if !pool_ok {
            context.allocator = end_test_environment(t, env)
            return
        }
        steady_metadata: Metadata_Allocation_Snapshot
        for cycle in 0..<2 {
            whole, whole_success := test_alloc_block(t, &pool, 9)
            if !testing.expect(t, whole_success, "full-range allocation failed before injected free failure") {
                release_test_pool_allocations(t, &pool)
                destroy_test_pool(&pool)
                context.allocator = end_test_environment(t, env)
                return
            }

            env.tracker.allocation_attempts = 0
            env.tracker.fail_at_attempt = fail_at
            free_success := test_free_block(t, &pool, page_ptr_at(whole, 17), 0)
            env.tracker.fail_at_attempt = 0
            if cycle == 0 {
                testing.expect(t, !free_success, "forced metadata growth failure was ignored during partial free")
            }

            // A failed free may have made partial progress, which the allocator's
            // documented failure semantics permit. Repeating the same free must
            // nevertheless leave the tree consistent and make that page usable.
            if !free_success {
                testing.expect(
                    t,
                    test_free_block(t, &pool, page_ptr_at(whole, 17), 0),
                    "partial free could not be retried after metadata allocation recovered",
                )
            }
            replacement, replacement_success := test_alloc_single(t, &pool)
            if testing.expect(t, replacement_success, "the page released by the partial free could not be allocated") {
                testing.expect(t, replacement == page_ptr_at(whole, 17), "partial free did not make the requested page available")
                testing.expect(t, test_free_block(t, &pool, replacement, 0), "freeing the replacement page failed")
            }

            release_test_pool_allocations(t, &pool)
            if cycle == 0 {
                steady_metadata = capture_metadata_snapshot(&env.tracker)
            } else {
                expect_metadata_snapshot(
                    t,
                    &env.tracker,
                    steady_metadata,
                    "replaying a partial-free metadata failure changed the outstanding metadata footprint",
                )
            }
        }
        destroy_test_pool(&pool)
        context.allocator = end_test_environment(t, env)
    }
}

@(test)
metadata_failures_while_splitting_distinct_subranges_are_retryable :: proc(t: ^testing.T) {
    probe_env, probe_env_ok := begin_test_environment(t)
    if !probe_env_ok {
        return
    }
    context.allocator = test_metadata_allocator(&probe_env.tracker)

    probe_pool, probe_pool_ok := make_test_pool(t, 12, probe_env.tracker.backing_allocator)
    if !testing.expect(t, probe_pool_ok, "control 4096-page pool initialization failed") {
        context.allocator = end_test_environment(t, probe_env)
        return
    }
    probe_whole, probe_whole_success := test_alloc_block(t, &probe_pool, 12)
    if !testing.expect(t, probe_whole_success, "control 4096-page allocation failed") {
        release_test_pool_allocations(t, &probe_pool)
        destroy_test_pool(&probe_pool)
        context.allocator = end_test_environment(t, probe_env)
        return
    }

    first_free_error := page_allocator.free_single_page(&probe_pool.tree, probe_whole)
    testing.expect(t, first_free_error == .None, "control first subrange free failed")
    probe_env.tracker.allocation_attempts = 0
    second_free_error := page_allocator.free_single_page(&probe_pool.tree, page_ptr_at(probe_whole, 512))
    metadata_attempts := probe_env.tracker.allocation_attempts
    testing.expect(t, second_free_error == .None, "control second subrange free failed")
    testing.expect(t, metadata_attempts > 0, "control second subrange free did not request metadata")
    testing.expect(
        t,
        test_free_block(t, &probe_pool, probe_whole, 12),
        "control whole-range cleanup failed after the two subrange frees",
    )
    release_test_pool_allocations(t, &probe_pool)
    destroy_test_pool(&probe_pool)
    context.allocator = end_test_environment(t, probe_env)

    if metadata_attempts == 0 {
        return
    }

    for fail_at in 1..=metadata_attempts {
        env, env_ok := begin_test_environment(t)
        if !env_ok {
            return
        }
        context.allocator = test_metadata_allocator(&env.tracker)

        pool, pool_ok := make_test_pool(t, 12, env.tracker.backing_allocator)
        if !pool_ok {
            context.allocator = end_test_environment(t, env)
            return
        }

        steady_metadata: Metadata_Allocation_Snapshot
        for cycle in 0..<2 {
            whole, whole_success := test_alloc_block(t, &pool, 12)
            if !testing.expect(t, whole_success, "full-range allocation failed before injected multi-subrange free failure") {
                release_test_pool_allocations(t, &pool)
                destroy_test_pool(&pool)
                context.allocator = end_test_environment(t, env)
                return
            }

            first_error := page_allocator.free_single_page(&pool.tree, whole)
            testing.expect(t, first_error == .None, "first subrange free failed before metadata failure injection")

            env.tracker.allocation_attempts = 0
            env.tracker.fail_at_attempt = fail_at
            injected_error := page_allocator.free_single_page(&pool.tree, page_ptr_at(whole, 512))
            env.tracker.fail_at_attempt = 0
            if cycle == 0 {
                testing.expect(
                    t,
                    injected_error != .None,
                    "forced metadata allocation failure during a second subrange free was ignored",
                )
            }

            if injected_error != .None {
                retry_error := page_allocator.free_single_page(&pool.tree, page_ptr_at(whole, 512))
                testing.expect(t, retry_error == .None, "retrying a partially failed subrange free did not recover")
            }

            testing.expect(
                t,
                test_free_block(t, &pool, whole, 12),
                "whole-range cleanup failed after an injected subrange free failure",
            )
            testing.expect(t, pool.live_page_count == 0, "injected subrange free failure left model pages allocated")
            release_test_pool_allocations(t, &pool)
            expect_metadata_accounting_consistent(t, &env.tracker)

            if cycle == 0 {
                steady_metadata = capture_metadata_snapshot(&env.tracker)
            } else {
                expect_metadata_snapshot(
                    t,
                    &env.tracker,
                    steady_metadata,
                    "replaying a multi-subrange metadata failure changed the outstanding metadata footprint",
                )
            }
        }
        destroy_test_pool(&pool)
        context.allocator = end_test_environment(t, env)
    }
}

run_randomized_allocator_sequence :: proc(
    t: ^testing.T,
    pool: ^Test_Pool,
    seed: u64,
    operation_count: int,
) -> bool {
	random_state := rand.create_u64(seed)
	context.random_generator.data = &random_state

    live: [1024]Fuzz_Allocation
    live_count := 0

    for operation in 0..<operation_count {
        choice := rand.uint64() % 100
        should_allocate := choice < 62 || live_count == 0

        if should_allocate {
            log2_size := rand.uint64() % 10
            expected_success := model_can_allocate(pool, log2_size)
            allocation: rawptr
            success: bool
            if log2_size == 0 && rand.uint64()&1 != 0 {
                allocation, success = test_alloc_single(t, pool)
            } else {
                allocation, success = test_alloc_block(t, pool, log2_size)
            }
            if !testing.expect(
                t,
                success == expected_success,
                "fuzz allocator success/failure disagreed with the page-level reference model",
            ) {
                return false
            }

            if success {
                if !testing.expect(t, live_count < len(live), "fuzz model ran out of live-allocation records") {
                    return false
                }
                live[live_count] = Fuzz_Allocation{allocation = allocation, log2_page_count = log2_size}
                live_count += 1
            }
        } else {
            live_index := int(rand.uint64() % u64(live_count))
            selected := live[live_index]
            target_log2 := rand.uint64() % (selected.log2_page_count + 1)
            target_page_count := u64(1) << target_log2
            target_chunk_count := u64(1) << (selected.log2_page_count - target_log2)
            target_chunk_index := rand.uint64() % target_chunk_count
            target_offset := target_chunk_index * target_page_count

            target_allocation := selected.allocation
            target_block_log2 := selected.log2_page_count
            target_block_offset := target_offset
            fragments: [10]Fuzz_Allocation
            fragment_count := 0

            // Split a live power-of-two allocation around an arbitrary aligned
            // sub-block. The untouched siblings remain live in the model.
            for target_block_log2 > target_log2 {
                half_log2 := target_block_log2 - 1
                half_page_count := u64(1) << half_log2
                if target_block_offset < half_page_count {
                    fragments[fragment_count] = Fuzz_Allocation{
                        allocation = page_ptr_at(target_allocation, half_page_count),
                        log2_page_count = half_log2,
                    }
                    fragment_count += 1
                } else {
                    fragments[fragment_count] = Fuzz_Allocation{
                        allocation = target_allocation,
                        log2_page_count = half_log2,
                    }
                    fragment_count += 1
                    target_allocation = page_ptr_at(target_allocation, half_page_count)
                    target_block_offset -= half_page_count
                }
                target_block_log2 = half_log2
            }

            if !testing.expect(
                t,
                test_free_block(t, pool, target_allocation, target_log2),
                "fuzz sequence could not free an arbitrary aligned sub-block of a live allocation",
            ) {
                return false
            }

            live_count -= 1
            live[live_index] = live[live_count]
            for fragment_index in 0..<fragment_count {
                if !testing.expect(t, live_count < len(live), "fuzz model ran out of live-allocation records after a split free") {
                    return false
                }
                live[live_count] = fragments[fragment_index]
                live_count += 1
            }
        }

        if pool.model_error {
            testing.expect(t, false, "fuzz reference model detected an invalid or overlapping allocation")
            return false
        }

        if operation % 127 == 0 {
            expected_live_pages: u64 = 0
            for i in 0..<live_count {
                expected_live_pages += u64(1) << live[i].log2_page_count
                _, _, live_allocation_in_pool := find_pool_range(pool, live[i].allocation, live[i].log2_page_count)
                testing.expect(t, live_allocation_in_pool, "fuzz live allocation escaped the supplied ranges")
                for j in 0..<i {
                    testing.expect(
                        t,
                        !allocations_overlap(
                            live[i].allocation,
                            live[i].log2_page_count,
                            live[j].allocation,
                            live[j].log2_page_count,
                        ),
                        "fuzz sequence produced overlapping live allocations",
                    )
                }
            }
            occupied_page_count: u64 = 0
            for range_index in 0..<pool.range_count {
                for page in u64(0)..<pool.page_count[range_index] {
                    if pool.occupied[range_index][page] {
                        occupied_page_count += 1
                    }
                }
            }
            if !testing.expect(
                t,
                pool.live_page_count == expected_live_pages && occupied_page_count == expected_live_pages,
                "fuzz reference-model page count diverged from its live allocations or occupied-page map",
            ) {
                return false
            }
        }
    }

    for i in 0..<live_count {
        if !testing.expect(
            t,
            test_free_block(t, pool, live[i].allocation, live[i].log2_page_count),
            "fuzz cleanup could not free a remaining live allocation",
        ) {
            return false
        }
    }
    if !testing.expect(t, pool.live_page_count == 0, "fuzz seed ended with pages still marked allocated") {
        return false
    }

    // Reacquire and release every page to check the complete reported capacity,
    // uniqueness, and ability to recover the pool after arbitrary fragmentation.
    capacity_allocations: [1024]rawptr
    capacity_count := 0
    for capacity_count < len(capacity_allocations) {
        allocation, success := test_alloc_single(t, pool)
        if !success {
            break
        }
        capacity_allocations[capacity_count] = allocation
        capacity_count += 1
    }
    expected_capacity := pool.page_count[0] + pool.page_count[1]
    if !testing.expect(
        t,
        u64(capacity_count) == expected_capacity,
        "fuzz cleanup did not restore exactly the configured page capacity",
    ) {
        return false
    }
    _, extra_capacity_success := test_alloc_single(t, pool)
    if !testing.expect(t, !extra_capacity_success, "fuzz capacity check exposed a page beyond the configured ranges") {
        return false
    }
    for i in 0..<capacity_count {
        if !testing.expect(
            t,
            test_free_block(t, pool, capacity_allocations[i], 0),
            "fuzz capacity verification could not free an allocated page",
        ) {
            return false
        }
    }
    return testing.expect(t, pool.live_page_count == 0, "fuzz capacity verification left pages allocated")
}

// Keep Odin runtime bounds checks enabled when running this test. Bounds
// checking turns split-array indexing defects into a failing test rather than
// silently accepting memory corruption.
@(test)
randomized_alloc_free_sequences_preserve_the_reference_model :: proc(t: ^testing.T) {
    for scenario in 0..<2 {
        env, env_ok := begin_test_environment(t)
        if !env_ok {
            return
        }
        context.allocator = test_metadata_allocator(&env.tracker)

        pool: Test_Pool
        pool_ok: bool
        if scenario == 0 {
            pool, pool_ok = make_test_pool(t, 9, env.tracker.backing_allocator, 2)
        } else {
            page_counts := [2]u64{37, 73}
            pool, pool_ok = make_test_pool_with_page_counts(
                t,
                page_counts,
                2,
                64,
                env.tracker.backing_allocator,
            )
        }
        if !testing.expect(t, pool_ok, "fuzz test pool initialization failed") {
            context.allocator = end_test_environment(t, env)
            return
        }
        for seed_index in 0..<4 {
            random_seed := u64(0x8f3d9a27c651b4e1)
            random_seed ~= u64(seed_index+1) << 32
            random_seed ~= u64(scenario+1) << 48

            if !run_randomized_allocator_sequence(t, &pool, random_seed, 3000) {
                release_test_pool_allocations(t, &pool)
                destroy_test_pool(&pool)
                context.allocator = end_test_environment(t, env)
                return
            }
            steady_metadata := capture_metadata_snapshot(&env.tracker)

            // An exact replay starts from the same all-free page state. The
            // outstanding metadata allocation count and byte total must return
            // to the same values. Pointer identity is deliberately not checked:
            // Resize and dynamic-array growth may legitimately move allocations.
            if !run_randomized_allocator_sequence(t, &pool, random_seed, 3000) {
                release_test_pool_allocations(t, &pool)
                destroy_test_pool(&pool)
                context.allocator = end_test_environment(t, env)
                return
            }
            expect_metadata_snapshot(
                t,
                &env.tracker,
                steady_metadata,
                "replaying a randomized access pattern changed the outstanding metadata footprint",
            )
        }

        release_test_pool_allocations(t, &pool)
        destroy_test_pool(&pool)
        testing.expect(t, env.tracker.lock_errors == 0, "fuzz sequence misused the allocator lock callbacks")
        context.allocator = end_test_environment(t, env)
    }
}
