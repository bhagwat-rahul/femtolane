package main

import "base:intrinsics"
import "core:hash/xxhash"
import "core:mem"
import "core:simd"

// Adjacent offsets delimit each name. Equal offsets represent unnamed literals.
Names :: struct {
	offsets: [dynamic]u64,
	data: [dynamic]byte,
}

name_count :: #force_inline proc "contextless" (n: ^Names) -> int {
	return max(0, len(n.offsets)-1)
}

name_at :: #force_inline proc "contextless" (n: ^Names, #any_int i: int) -> string {
	return string(n.data[n.offsets[i]:n.offsets[i+1]])
}

append_name :: proc(n: ^Names, name: string) {
	ensure(name_count(n) < int(max(u32)), "Name count exceeds ID range")
	column_reserve(&n.data, len(name))
	append(&n.data, ..transmute([]byte)name)
	column_push(&n.offsets, u64(len(n.data)))
}

// Eight fingerprints and eight dense IDs. Zero tags mark unoccupied lanes.
NameTags :: #simd[8]u8
NameGroup :: struct($ID: typeid) {
	tags: [8]u8,
	ids: [8]ID,
}
NameIndex :: struct($ID: typeid) {
	slots: [dynamic]NameGroup(ID),
	count: int,
}

names_init :: proc(names: ^Names, index: ^NameIndex($ID), estimate: int, offsets, data, slots: mem.Allocator) {
	// Start with offset zero and budget six names per eight-lane group.
	names^ = {offsets = make([dynamic]u64, 1, offsets), data = make([dynamic]byte, 0, 0, data)}
	index^ = {slots = make([dynamic]NameGroup(ID), max(2, (estimate+5)/6), slots)}
}

// A match returns tag zero. On a miss return the fingerprint for the free lane.
name_slot :: #force_inline proc(index: ^NameIndex($ID), names: ^Names, key: string) -> (group: ^NameGroup(ID), lane: int, tag: u8) {
	h := xxhash.XXH3_64(transmute([]byte)key)
	tag = max(u8(h), 1)
	i := int((u128(h) * u128(len(index.slots))) >> 64)
	for {
		group = &index.slots[i]
		tags := transmute(NameTags)group.tags
		matches := transmute(u8)simd.extract_msbs(simd.lanes_eq(tags, NameTags(tag)))
		for matches != 0 {
			lane = int(intrinsics.count_trailing_zeros(matches))
			if name_at(names, group.ids[lane]) == key { return group, lane, 0 }
			matches &= matches-1
		}
		if empty := transmute(u8)simd.extract_msbs(simd.lanes_eq(tags, NameTags(0))); empty != 0 {
			lane = int(intrinsics.count_trailing_zeros(empty))
			return
		}
		i += 1
		if i == len(index.slots) { i = 0 }
	}
}

find_name :: proc(index: ^NameIndex($ID), names: ^Names, key: string) -> (ID, bool) {
	if index.count == 0 || key == "" { return 0, false }
	group, lane, insert := name_slot(index, names, key)
	if insert != 0 { return 0, false }
	return group.ids[lane], true
}

reindex_names :: proc(index: ^NameIndex($ID), names: ^Names, capacity: int) {
	mem.zero_slice(index.slots[:])
	ensure(resize(&index.slots, capacity) == nil)
	index.count = 0
	for i in 0..<name_count(names) {
		name := name_at(names, i)
		if name == "" { continue }
		group, lane, tag := name_slot(index, names, name)
		group.tags[lane] = tag
		group.ids[lane] = ID(i)
		index.count += 1
	}
}

intern_name :: proc(names: ^Names, index: ^NameIndex($ID), name: string) -> ID {
	ensure(name != "", "Expected a nonempty name")
	group, lane, tag := name_slot(index, names, name)
	if tag == 0 { return group.ids[lane] }
	if index.count >= 7*len(index.slots) {
		reindex_names(index, names, 2*len(index.slots))
		group, lane, tag = name_slot(index, names, name)
	}
	id := ID(name_count(names))
	append_name(names, name)
	group.tags[lane] = tag
	group.ids[lane] = id
	index.count += 1
	return id
}
