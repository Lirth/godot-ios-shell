#include "register_types.h"
#include "ios_bridge.h"

#include <gdextension_interface.h>
#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/godot.hpp>

using namespace godot;

static IOSBridge *ios_bridge_singleton = nullptr;

void initialize_ios_bridge_module(ModuleInitializationLevel p_level) {
	if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	GDREGISTER_CLASS(IOSBridge);
	ios_bridge_singleton = memnew(IOSBridge);
	Engine::get_singleton()->register_singleton("IOSBridge", ios_bridge_singleton);
}

void uninitialize_ios_bridge_module(ModuleInitializationLevel p_level) {
	if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	if (ios_bridge_singleton) {
		Engine::get_singleton()->unregister_singleton("IOSBridge");
		memdelete(ios_bridge_singleton);
		ios_bridge_singleton = nullptr;
	}
}

extern "C" {
GDExtensionBool GDE_EXPORT ios_bridge_init(
		GDExtensionInterfaceGetProcAddress p_get_proc_address,
		const GDExtensionClassLibraryPtr p_library,
		GDExtensionInitialization *r_initialization) {
	godot::GDExtensionBinding::InitObject init_obj(p_get_proc_address, p_library, r_initialization);

	init_obj.register_initializer(initialize_ios_bridge_module);
	init_obj.register_terminator(uninitialize_ios_bridge_module);
	init_obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);

	return init_obj.init();
}
}
