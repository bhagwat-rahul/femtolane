package main

import "core:encoding/json"
import "core:fmt"
import "core:mem"
import "core:os"

json_read_file_and_return_json_value :: proc(filepath: string, allocator: mem.Allocator = context.allocator) -> json.Value {
	data, file_read_err := os.read_entire_file(filepath, allocator)
	ensure(file_read_err == nil, fmt.tprint(file_read_err))
	defer delete(data)

	json_value, json_parse_err := json.parse_bytes(data = data, allocator = allocator)
	ensure(json_parse_err == nil, fmt.tprint(json_parse_err))
	return json_value
}

json_marshal_data_and_write_json_file :: proc(
	filepath: string,
	data: any, // can't be a struct with typed pointers
	marshal_options: json.Marshal_Options = {pretty = true, use_enum_names = true},
	allocator: mem.Allocator = context.allocator,
) {
	json_data, marshal_err := json.marshal(v = data, opt = marshal_options, allocator = allocator)
	ensure(marshal_err == nil, fmt.tprint(marshal_err))

	write_err := os.write_entire_file_from_bytes(filepath, json_data)
	ensure(write_err == nil, fmt.tprint(write_err))
}

// Preserve the wire format without making the PD graph retain duplicate maps.
json_write_netlist :: proc(outfilepath: string, g: ^NetlistHyperGraph, allocator: mem.Allocator) {
	instance_names := make([]string, name_count(&g.instance_names), allocator)
	defer delete(instance_names, allocator)
	net_names := make([]string, name_count(&g.nets), allocator)
	defer delete(net_names, allocator)
	instances := make(map[string]InstanceID, len(instance_names), allocator)
	defer delete(instances)
	nets := make(map[string]NetID, g.net_index.count + len(g.net_aliases), allocator)
	defer delete(nets)
	for &name, i in instance_names {
		name = name_at(&g.instance_names, i)
		instances[name] = InstanceID(i)
	}
	for &name, i in net_names {
		name = name_at(&g.nets, i)
		if name != "" { nets[name] = NetID(i) }
	}
	for name, id in g.net_aliases { nets[name] = id }
	data := struct {
		connectivity: NetlistConnectivity,
		module_name: string,
		ports: []ModulePort,
		instance_names, nets: []string,
		constants: []NetConstant,
		instance_hash_map: map[string]InstanceID,
		net_hash_map: map[string]NetID,
	}{g.connectivity, g.module_name, g.ports, instance_names, net_names, g.constants, instances, nets}
	json_marshal_data_and_write_json_file(outfilepath, data, allocator = allocator)
}

// main :: proc() {
// 	FILEPATH :: "/Users/rahulbhagwat/Documents/git/zerotoasic/coursework/librelane-ci-designs/inverter/runs/RUN_2026-10-05_00-30-57/01-yosys-synthesis/inverter.nl.v.json"
// 	json_value := json_parse_file_and_return_json_value(FILEPATH)
// 	root := json_value.(json.Object)
// 	modules := root["modules"].(json.Object)
// 	selected_module: json.Object = modules["sky130_ef_io__analog_esd_pad"].(json.Object)
// 	fmt.println(selected_module)
// 	// TODO(rahul): select right module
// }
